local M = {}

M.setup = function()
	--
end

local contains_only_char = function(str, char)
	return str:match("^" .. char .. "+$") ~= nil
end

local add_to_tagstack = function(name)
	local position = vim.fn.getcurpos()

	local tag_item = {
		tagname = name,
		from = { position[1], position[2], position[3], position[4], position[5] },
	}

	local current_stack = vim.fn.gettagstack(0)

	table.insert(current_stack.items, tag_item)

	vim.fn.settagstack(0, { items = current_stack.items })
end

local function escape_filepath(filepath)
	return filepath:gsub("([%^%$%(%)%%%.%[%]%*%+%?])", "\\%1")
end

local escape_winbar = function(str)
	return (str:gsub("%%", "%%%%"))
end

local get_current_line_blame_commit = function()
	local git_dir = vim.fn.system("git rev-parse --show-toplevel")

	-- Send warning and return if not in a git repo
	if vim.v.shell_error ~= 0 then
		vim.notify("Not a git repository", vim.log.levels.WARN)
		return
	end

	local bufnr = vim.api.nvim_get_current_buf()
	local filepath = vim.api.nvim_buf_get_name(bufnr)
	local escaped_filepath = escape_filepath(filepath)
	local line = vim.api.nvim_win_get_cursor(0)[1]

	local blame_cmd = string.format("git blame --porcelain -L %d,%d %s", line, line, escaped_filepath)
	local blame_output = vim.fn.systemlist(blame_cmd)

	if vim.v.shell_error ~= 0 or #blame_output == 0 then
		vim.notify("No blame information found", vim.log.levels.WARN)
		return
	end

	local commit_hash, origin_line = blame_output[1]:match("^(%x+) (%d+)")

	if contains_only_char(commit_hash, "0") then
		vim.notify("Current line not commited", vim.log.levels.WARN)
		return
	end

	local origin_filename
	local commit_author
	local commit_time
	local commit_summary
	for _, output_line in ipairs(blame_output) do
		local name = output_line:match("^filename (.+)$")
		local author = output_line:match("^author (.+)$")
		local author_time = output_line:match("^author%-time (%d+)$")
		local summary = output_line:match("^summary (.+)$")

		if name then
			origin_filename = name
		end
		if author then
			commit_author = author
		end
		if author_time then
			commit_time = author_time
		end
		if summary then
			commit_summary = summary
		end
	end

	return {
		commit_hash = commit_hash,
		origin_line = tonumber(origin_line),
		origin_filename = origin_filename,
		commit_author = commit_author,
		commit_time = commit_time,
		commit_summary = commit_summary,
	}
end

local find_line_in_show_output = function(show_output, filename, target_line)
	local in_file = false -- are we inside the right file's diff
	local new_line = nil -- current new-file line number (nil = not in a hunk yet)

	for i, line in ipairs(show_output) do
		if line:match("^diff ") then
			in_file = false
			new_line = nil
		elseif line:match("^%+%+%+ ") then
			local trimmed = line:sub(5)

			if trimmed == string.format("b/%s", filename) then
				in_file = true
			end
		elseif in_file then
			local start = line:match("^@@ %-%d+,?%d* %+(%d+)")

			if start then
				new_line = tonumber(start)
			elseif new_line then
				local prefix = line:sub(1, 1)

				if prefix == "+" or prefix == " " or line == "" then
					if new_line == target_line then
						return i
					end
					new_line = new_line + 1
				end
			end
		end
	end

	return nil -- not found
end

M.show_commit = function()
	local result = get_current_line_blame_commit()

	if result == nil then
		return
	end

	local commit_hash = result.commit_hash

	local show_cmd = string.format("git show %s", commit_hash)
	local show_output = vim.fn.systemlist(show_cmd)

	if vim.v.shell_error ~= 0 then
		vim.notify("Error fetching commit details", vim.log.levels.WARN)
		return
	end

	-- TODO handle boundary (initial commit) functionality

	-- Add current position to tagstack so that user can navigate back from git
	-- show buffer with <c-t>
	local tag_name = string.format("show-jump:commit//%s", commit_hash)
	add_to_tagstack(tag_name)

	local show_buf = vim.api.nvim_create_buf(true, true)
	local show_bufname = string.format("show-jump://%s", commit_hash)
	vim.api.nvim_buf_set_name(show_buf, show_bufname)

	vim.bo[show_buf].filetype = "git"
	-- Set the buffer to be deleted when hidden
	vim.api.nvim_set_option_value("bufhidden", "delete", { buf = show_buf })

	vim.api.nvim_buf_set_lines(show_buf, 0, -1, false, show_output)
	vim.api.nvim_win_set_buf(0, show_buf)

	local short_hash = commit_hash:sub(1, 7)
	local date = os.date("%Y-%m-%d", tonumber(result.commit_time))

	vim.wo[0][0].winbar = table.concat({
		" %#Identifier#",
		short_hash,
		"%*",
		"  %#Title#",
		escape_winbar(result.commit_author),
		"%*",
		"  %#Comment#",
		date,
		"%*",
		"  %<",
		escape_winbar(result.commit_summary),
	})

	local target = find_line_in_show_output(show_output, result.origin_filename, result.origin_line)

	if target then
		vim.api.nvim_win_set_cursor(0, { target, 0 }) -- { row, col }
		vim.cmd("normal! zz") -- centre window
	end
end

M._contains_only_char = contains_only_char

return M

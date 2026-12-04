local M = {}

M.WORKTREE = "WORKTREE"
local EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

function M.run(args, cwd)
	local command = vim.list_extend({ "git", "-c", "core.quotepath=off" }, args)
	local result = vim.system(command, { cwd = cwd, text = true }):wait()
	if result.code ~= 0 then
		return nil, vim.trim(result.stderr)
	end
	return result.stdout
end

local function trimmed_output(args, cwd)
	local output, err = M.run(args, cwd)
	return output and vim.trim(output), err
end

function M.insight_dir(root)
	return trimmed_output({ "rev-parse", "--path-format=absolute", "--git-common-dir" }, root) .. "/insight"
end

function M.note(ref, sha, root)
	return M.run({ "notes", "--ref=" .. ref, "show", sha }, root)
end

local function commit_unit(root, rev)
	local sha, err = trimmed_output({ "rev-parse", "--verify", rev .. "^{commit}" }, root)
	if not sha then
		return nil, err
	end
	local message = vim.trim(M.run({ "show", "-s", "--format=%B", sha }, root))
	return {
		head = sha,
		base = trimmed_output({ "rev-parse", "--verify", "-q", sha .. "^" }, root) or EMPTY_TREE,
		title = sha:sub(1, 7) .. " " .. vim.split(message, "\n")[1],
		message = message,
	}
end

local function range_target(root, base, head, slug, title)
	local output, err = M.run({ "rev-list", "--reverse", "--no-merges", base .. ".." .. head }, root)
	if not output then
		return nil, err
	end
	local units = {}
	for _, sha in ipairs(vim.split(output, "\n", { trimempty = true })) do
		units[#units + 1] = assert(commit_unit(root, sha))
	end
	if #units == 0 then
		return nil, "no commits to review"
	end
	return { title = title, slug = slug, base = base, head = head, units = units }
end

local function slug_range(base, head)
	return base:sub(1, 7) .. ".." .. head:sub(1, 7)
end

local function default_target(root)
	local head = trimmed_output({ "rev-parse", "HEAD" }, root)
	if not head then
		return nil, "no commits yet"
	end
	if M.run({ "status", "--porcelain", "--ignore-submodules=all" }, root) ~= "" then
		local branch = trimmed_output({ "rev-parse", "--abbrev-ref", "HEAD" }, root)
		branch = (branch == "HEAD" and head:sub(1, 7) or branch):gsub("/", "-")
		local unit = { base = head, head = M.WORKTREE, title = "Working tree changes", message = "" }
		return { title = "Working tree", slug = "wt-" .. branch, units = { unit } }
	end
	local base, err = trimmed_output({ "merge-base", "origin/HEAD", "HEAD" }, root)
	if not base then
		return nil, err
	end
	return range_target(root, base, head, slug_range(base, head), "origin/HEAD..HEAD")
end

local function pr_target(root, number)
	if vim.fn.executable("gh") == 0 then
		return nil, "gh not found"
	end
	local result = vim.system(
		{ "gh", "pr", "view", number, "--json", "baseRefOid,headRefOid,title,body" },
		{ cwd = root, text = true }
	):wait()
	if result.code ~= 0 then
		return nil, vim.trim(result.stderr)
	end
	local pr = vim.json.decode(result.stdout)
	local _, err = M.run({ "fetch", "origin", "pull/" .. number .. "/head", pr.baseRefOid }, root)
	if err then
		return nil, err
	end
	local base
	base, err = trimmed_output({ "merge-base", pr.baseRefOid, pr.headRefOid }, root)
	if not base then
		return nil, err
	end
	local target
	target, err = range_target(root, base, pr.headRefOid, "pr-" .. number, "PR #" .. number .. " " .. pr.title)
	for _, unit in ipairs(target and target.units or {}) do
		unit.pr_body = pr.body
	end
	return target, err
end

function M.resolve(arg, root)
	arg = vim.trim(arg or "")
	local number = arg:match("^pr%s+(%d+)$")
	local range_start, range_end = arg:match("^(.-)%.%.(.+)$")
	if arg == "" then
		return default_target(root)
	elseif number then
		return pr_target(root, number)
	elseif range_start then
		local base, err = trimmed_output({ "rev-parse", "--verify", range_start .. "^{commit}" }, root)
		local head, head_err = trimmed_output({ "rev-parse", "--verify", range_end .. "^{commit}" }, root)
		if not (base and head) then
			return nil, err or head_err
		end
		local merge_base = trimmed_output({ "merge-base", base, head }, root) or base
		return range_target(root, merge_base, head, slug_range(base, head), arg)
	end
	local unit, err = commit_unit(root, arg)
	if not unit then
		return nil, err
	end
	return { title = unit.title, slug = unit.head:sub(1, 7), units = { unit } }
end

local function hunk_key(hunk)
	local body = hunk.file .. "\0" .. table.concat(hunk.removed, "\n") .. "\0" .. table.concat(hunk.added, "\n")
	return vim.fn.sha256(body):sub(1, 12)
end

local function line_count_of_header(text)
	return text == "" and 1 or tonumber(text)
end

local C_QUOTE_ESCAPES = { t = "\t", n = "\n", ['"'] = '"', ["\\"] = "\\" }

local function name_without_quoting_and_tab_suffix(header_line)
	local name = header_line:sub(5):gsub("\t.*$", "")
	if name:sub(1, 1) == '"' then
		name = name:sub(2, -2):gsub("\\(.)", C_QUOTE_ESCAPES)
	end
	return name
end

local function new_name_of_diff_git_line(names)
	local half = (#names - 1) / 2
	if names:sub(1, 1) ~= '"' and half % 1 == 0 and names:sub(3, half) == names:sub(half + 4) then
		return names:sub(half + 4)
	end
	return (name_without_quoting_and_tab_suffix("+++ " .. names:match(' ("?b/.*)$')):gsub("^b/", ""))
end

local function parse(patch)
	local hunks, file, hunk, in_header = {}, nil, nil, false
	local minus, textless_file_hunk
	for line in vim.gsplit(patch, "\n", { plain = true }) do
		if line:find("^diff %-%-git ") then
			in_header, hunk = true, nil
			file = new_name_of_diff_git_line(line:sub(12))
			textless_file_hunk = {
				file = file,
				old_start = 0,
				old_count = 0,
				new_start = 0,
				new_count = 0,
				removed = {},
				added = {},
				binary = true,
			}
			hunks[#hunks + 1] = textless_file_hunk
		elseif in_header and (line:find("^rename to ") or line:find("^copy to ")) then
			file = name_without_quoting_and_tab_suffix("+++ " .. line:gsub("^%a+ to ", ""))
			textless_file_hunk.file = file
		elseif in_header and line:find("^%-%-%- ") then
			minus = name_without_quoting_and_tab_suffix(line):gsub("^a/", "")
		elseif in_header and line:find("^%+%+%+ ") then
			local plus = name_without_quoting_and_tab_suffix(line)
			file = plus == "/dev/null" and minus or plus:gsub("^b/", "")
		elseif line:find("^@@ ") then
			in_header = false
			if hunks[#hunks] == textless_file_hunk then
				hunks[#hunks] = nil
			end
			local old_start, old_count, new_start, new_count = line:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@")
			hunk = {
				file = file,
				old_start = tonumber(old_start),
				old_count = line_count_of_header(old_count),
				new_start = tonumber(new_start),
				new_count = line_count_of_header(new_count),
				removed = {},
				added = {},
			}
			hunks[#hunks + 1] = hunk
		elseif hunk and line:sub(1, 1) == "-" then
			table.insert(hunk.removed, line:sub(2))
		elseif hunk and line:sub(1, 1) == "+" then
			table.insert(hunk.added, line:sub(2))
		end
	end
	return hunks
end

local function drop_final_newline_entry(lines)
	if lines[#lines] == "" then
		lines[#lines] = nil
	end
end

local function untracked_hunks(root)
	local hunks, text = {}, {}
	local files = M.run({ "ls-files", "-z", "--others", "--exclude-standard" }, root)
	for _, file in ipairs(vim.split(files, "\0", { trimempty = true })) do
		local ok, blob = pcall(vim.fn.readblob, root .. "/" .. file)
		local binary = ok and blob:find("\0", 1, true) ~= nil
		local lines = ok and vim.split(blob, "\n", { plain = true }) or {}
		drop_final_newline_entry(lines)
		if ok and not binary and #lines > 0 then
			hunks[#hunks + 1] = {
				file = file,
				old_start = 0,
				old_count = 0,
				new_start = 1,
				new_count = #lines,
				removed = {},
				added = lines,
				untracked = true,
			}
		end
		text[#text + 1] = "untracked " .. file .. "\n" .. (ok and blob or "")
	end
	return hunks, table.concat(text, "\n")
end

local function diff_args(unit, context)
	local args = {
		"diff",
		"--no-color",
		"--no-ext-diff",
		"-M",
		"-U" .. context,
		"--diff-algorithm=histogram",
		"--ignore-submodules=all",
	}
	vim.list_extend(args, { "--src-prefix=a/", "--dst-prefix=b/", unit.base })
	if unit.head ~= M.WORKTREE then
		table.insert(args, unit.head)
	end
	return args
end

function M.patch(unit, root)
	return assert(M.run(diff_args(unit, 3), root))
end

function M.hunks(unit, root)
	if unit.hunks then
		return unit.hunks
	end
	local patch = assert(M.run(diff_args(unit, 0), root))
	local worktree = unit.head == M.WORKTREE
	local hunks = parse(patch)
	if worktree then
		local extra, text = untracked_hunks(root)
		vim.list_extend(hunks, extra)
		patch = patch .. text
	end
	for _, hunk in ipairs(hunks) do
		hunk.key = hunk_key(hunk)
	end
	unit.hunks, unit.diff_hash = hunks, vim.fn.sha256(patch)
	return hunks
end

local function replace_all_fields(target, source)
	for field in pairs(target) do
		target[field] = nil
	end
	for field, value in pairs(source) do
		target[field] = value
	end
end

function M.rediff(unit, root)
	local old_hunks_by_key = {}
	for _, hunk in ipairs(unit.hunks) do
		old_hunks_by_key[hunk.key] = old_hunks_by_key[hunk.key] or {}
		table.insert(old_hunks_by_key[hunk.key], hunk)
	end
	unit.hunks = nil
	for index, fresh in ipairs(M.hunks(unit, root)) do
		local kept = table.remove(old_hunks_by_key[fresh.key] or {}, 1)
		if kept then
			replace_all_fields(kept, fresh)
			unit.hunks[index] = kept
		end
	end
end

function M.blob_matches(unit, path, root)
	if unit.head == M.WORKTREE then
		return true
	end
	local expected_blob = trimmed_output({ "rev-parse", unit.head .. ":" .. path }, root)
	return expected_blob ~= nil and expected_blob == trimmed_output({ "hash-object", "--", path }, root)
end

return M

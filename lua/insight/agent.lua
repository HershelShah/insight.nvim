local git = require("insight.git")
local walkthrough = require("insight.walkthrough")

local M = {}

local RULES = [[
You write a code-review walkthrough for one change. Reply with one JSON object and nothing else.
Schema:
{ "insight": 1, "base": "<base>", "head": "<head>", "summary": "markdown",
  "steps": [ { "title": "...", "why": "markdown",
               "hunks":   [ { "at": "path:line", "note": "optional" } ],
               "related": [ { "at": "path:line", "note": "optional" } ] } ] }
Rules:
- `at` is path:line. The line is any new-side line of the hunk. For a pure deletion, use the new-side position of the @@ header.
- Group hunks by intent. Put foundations first. Keep each step under about 8 hunks.
- A hunk belongs to one step. A hunk you leave out goes to "Other changes".
- `related` may point outside the diff.]]

local function config()
	return require("insight").config
end

function M.available()
	return vim.fn.executable(config().agent[1]) == 1
end

local function warn(msg)
	vim.notify("insight: " .. msg, vim.log.levels.WARN)
end

local function strip_ansi_codes(text)
	return (text:gsub("\27%[[%d;?]*%a", ""))
end

local running_processes = {}

function M.stop()
	for process in pairs(running_processes) do
		running_processes[process] = nil
		process:kill(15)
	end
end

local function run(prompt, root, on_done)
	if not M.available() then
		return on_done(nil, "agent not found: " .. config().agent[1])
	end
	local process
	process = vim.system(
		config().agent,
		{ cwd = root, stdin = prompt, text = true },
		vim.schedule_wrap(function(result)
			if not running_processes[process] then
				return
			end
			running_processes[process] = nil
			local err = vim.trim(strip_ansi_codes(result.stderr or "")):match("[^\n]+")
			if result.code ~= 0 then
				return on_done(nil, err or ("agent exited with code " .. result.code))
			end
			on_done(strip_ansi_codes(result.stdout or ""), err)
		end)
	)
	running_processes[process] = true
end

local function extract_walkthrough_json(output)
	local text = output:match("```json%s*\n(.-)\n```") or output
	local starts, ends, pos = {}, {}, 1
	for line in (text .. "\n"):gmatch("(.-)\n") do
		local body = vim.trim(line)
		if body:sub(1, 1) == "{" then
			starts[#starts + 1] = pos + #line:match("^%s*")
		end
		if body:sub(-1) == "}" then
			ends[#ends + 1] = pos + #line:gsub("%s+$", "") - 1
		end
		pos = pos + #line + 1
	end
	for _, first in ipairs(starts) do
		for i = #ends, 1, -1 do
			local ok, raw =
				pcall(vim.json.decode, text:sub(first, ends[i]), { luanil = { object = true, array = true } })
			if ok and type(raw) == "table" and type(raw.steps) == "table" then
				return raw
			end
		end
	end
end

local function hunk_index_and_changed_line_count(unit)
	local lines, changed = {}, 0
	for _, hunk in ipairs(unit.hunks) do
		changed = changed + #hunk.removed + #hunk.added
		local first = hunk.added[1] or hunk.removed[1] or ""
		lines[#lines + 1] = ("%s:%d -%d/+%d %s"):format(hunk.file, hunk.new_start, #hunk.removed, #hunk.added, first)
	end
	return table.concat(lines, "\n"), changed
end

local function untracked_file_patch(hunk)
	return ("--- /dev/null\n+++ b/%s\n@@ -0,0 +1,%d @@\n+%s\n"):format(
		hunk.file,
		hunk.new_count,
		table.concat(hunk.added, "\n+")
	)
end

local function patch_text(unit, root)
	local patch = git.patch(unit, root)
	for _, hunk in ipairs(unit.hunks) do
		if hunk.untracked then
			patch = patch .. untracked_file_patch(hunk)
		end
	end
	return patch
end

local function generate_prompt(unit, root)
	local parts = { RULES, ("Use base = %s and head = %s."):format(unit.base, unit.head) }
	for _, text in ipairs({ unit.message or "", unit.pr_body or "" }) do
		parts[#parts + 1] = text ~= "" and ("## Message\n" .. text) or nil
	end
	local index, changed = hunk_index_and_changed_line_count(unit)
	parts[#parts + 1] = "## Hunk index (path:new_start -removed/+added first changed line)\n" .. index
	if changed > config().max_prompt_lines then
		local diff = unit.head == git.WORKTREE
				and ("`git diff " .. unit.base .. "` and `git status` for untracked files")
			or ("`git show` or `git diff " .. unit.base .. " " .. unit.head .. "`")
		parts[#parts + 1] = "The change is too large to include. Run " .. diff .. " to read it."
	else
		parts[#parts + 1] = "## Patch\n" .. patch_text(unit, root)
	end
	return table.concat(parts, "\n\n")
end

function M.generate(unit, root, on_done)
	local cache_path_of_requested_diff = walkthrough.cache_path(unit, root)
	run(generate_prompt(unit, root), root, function(output, err)
		local raw = output and extract_walkthrough_json(output)
		if not raw then
			warn(err or "no walkthrough JSON in the agent output")
			return on_done(nil)
		end
		walkthrough.save_cache(cache_path_of_requested_diff, raw)
		on_done(raw)
	end)
end

local function hunk_patch(hunk)
	local lines = {
		("@@ %s -%d,%d +%d,%d @@"):format(hunk.file, hunk.old_start, hunk.old_count, hunk.new_start, hunk.new_count),
	}
	vim.list_extend(
		lines,
		vim.tbl_map(function(line)
			return "-" .. line
		end, hunk.removed)
	)
	vim.list_extend(
		lines,
		vim.tbl_map(function(line)
			return "+" .. line
		end, hunk.added)
	)
	return table.concat(lines, "\n")
end

local function ask_prompt(request)
	local parts = {
		"You answer a question from a code reviewer about one hunk. Answer in markdown. Be brief.",
		"## Summary\n" .. (request.summary or ""),
		("## Step: %s\n%s"):format(request.step.title, request.step.why),
		"## Hunk\n" .. hunk_patch(request.hunk),
		"## Context (new side)\n" .. table.concat(request.context, "\n"),
	}
	if request.selection then
		parts[#parts + 1] = "## Selected lines\n" .. table.concat(request.selection, "\n")
	end
	for _, qa in ipairs(request.thread) do
		parts[#parts + 1] = ("## Earlier question\n**Q:** %s\n**A:** %s"):format(qa.q, vim.trim(qa.a))
	end
	parts[#parts + 1] = "## Question\n" .. request.question
	return table.concat(parts, "\n\n")
end

function M.ask(request, on_done)
	run(ask_prompt(request), request.root, function(output, err)
		local answer = output and vim.trim(output)
		if not answer or answer == "" then
			warn(err or "empty answer from the agent")
			return on_done(nil)
		end
		on_done(answer)
	end)
end

return M

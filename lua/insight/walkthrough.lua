local git = require("insight.git")

local M = {}

local MAX_ANCHOR_DISTANCE_IN_LINES = 3

local function table_or_empty(value)
	return type(value) == "table" and value or {}
end

local function read(path)
	local ok, lines = pcall(vim.fn.readfile, path)
	return ok and table.concat(lines, "\n") or nil
end

local function decode(text)
	local ok, raw = pcall(vim.json.decode, text or "", { luanil = { object = true, array = true } })
	return ok and type(raw) == "table" and raw or nil
end

function M.cache_path(unit, root)
	return ("%s/cache/%s.json"):format(git.insight_dir(root), unit.diff_hash)
end

function M.save_cache(cache_path_of_diff, raw)
	vim.fn.mkdir(vim.fs.dirname(cache_path_of_diff), "p")
	vim.fn.writefile({ vim.json.encode(raw) }, cache_path_of_diff)
end

local function new_step(title, kind, why)
	return { title = title, kind = kind, why = why or "", hunks = {}, related = {} }
end

local function parse_at(at)
	local path, line = tostring(at):match("^(.+):(%d+)$")
	return path, tonumber(line)
end

local function distance(hunk, line)
	local last = hunk.new_start + math.max(hunk.new_count, 1) - 1
	return math.max(hunk.new_start - line, line - last, 0)
end

local function find_hunk(hunks, at)
	local path, line = parse_at(at)
	local best, best_distance = nil, MAX_ANCHOR_DISTANCE_IN_LINES + 1
	for _, hunk in ipairs(hunks) do
		local hunk_distance = path == hunk.file and distance(hunk, line)
		if hunk_distance and hunk_distance < best_distance then
			best, best_distance = hunk, hunk_distance
		end
	end
	return best
end

local function resolve_steps(raw, hunks)
	local steps, hunks_in_earlier_steps, unmatched = {}, {}, 0
	for _, raw_step in ipairs(table_or_empty(raw.steps)) do
		raw_step = table_or_empty(raw_step)
		local step = new_step(tostring(raw_step.title or "Untitled"), nil, tostring(raw_step.why or ""))
		for _, ref in ipairs(table_or_empty(raw_step.hunks)) do
			ref = table_or_empty(ref)
			local hunk = find_hunk(hunks, ref.at)
			if not hunk then
				unmatched = unmatched + 1
			elseif not hunks_in_earlier_steps[hunk] then
				hunks_in_earlier_steps[hunk] = true
				step.hunks[#step.hunks + 1] = { hunk = hunk, note = ref.note and tostring(ref.note) }
			end
		end
		for _, ref in ipairs(table_or_empty(raw_step.related)) do
			ref = table_or_empty(ref)
			local path, line = parse_at(ref.at)
			if path then
				step.related[#step.related + 1] = { path = path, line = line, note = ref.note and tostring(ref.note) }
			end
		end
		if #step.hunks > 0 then
			steps[#steps + 1] = step
		end
	end
	return steps, unmatched
end

local function overview(unit, summary)
	local parts = {}
	for _, text in ipairs({ summary or "", unit.message or "", unit.pr_body or "" }) do
		if text ~= "" then
			parts[#parts + 1] = text
		end
	end
	return new_step("Overview", "overview", table.concat(parts, "\n\n"))
end

local function with_overview_and_other_changes(unit, steps, summary, source)
	local placed_hunks = {}
	for _, step in ipairs(steps) do
		for _, entry in ipairs(step.hunks) do
			placed_hunks[entry.hunk] = true
		end
	end
	local other = new_step("Other changes", "other")
	for _, hunk in ipairs(unit.hunks) do
		if not placed_hunks[hunk] then
			other.hunks[#other.hunks + 1] = { hunk = hunk }
		end
	end
	local all_steps = { overview(unit, summary) }
	vim.list_extend(all_steps, steps)
	if #other.hunks > 0 then
		all_steps[#all_steps + 1] = other
	end
	return { source = source, summary = summary, steps = all_steps }
end

local function stale_reason(unit, raw, unmatched)
	local reasons = {}
	if raw.base ~= unit.base then
		reasons[#reasons + 1] = "base mismatch"
	end
	if raw.head ~= unit.head then
		reasons[#reasons + 1] = "head mismatch"
	end
	if unmatched > 0 then
		reasons[#reasons + 1] = unmatched .. (unmatched == 1 and " anchor unmatched" or " anchors unmatched")
	end
	return #reasons > 0 and table.concat(reasons, ", ") or nil
end

local function record_to_compare_for_staleness(unit, raw, source)
	return source == "cache" and unit or raw
end

function M.build(unit, raw, source)
	local steps, unmatched = resolve_steps(raw, unit.hunks)
	local summary = type(raw.summary) == "string" and raw.summary or nil
	local walk = with_overview_and_other_changes(unit, steps, summary, source)
	walk.stale = stale_reason(unit, record_to_compare_for_staleness(unit, raw, source), unmatched)
	return walk
end

local EDITED = "edited during review"

function M.update(walk, unit)
	local live, placed, changed, steps = {}, {}, false, {}
	for _, hunk in ipairs(unit.hunks) do
		live[hunk] = true
	end
	for _, step in ipairs(walk.steps) do
		local before = #step.hunks
		step.hunks = vim.tbl_filter(function(entry)
			placed[entry.hunk] = live[entry.hunk]
			return live[entry.hunk]
		end, step.hunks)
		changed = changed or #step.hunks < before
		if #step.hunks > 0 or step.kind == "overview" then
			steps[#steps + 1] = step
		end
	end
	local other = vim.iter(steps):find(function(step)
		return step.kind == "other"
	end)
	for _, hunk in ipairs(unit.hunks) do
		if not placed[hunk] then
			changed = true
			if not other then
				other = new_step("Other changes", "other")
				steps[#steps + 1] = other
			end
			other.hunks[#other.hunks + 1] = { hunk = hunk }
		end
	end
	walk.steps = steps
	if changed and not (walk.stale or ""):find(EDITED, 1, true) then
		walk.stale = walk.stale and (walk.stale .. ", " .. EDITED) or EDITED
	end
end

local function file_order(unit)
	local steps, by_file = {}, {}
	for _, hunk in ipairs(unit.hunks) do
		local step = by_file[hunk.file]
		if not step then
			step = new_step(hunk.file)
			by_file[hunk.file] = step
			steps[#steps + 1] = step
		end
		step.hunks[#step.hunks + 1] = { hunk = hunk }
	end
	return with_overview_and_other_changes(unit, steps, nil, "files")
end

local function note_of_unit(unit, root)
	if unit.squashed then
		return nil
	end
	local worktree = unit.head == git.WORKTREE
	local ref, sha = worktree and "insight-worktree" or "insight", worktree and unit.base or unit.head
	return decode(git.note(ref, sha, root))
end

function M.load(unit, root)
	git.hunks(unit, root)
	local note = note_of_unit(unit, root)
	if note and note.base == unit.base then
		return M.build(unit, note, "note")
	end
	local cached = decode(read(M.cache_path(unit, root)))
	if cached then
		return M.build(unit, cached, "cache")
	elseif note then
		return M.build(unit, note, "note")
	end
	return file_order(unit)
end

return M

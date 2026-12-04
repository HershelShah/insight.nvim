local H = require("tests.helpers")
local git = require("insight.git")
local wt = require("insight.walkthrough")

local function setup()
	local repo = H.fixture()
	local unit = assert(git.resolve(repo.c2, repo.dir)).units[1]
	git.hunks(unit, repo.dir)
	return repo, unit
end

local function raw_for(unit, steps, extra)
	return vim.tbl_extend(
		"force",
		{ insight = 1, base = unit.base, head = unit.head, summary = "sum", steps = steps },
		extra or {}
	)
end

local function write_note(repo, unit, raw)
	local worktree = unit.head == git.WORKTREE
	local file = vim.fn.tempname()
	vim.fn.writefile({ vim.json.encode(raw) }, file)
	repo:git(
		"notes",
		"--ref",
		worktree and "insight-worktree" or "insight",
		"add",
		"-f",
		"-F",
		file,
		worktree and unit.base or unit.head
	)
end

local function titles(walk)
	return vim.tbl_map(function(walk_step)
		return walk_step.title
	end, walk.steps)
end

local function keys(step)
	return vim.tbl_map(function(entry)
		return entry.hunk.key
	end, step.hunks)
end

local function step(title, ...)
	local hunks = vim.tbl_map(function(at)
		return { at = at }
	end, { ... })
	return { title = title, why = "why " .. title, hunks = hunks }
end

H.test("no source: file order, overview has the commit message", function()
	local repo, unit = setup()
	local walk = wt.load(unit, repo.dir)
	H.eq("files", walk.source)
	H.eq(nil, walk.stale)
	H.eq({ "Overview", "a.lua", "new.txt", "nonl.txt" }, titles(walk))
	H.eq({ unit.hunks[1].key, unit.hunks[2].key }, keys(walk.steps[2]))
	H.eq("c2 main change\n\nbody of c2", walk.steps[1].why)
	H.eq("overview", walk.steps[1].kind)
end)

H.test("overview joins summary, commit message and PR body", function()
	local repo, unit = setup()
	unit.pr_body = "pr text"
	write_note(repo, unit, raw_for(unit, { step("S", "a.lua:3") }))
	local walk = wt.load(unit, repo.dir)
	H.eq("sum\n\nc2 main change\n\nbody of c2\n\npr text", walk.steps[1].why)
	H.eq("sum", walk.summary)
end)

H.test("sources load in order: note, cache, file order", function()
	local repo, unit = setup()
	write_note(repo, unit, raw_for(unit, { step("from note", "a.lua:3") }))
	wt.save_cache(wt.cache_path(unit, repo.dir), raw_for(unit, { step("from cache", "a.lua:3") }))
	local walk = wt.load(unit, repo.dir)
	H.eq({ "note", "from note" }, { walk.source, walk.steps[2].title })
	repo:git("notes", "--ref", "insight", "remove", unit.head)
	walk = wt.load(unit, repo.dir)
	H.eq({ "cache", "from cache" }, { walk.source, walk.steps[2].title })
	vim.fn.delete(wt.cache_path(unit, repo.dir))
	H.eq("files", wt.load(unit, repo.dir).source)
end)

H.test("cache path is content addressed under the common git dir", function()
	local repo, unit = setup()
	H.eq(git.insight_dir(repo.dir) .. "/cache/" .. unit.diff_hash .. ".json", wt.cache_path(unit, repo.dir))
	wt.save_cache(wt.cache_path(unit, repo.dir), { steps = {} })
	H.eq(1, vim.fn.filereadable(wt.cache_path(unit, repo.dir)))
end)

H.test("a matching note is not stale", function()
	local repo, unit = setup()
	write_note(repo, unit, raw_for(unit, { step("S", "a.lua:3") }))
	H.eq({ "note", nil }, { wt.load(unit, repo.dir).source, wt.load(unit, repo.dir).stale })
end)

H.test("a note with another base is stale; the cache wins over it", function()
	local repo, unit = setup()
	write_note(repo, unit, raw_for(unit, { step("from note", "a.lua:3") }, { base = repo.c3 }))
	H.eq({ "note", "base mismatch" }, { wt.load(unit, repo.dir).source, wt.load(unit, repo.dir).stale })
	wt.save_cache(wt.cache_path(unit, repo.dir), raw_for(unit, { step("from cache", "a.lua:3") }))
	H.eq({ "cache", nil }, { wt.load(unit, repo.dir).source, wt.load(unit, repo.dir).stale })
end)

H.test("a note with the right base but another head is stale", function()
	local repo, unit = setup()
	write_note(repo, unit, raw_for(unit, { step("S", "a.lua:3") }, { head = repo.c3 }))
	H.eq("head mismatch", wt.load(unit, repo.dir).stale)
end)

H.test("the worktree unit takes the note on HEAD in refs/notes/insight-worktree", function()
	local repo = H.fixture()
	repo:write("u.txt", "u1\n")
	local unit = assert(git.resolve("", repo.dir)).units[1]
	H.eq("files", wt.load(unit, repo.dir).source)
	write_note(repo, unit, { insight = 1, base = repo.c3, head = "WORKTREE", steps = { step("S", "u.txt:1") } })
	local walk = wt.load(unit, repo.dir)
	H.eq({ "note", nil, { "Overview", "S" } }, { walk.source, walk.stale, titles(walk) })
	H.eq("", repo:git("status", "--porcelain", "--", ".insight"))
end)

H.test("the worktree unit ignores the commit note of HEAD", function()
	local repo = H.fixture()
	repo:write("u.txt", "u1\n")
	local unit = assert(git.resolve("", repo.dir)).units[1]
	repo:git(
		"notes",
		"--ref",
		"insight",
		"add",
		"-m",
		vim.json.encode({ insight = 1, steps = { step("S", "u.txt:1") } }),
		repo.c3
	)
	H.eq("files", wt.load(unit, repo.dir).source)
end)

H.test("a worktree note leaves commit units without a walkthrough", function()
	local repo = H.fixture()
	local wt_unit = { base = repo.c3, head = git.WORKTREE }
	write_note(repo, wt_unit, { insight = 1, base = repo.c3, head = "WORKTREE", steps = { step("S", "a.lua:3") } })
	for _, unit in ipairs(assert(git.resolve(repo.c1 .. ".." .. repo.c3, repo.dir)).units) do
		H.eq({ "files", nil }, { wt.load(unit, repo.dir).source, wt.load(unit, repo.dir).stale })
	end
end)

H.test("a wrong anchor counts as unmatched and gives STALE", function()
	local repo, unit = setup()
	write_note(repo, unit, raw_for(unit, { step("S", "a.lua:3", "a.lua:200", "nope.lua:1", "garbage") }))
	local walk = wt.load(unit, repo.dir)
	H.eq("3 anchors unmatched", walk.stale)
	write_note(repo, unit, raw_for(unit, { step("S", "a.lua:3", "a.lua:200") }))
	H.eq("1 anchor unmatched", wt.load(unit, repo.dir).stale)
end)

H.test("unmatched anchors of a cache entry show in stale", function()
	local repo, unit = setup()
	wt.save_cache(wt.cache_path(unit, repo.dir), raw_for(unit, { step("S", "a.lua:3", "a.lua:200") }))
	local walk = wt.load(unit, repo.dir)
	H.eq("1 anchor unmatched", walk.stale)
end)

H.test("a step that matches no hunk is dropped", function()
	local repo, unit = setup()
	write_note(repo, unit, raw_for(unit, { step("lost", "zzz:1"), step("kept", "a.lua:3") }))
	H.eq({ "Overview", "kept", "Other changes" }, titles(wt.load(unit, repo.dir)))
end)

H.test("a hunk listed nowhere goes to Other changes, last", function()
	local repo, unit = setup()
	write_note(repo, unit, raw_for(unit, { step("S", "a.lua:3", "new.txt:2") }))
	local walk = wt.load(unit, repo.dir)
	H.eq({ "Overview", "S", "Other changes" }, titles(walk))
	H.eq({ unit.hunks[2].key, unit.hunks[4].key }, keys(walk.steps[3]))
	H.eq("other", walk.steps[3].kind)
end)

H.test("coverage is 100%: every hunk is in exactly one step", function()
	local repo, unit = setup()
	write_note(repo, unit, raw_for(unit, { step("S", "a.lua:3", "a.lua:3", "nonl.txt:2") }))
	local walk = wt.load(unit, repo.dir)
	local seen = {}
	for _, walk_step in ipairs(walk.steps) do
		for _, key in ipairs(keys(walk_step)) do
			seen[key] = (seen[key] or 0) + 1
		end
	end
	H.eq(4, vim.tbl_count(seen))
	H.eq(
		{ 1, 1, 1, 1 },
		vim.tbl_map(function(hunk)
			return seen[hunk.key]
		end, unit.hunks)
	)
end)

H.test("a hunk listed twice belongs to its first step only", function()
	local repo, unit = setup()
	write_note(
		repo,
		unit,
		raw_for(unit, { step("first", "a.lua:3"), step("second", "a.lua:3", "new.txt:2"), step("empty", "a.lua:3") })
	)
	local walk = wt.load(unit, repo.dir)
	H.eq({ "Overview", "first", "second", "Other changes" }, titles(walk))
	H.eq({ unit.hunks[1].key }, keys(walk.steps[2]))
	H.eq({ unit.hunks[3].key }, keys(walk.steps[3]))
	H.eq(nil, walk.stale)
end)

H.test("anchor resolution: contained line, nearest within 3, pure deletion", function()
	local repo, unit = setup()
	local function resolve(at)
		write_note(repo, unit, raw_for(unit, { step("S", at) }))
		local walk_step = wt.load(unit, repo.dir).steps[2]
		return walk_step.title == "S" and walk_step.hunks[1].hunk.key
	end
	local add, del = unit.hunks[1].key, unit.hunks[2].key
	H.eq(add, resolve("a.lua:3"))
	H.eq(del, resolve("a.lua:6"), "pure deletion uses the @@ new-side position")
	H.eq(add, resolve("a.lua:4"), "nearest, 1 line away")
	H.eq(del, resolve("a.lua:8"), "2 lines past the delete, 5 from the add")
	H.eq(add, resolve("a.lua:1"), "2 lines before the add")
	H.eq(del, resolve("a.lua:9"), "3 lines away still matches")
	H.eq(false, resolve("a.lua:10"), "4 lines away does not match")
end)

H.test("related anchors may point outside the diff and are not counted", function()
	local repo, unit = setup()
	local walk_step = step("S", "a.lua:3")
	walk_step.related = { { at = "lua/loader.lua:31", note = "caller" }, { at = "bad" } }
	write_note(repo, unit, raw_for(unit, { walk_step }))
	local walk = wt.load(unit, repo.dir)
	H.eq({ { path = "lua/loader.lua", line = 31, note = "caller" } }, walk.steps[2].related)
	H.eq(nil, walk.stale)
end)

H.test("hunk notes and step text are kept", function()
	local repo, unit = setup()
	local walk_step = { title = "S", why = "because", hunks = { { at = "a.lua:3", note = "hunk note" } } }
	write_note(repo, unit, raw_for(unit, { walk_step }))
	local walk_step = wt.load(unit, repo.dir).steps[2]
	H.eq({ "because", "hunk note" }, { walk_step.why, walk_step.hunks[1].note })
end)

H.test("bad JSON in a source is ignored", function()
	local repo, unit = setup()
	repo:git("notes", "--ref", "insight", "add", "-m", "{ not json", unit.head)
	H.eq("files", wt.load(unit, repo.dir).source)
end)

H.test("build serves a generator: raw JSON in, walkthrough out", function()
	local repo, unit = setup()
	local walk = wt.build(unit, raw_for(unit, { step("G", "nonl.txt:2") }), "generated")
	H.eq({ "generated", nil, { "Overview", "G", "Other changes" } }, { walk.source, walk.stale, titles(walk) })
end)

local H = require("tests.helpers")
local git = require("insight.git")

local function hunk(file, old_start, old_count, new_start, new_count, removed, added)
	return {
		file = file,
		old_start = old_start,
		old_count = old_count,
		new_start = new_start,
		new_count = new_count,
		removed = removed,
		added = added,
	}
end

local function hunks_without_keys(list)
	return vim.tbl_map(function(hunk)
		hunk.key = nil
		return hunk
	end, vim.deepcopy(list))
end

H.test("resolve: one revision gives one commit unit", function()
	local repo = H.fixture()
	local target = assert(git.resolve(repo.c2, repo.dir))
	H.eq(repo.c2:sub(1, 7), target.slug)
	H.eq(1, #target.units)
	H.eq({ base = repo.c1, head = repo.c2 }, { base = target.units[1].base, head = target.units[1].head })
	H.eq("c2 main change\n\nbody of c2", target.units[1].message)
end)

H.test("resolve: a range gives one unit for each commit, oldest first", function()
	local repo = H.fixture()
	local target = assert(git.resolve(repo.c1 .. ".." .. repo.c3, repo.dir))
	H.eq(
		{ repo.c2, repo.c3 },
		vim.tbl_map(function(unit)
			return unit.head
		end, target.units)
	)
	H.eq(
		{ repo.c1, repo.c2 },
		vim.tbl_map(function(unit)
			return unit.base
		end, target.units)
	)
	H.eq(repo.c1:sub(1, 7) .. ".." .. repo.c3:sub(1, 7), target.slug)
end)

H.test("resolve: a root commit has the empty tree as base", function()
	local repo = H.fixture()
	local target = assert(git.resolve(repo.c1, repo.dir))
	H.eq("4b825dc642cb6eb9a060e54bf8d69288fbee4904", target.units[1].base)
	H.eq(true, #git.hunks(target.units[1], repo.dir) > 0)
end)

H.test("resolve: a bad revision returns an error", function()
	local repo = H.fixture()
	local target, err = git.resolve("nope", repo.dir)
	H.eq(nil, target)
	H.eq("string", type(err))
end)

H.test("resolve: no argument and a dirty worktree gives one worktree unit", function()
	local repo = H.fixture()
	repo:write("untracked.txt", "u\n")
	local target = assert(git.resolve("", repo.dir))
	H.eq("wt-feat", target.slug)
	H.eq(1, #target.units)
	H.eq({ base = repo.c3, head = "WORKTREE" }, { base = target.units[1].base, head = target.units[1].head })
end)

H.test("resolve: no argument and a clean worktree reviews origin/HEAD..HEAD by commit", function()
	local repo = H.fixture()
	local target = assert(git.resolve("", repo.dir))
	H.eq(
		{ repo.c2, repo.c3 },
		vim.tbl_map(function(unit)
			return unit.head
		end, target.units)
	)
	H.eq(repo.c1, target.units[1].base)
end)

local function with_gh(pr_json, body)
	local json, argv = vim.fn.tempname(), vim.fn.tempname()
	vim.fn.writefile({ vim.json.encode(pr_json) }, json)
	vim.env.GH_PR_JSON, vim.env.GH_ARGV_FILE = json, argv
	local ok, first_result, second_result = pcall(body)
	vim.env.GH_PR_JSON, vim.env.GH_ARGV_FILE = nil, nil
	assert(ok, first_result)
	return first_result, second_result, vim.fn.readfile(argv)[1]
end

H.test("resolve: pr N uses gh and fetches the PR head", function()
	local repo = H.fixture()
	local target, _, argv = with_gh(
		{ baseRefOid = repo.c1, headRefOid = repo.c3, title = "Title", body = "PR body" },
		function()
			return git.resolve("pr 7", repo.dir)
		end
	)
	H.eq("pr view 7 --json baseRefOid,headRefOid,title,body", argv)
	H.eq("pr-7", target.slug)
	H.eq(
		{ repo.c2, repo.c3 },
		vim.tbl_map(function(unit)
			return unit.head
		end, target.units)
	)
	H.eq("PR body", target.units[1].pr_body)
	H.eq(repo.c3, repo:git("rev-parse", "FETCH_HEAD"))
end)

H.test("resolve: pr N works when the base commit exists only in origin", function()
	local repo = H.fixture()
	local clone = vim.fn.tempname()
	vim.system({ "git", "clone", "-q", "-b", "main", repo:git("remote", "get-url", "origin"), clone }):wait()
	local other = setmetatable({ dir = clone }, getmetatable(repo))
	other:git("config", "user.name", "Test")
	other:git("config", "user.email", "test@example.com")
	other:write("moved.txt", "m\n")
	local base = other:commit("main moved")
	other:git("push", "-q", "origin", "HEAD:main")
	H.eq("", vim.system({ "git", "cat-file", "-t", base }, { cwd = repo.dir, text = true }):wait().stdout)
	local target = with_gh({ baseRefOid = base, headRefOid = repo.c3, title = "T", body = "B" }, function()
		return git.resolve("pr 7", repo.dir)
	end)
	H.eq(
		{ repo.c2, repo.c3 },
		vim.tbl_map(function(unit)
			return unit.head
		end, target.units)
	)
end)

H.test("hunks: add, pure delete, rename, no newline, deleted file", function()
	local repo = H.fixture()
	local target = assert(git.resolve(repo.c1 .. ".." .. repo.c3, repo.dir))
	H.eq({
		hunk("a.lua", 2, 0, 3, 1, {}, { "NEW" }),
		hunk("a.lua", 6, 1, 6, 0, { "l6" }, {}),
		hunk("new.txt", 2, 1, 2, 1, { "beta" }, { "BETA" }),
		hunk("nonl.txt", 2, 1, 2, 1, { "y" }, { "z" }),
	}, hunks_without_keys(git.hunks(target.units[1], repo.dir)))
	H.eq({
		hunk("a.lua", 8, 1, 8, 1, { "l8" }, { "L8" }),
		hunk("gone.txt", 1, 2, 0, 0, { "g1", "g2" }, {}),
	}, hunks_without_keys(git.hunks(target.units[2], repo.dir)))
end)

H.test("hunks: the worktree unit adds untracked files as all-added hunks", function()
	local repo = H.fixture()
	repo:write("a.lua", "changed\n")
	repo:write("new_dir/u.txt", "u1\nu2")
	repo:write("empty.txt", "")
	local target = assert(git.resolve("", repo.dir))
	local hunks = git.hunks(target.units[1], repo.dir)
	H.eq(
		hunk("a.lua", 1, 8, 1, 1, { "l1", "l2", "NEW", "l3", "l4", "l5", "l7", "L8" }, { "changed" }),
		hunks_without_keys(hunks)[1]
	)
	local untracked = hunk("new_dir/u.txt", 0, 0, 1, 2, {}, { "u1", "u2" })
	untracked.untracked = true
	H.eq(untracked, hunks_without_keys(hunks)[#hunks])
	H.eq(2, #hunks)
end)

H.test("hunks: an untracked binary file gives no hunk", function()
	local repo = H.fixture()
	repo:write("img.bin", "PNG\0\1\2\nabc\0")
	repo:write("u.txt", "u\n")
	local unit = assert(git.resolve("", repo.dir)).units[1]
	H.eq(
		{ "u.txt" },
		vim.tbl_map(function(hunk)
			return hunk.file
		end, git.hunks(unit, repo.dir))
	)
end)

H.test("hunks: a binary file in a commit gives one binary hunk", function()
	local repo = H.fixture()
	repo:write("img.bin", "a\0b")
	repo:write("a.txt", "x\n")
	local sha = repo:commit("bin")
	local hunks = git.hunks(assert(git.resolve(sha, repo.dir)).units[1], repo.dir)
	H.eq(
		{ "a.txt", "img.bin" },
		vim.tbl_map(function(hunk)
			return hunk.file
		end, hunks)
	)
	H.eq({ nil, true }, { hunks[1].binary, hunks[2].binary })
	H.eq({ 0, 0, {}, {} }, { hunks[2].new_start, hunks[2].new_count, hunks[2].removed, hunks[2].added })
end)

H.test("hunks: a pure rename and a mode change are kept", function()
	local repo = H.fixture()
	repo:write("keep.txt", "one\ntwo\nthree\nfour\n")
	repo:write("run.sh", "x\n")
	repo:commit("base")
	repo:git("mv", "keep.txt", "moved.txt")
	vim.uv.fs_chmod(repo.dir .. "/run.sh", tonumber("755", 8))
	local sha = repo:commit("rename and mode")
	local hunks = git.hunks(assert(git.resolve(sha, repo.dir)).units[1], repo.dir)
	local files = vim.tbl_map(function(hunk)
		return hunk.file
	end, hunks)
	table.sort(files)
	H.eq({ "moved.txt", "run.sh" }, files)
end)

H.test("hunks: a worktree edit leaves the index alone", function()
	local repo = H.fixture()
	repo:write("untracked.txt", "u\n")
	local before = repo:git("status", "--porcelain")
	git.hunks(assert(git.resolve("", repo.dir)).units[1], repo.dir)
	H.eq(before, repo:git("status", "--porcelain"))
end)

local function c2_hunks(opts)
	local repo = H.fixture(opts)
	local unit = assert(git.resolve(repo.c2, repo.dir)).units[1]
	return git.hunks(unit, repo.dir), unit
end

H.test("keys: a line shift above a hunk keeps its key", function()
	local plain = c2_hunks()
	local shifted = c2_hunks({ top = "t1\nt2\nt3\n" })
	H.eq(plain[1].key, shifted[1].key)
	H.eq(3, plain[1].new_start)
	H.eq(6, shifted[1].new_start)
	H.eq(#plain, #shifted)
end)

H.test("keys: a content edit changes the key, other keys stay", function()
	local plain = c2_hunks()
	local edited = c2_hunks({ added = "NEW2" })
	H.eq(true, plain[1].key ~= edited[1].key)
	H.eq(plain[2].key, edited[2].key)
	H.eq(12, #plain[1].key)
end)

H.test("diff_hash: stable for the same diff, different for another", function()
	local _, first_unit = c2_hunks()
	local _, second_unit = c2_hunks()
	local _, changed_unit = c2_hunks({ added = "NEW2" })
	H.eq(first_unit.diff_hash, second_unit.diff_hash)
	H.eq(true, first_unit.diff_hash ~= changed_unit.diff_hash)
end)

H.test("diff_hash: the worktree hash covers untracked content", function()
	local repo = H.fixture()
	repo:write("u.txt", "one\n")
	local first_unit = assert(git.resolve("", repo.dir)).units[1]
	git.hunks(first_unit, repo.dir)
	repo:write("u.txt", "two\n")
	local second_unit = assert(git.resolve("", repo.dir)).units[1]
	git.hunks(second_unit, repo.dir)
	H.eq(true, first_unit.diff_hash ~= second_unit.diff_hash)
end)

H.test("blob_matches: true when the worktree file equals the new side", function()
	local repo = H.fixture()
	local head_unit = assert(git.resolve(repo.c3, repo.dir)).units[1]
	H.eq(true, git.blob_matches(head_unit, "a.lua", repo.dir))
	local old_unit = assert(git.resolve(repo.c2, repo.dir)).units[1]
	H.eq(false, git.blob_matches(old_unit, "a.lua", repo.dir))
	H.eq(false, git.blob_matches(head_unit, "gone.txt", repo.dir))
	repo:write("a.lua", "edited\n")
	H.eq(false, git.blob_matches(head_unit, "a.lua", repo.dir))
	H.eq(true, git.blob_matches({ head = "WORKTREE" }, "a.lua", repo.dir))
end)

H.test("note: reads a note from the given notes ref", function()
	local repo = H.fixture()
	H.eq(nil, git.note("insight", repo.c3, repo.dir))
	repo:git("notes", "--ref", "insight", "add", "-m", "hello", repo.c3)
	H.eq("hello\n", git.note("insight", repo.c3, repo.dir))
	H.eq(nil, git.note("insight-worktree", repo.c3, repo.dir))
end)

H.test("insight_dir: under the git common dir", function()
	local repo = H.fixture()
	H.eq(vim.uv.fs_realpath(repo.dir .. "/.git") .. "/insight", git.insight_dir(repo.dir))
end)

H.test("hunks: file names that git quotes come back plain", function()
	local repo = H.fixture()
	repo:write('q"uote.txt', "one\n")
	repo:write("tab\tx.txt", "one\n")
	repo:commit("quoted names")
	repo:write('q"uote.txt', "two\n")
	repo:write("tab\tx.txt", "two\n")
	repo:write('new "u".txt', "u\n")
	local unit = assert(git.resolve("", repo.dir)).units[1]
	local files = vim.tbl_map(function(hunk)
		return hunk.file
	end, git.hunks(unit, repo.dir))
	table.sort(files)
	H.eq({ 'new "u".txt', 'q"uote.txt', "tab\tx.txt" }, files)
	H.eq(true, git.blob_matches(unit, 'q"uote.txt', repo.dir))
end)

H.test("resolve: no argument in a repo with no commits returns an error", function()
	local repo = H.repo()
	repo:write("u.txt", "u\n")
	local ok, target, err = pcall(git.resolve, "", repo.dir)
	H.eq(true, ok, "raised")
	H.eq(nil, target)
	H.eq("string", type(err))
end)

H.test("resolve: pr N returns an error when gh is not installed", function()
	local repo = H.fixture()
	local path = vim.env.PATH
	vim.env.PATH = "/nonexistent"
	local ok, target, err = pcall(git.resolve, "pr 7", repo.dir)
	vim.env.PATH = path
	H.eq(true, ok, "raised")
	H.eq(nil, target)
	H.eq("string", type(err))
end)

H.test("resolve: pr N returns an error when the fetch fails", function()
	local repo = H.fixture()
	local target, err = with_gh({ baseRefOid = repo.c1, headRefOid = repo.c3, title = "T", body = "B" }, function()
		return git.resolve("pr 99", repo.dir)
	end)
	H.eq(nil, target)
	H.eq("string", type(err))
end)

H.test("rediff drops untracked from a file that was git-added", function()
	local repo = H.fixture()
	repo:write("n.lua", "n1\n")
	local unit = assert(git.resolve("", repo.dir)).units[1]
	git.hunks(unit, repo.dir)
	local hunk = vim.iter(unit.hunks):find(function(candidate)
		return candidate.file == "n.lua"
	end)
	H.eq(true, hunk.untracked)
	repo:git("add", "n.lua")
	git.rediff(unit, repo.dir)
	H.eq(true, vim.tbl_contains(unit.hunks, hunk))
	H.eq(nil, hunk.untracked)
end)

local git = require("insight.git")
local walkthrough = require("insight.walkthrough")
local render = require("insight.render")
local review = require("insight.review")
local agent = require("insight.agent")
local panes = require("insight.panes")
local feedback = require("insight.feedback")

local M = {}

M.session = nil

local cur = panes.current_position

local function squashed_unit(session)
	if not session.squashed then
		local units = session.target.units
		local messages = vim.tbl_map(function(unit)
			return unit.message
		end, units)
		session.squashed = {
			base = session.target.base,
			head = session.target.head,
			squashed = true,
			title = session.target.title,
			message = table.concat(messages, "\n\n"),
			pr_body = units[1].pr_body,
		}
	end
	return session.squashed
end

local NO_HUNK_INDEX = 0

local function has_hunk(position)
	return position.hunk_index > NO_HUNK_INDEX
end

local function is_first_position_of_step(position)
	return position.hunk_index <= 1
end

local function list_positions(session)
	session.entries, session.starts, session.index, session.total = {}, {}, {}, 0
	for unit_index in ipairs(session.units) do
		for step_index, step in ipairs(session.walks[unit_index].steps) do
			session.starts[unit_index .. ":" .. step_index] = #session.entries + 1
			for hunk_index = 1, math.max(#step.hunks, 1) do
				local entry = step.hunks[hunk_index]
				local position = {
					unit_index = unit_index,
					step_index = step_index,
					hunk_index = entry and hunk_index or NO_HUNK_INDEX,
					step = step,
					entry = entry,
					hunk = entry and entry.hunk,
				}
				session.entries[#session.entries + 1] = position
				if position.hunk then
					session.index[position.hunk.key] = session.index[position.hunk.key] or #session.entries
					session.total = session.total + 1
					position.hunk_number = session.total
				end
			end
		end
	end
end

local function build(session)
	session.units = session.squash and { squashed_unit(session) } or session.target.units
	session.walks = {}
	for unit_index, unit in ipairs(session.units) do
		local raw = session.generated_walkthroughs[unit]
		session.walks[unit_index] = raw and walkthrough.build(unit, raw, "generated")
			or walkthrough.load(unit, session.root)
	end
	list_positions(session)
end

local CODE_KEYS

local function selected_lines_leaving_visual_mode()
	local anchor, cursor = vim.fn.line("v"), vim.fn.line(".")
	vim.cmd("normal! \27")
	return { math.min(anchor, cursor), math.max(anchor, cursor) }
end

local function attach(session, buf)
	local saved = session.maps[buf] or {}
	session.maps[buf] = saved
	for mode, keys in pairs(CODE_KEYS) do
		for lhs, action in pairs(keys) do
			vim.api.nvim_buf_call(buf, function()
				local existing_map = vim.fn.maparg(lhs, mode, false, true)
				if existing_map.desc ~= "insight" then
					local id = mode .. lhs
					saved[id] = {
						mode = mode,
						lhs = lhs,
						old = existing_map.buffer == 1 and existing_map or (saved[id] and saved[id].old),
					}
					vim.keymap.set(mode, lhs, function()
						action(session, mode == "x" and selected_lines_leaving_visual_mode() or nil)
					end, { buffer = buf, desc = "insight" })
				end
			end)
		end
	end
end

local function detach(session, buf)
	local saved = session.maps[buf]
	if not saved then
		return
	end
	session.maps[buf] = nil
	if not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	vim.api.nvim_buf_call(buf, function()
		for _, map in pairs(saved) do
			pcall(vim.keymap.del, map.mode, map.lhs, { buffer = buf })
			if map.old then
				vim.fn.mapset(map.mode, false, map.old)
			end
		end
	end)
end

local function attach_to_buffer_in_code_window(session)
	attach(session, vim.api.nvim_win_get_buf(session.code_win))
end

local function leave_code_buffer(session)
	render.clear(session.code_buf)
	detach(session, session.code_buf)
end

local function show_code(session)
	local current = cur(session)
	local hunk = current.hunk
	if not hunk or hunk.binary then
		if hunk and session.code_buf then
			render.clear(session.code_buf)
		end
		attach_to_buffer_in_code_window(session)
		panes.winbar(session)
		return
	end
	local buf, kind, deleted = render.buffer(session.units[current.unit_index], hunk.file, session.root)
	if session.code_buf and session.code_buf ~= buf then
		leave_code_buffer(session)
	end
	session.code_buf = buf
	vim.api.nvim_win_set_buf(session.code_win, buf)
	attach(session, buf)
	session.deleted, session.kind = deleted, kind
	panes.marks(session)
	local line = math.min(render.line_of(hunk), vim.api.nvim_buf_line_count(buf))
	vim.api.nvim_win_set_cursor(session.code_win, { line, 0 })
	vim.api.nvim_win_call(session.code_win, function()
		vim.cmd("normal! zz")
	end)
	panes.winbar(session)
end

local generate

local function unit_needs_first_generation(session, unit_index)
	local unit = session.units[unit_index]
	return session.walks[unit_index].source == "files"
		and #unit.hunks > 0
		and not session.generation_requested[unit]
		and agent.available()
end

local function refresh(session)
	panes.outline(session)
	panes.context(session)
	show_code(session)
	local current = cur(session)
	if unit_needs_first_generation(session, current.unit_index) then
		generate(session, session.units[current.unit_index])
	end
end

local function go(session, entry_index)
	if entry_index then
		session.entry_index = entry_index
		refresh(session)
	end
end

local function find_position(session, from, direction, matches)
	for index = from + direction, direction > 0 and #session.entries or 1, direction do
		if matches(session.entries[index]) then
			return index
		end
	end
end

function generate(session, unit)
	if session.generation_running[unit] then
		return vim.notify("insight: the walkthrough of " .. unit.title .. " is still generating")
	end
	session.generation_requested[unit] = true
	session.generation_running[unit] = true
	vim.notify("insight: generating the walkthrough of " .. unit.title)
	agent.generate(unit, session.root, function(raw)
		session.generation_running[unit] = nil
		if not raw or M.session ~= session or not vim.tbl_contains(session.units, unit) then
			return
		end
		local current = cur(session)
		session.generated_walkthroughs[unit] = raw
		build(session)
		session.entry_index = current.hunk and session.index[current.hunk.key]
			or session.starts[current.unit_index .. ":" .. current.step_index]
			or 1
		refresh(session)
	end)
end

local function toggle_reviewed(session)
	local hunk = cur(session).hunk
	if hunk then
		session.reviewed[hunk.key] = not session.reviewed[hunk.key] or nil
		review.save_state(session.dir, session.reviewed, session.squash)
		refresh(session)
	end
end

local function review_and_next(session)
	toggle_reviewed(session)
	go(
		session,
		find_position(session, session.entry_index, 1, function(position)
			return position.hunk and not session.reviewed[position.hunk.key]
		end)
	)
end

local function toggle_squash(session)
	if #session.target.units < 2 then
		return
	end
	local hunk = cur(session).hunk
	session.squash = not session.squash
	review.save_state(session.dir, session.reviewed, session.squash)
	build(session)
	session.entry_index = hunk and session.index[hunk.key] or 1
	refresh(session)
end

local function redraw(session)
	panes.outline(session)
	panes.context(session)
	panes.winbar(session)
	panes.marks(session)
end

local function rediff(session)
	local current = cur(session)
	for unit_index, unit in ipairs(session.units) do
		if unit.head == git.WORKTREE then
			git.rediff(unit, session.root)
			walkthrough.update(session.walks[unit_index], unit)
		end
	end
	list_positions(session)
	local same_hunk_index = current.hunk
		and find_position(session, 0, 1, function(position)
			return position.hunk == current.hunk
		end)
	if same_hunk_index then
		session.entry_index = same_hunk_index
		return redraw(session)
	end
	local old_step_index = vim.iter(ipairs(session.walks[current.unit_index].steps)):find(function(_, step)
		return step == current.step
	end)
	session.entry_index = old_step_index and session.starts[current.unit_index .. ":" .. old_step_index] or 1
	if session.code_buf then
		render.clear(session.code_buf)
	end
	refresh(session)
end

CODE_KEYS = {
	n = {
		["]h"] = function(session)
			go(session, find_position(session, session.entry_index, 1, has_hunk))
		end,
		["[h"] = function(session)
			go(session, find_position(session, session.entry_index, -1, has_hunk))
		end,
		["]]"] = function(session)
			go(session, find_position(session, session.entry_index, 1, is_first_position_of_step))
		end,
		["[["] = function(session)
			local here = cur(session)
			go(
				session,
				find_position(session, session.entry_index, -1, function(position)
					return is_first_position_of_step(position)
						and (position.unit_index ~= here.unit_index or position.step_index ~= here.step_index)
				end)
			)
		end,
		["<leader>ir"] = review_and_next,
		["<leader>ic"] = feedback.comment,
		["<leader>ia"] = feedback.ask,
		["<leader>id"] = feedback.hand_back,
	},
	x = { ["<leader>ic"] = feedback.comment, ["<leader>ia"] = feedback.ask },
}

local function remember_position_for_ctrl_o()
	vim.cmd("normal! m'")
end

local function open_link(session, path, line)
	vim.api.nvim_set_current_win(session.code_win)
	remember_position_for_ctrl_o()
	vim.cmd.edit(vim.fn.fnameescape(session.root .. "/" .. path))
	local last = vim.api.nvim_buf_line_count(0)
	vim.api.nvim_win_set_cursor(session.code_win, { math.max(1, math.min(line, last)), 0 })
end

local function jump(session)
	local row = vim.api.nvim_win_get_cursor(0)[1]
	if vim.api.nvim_get_current_buf() == session.outline_buf then
		go(session, session.rows[row])
		return
	end
	local path, line = vim.api.nvim_get_current_line():match("^→ (.-):(%d+)")
	if path then
		open_link(session, path, tonumber(line))
	end
end

local function follow(session)
	local current = cur(session)
	local hunk = current.hunk
	if vim.api.nvim_get_current_win() ~= session.code_win or vim.api.nvim_get_current_buf() ~= session.code_buf then
		return
	end
	attach(session, session.code_buf)
	if not hunk then
		return
	end
	local line = vim.api.nvim_win_get_cursor(session.code_win)[1]
	for _, other_hunk in ipairs(panes.file_hunks(session.units[current.unit_index], hunk.file)) do
		local first = render.line_of(other_hunk)
		if other_hunk ~= hunk and line >= first and line <= render.last_of(other_hunk) then
			session.entry_index = find_position(session, 0, 1, function(position)
				return position.hunk == other_hunk
			end)
			return redraw(session)
		end
	end
end

local function scratch_buf(filetype)
	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].filetype = filetype or ""
	vim.bo[buf].modifiable = false
	return buf
end

local function pane_keys(session, buf)
	local function map(lhs, action)
		vim.keymap.set("n", lhs, function()
			action(session)
		end, { buffer = buf, nowait = true })
	end
	map("<CR>", jump)
	map("x", toggle_reviewed)
	map("s", toggle_squash)
	map("R", function()
		generate(session, session.units[cur(session).unit_index])
	end)
	map("<leader>ic", feedback.comment)
	map("<leader>ia", feedback.ask)
	map("<leader>id", feedback.hand_back)
	map("q", M.close)
end

function M.open(target, root)
	M.close()
	local dir = review.dir(root, target.slug)
	local state = review.load_state(dir)
	local session = {
		root = root,
		target = target,
		dir = dir,
		path = dir .. "/review.md",
		reviewed = state.reviewed,
		squash = state.squash and #target.units > 1,
		maps = {},
		entry_index = 1,
		generated_walkthroughs = {},
		generation_requested = {},
		generation_running = {},
		open_questions = {},
	}
	M.session = session
	build(session)
	vim.cmd.tabnew()
	session.tab = vim.api.nvim_get_current_tabpage()
	session.code_win = vim.api.nvim_get_current_win()
	vim.bo.bufhidden = "wipe"
	session.outline_buf, session.context_buf = scratch_buf(), scratch_buf("markdown")
	vim.cmd("topleft vertical 34split")
	session.outline_win = vim.api.nvim_get_current_win()
	vim.api.nvim_win_set_buf(session.outline_win, session.outline_buf)
	vim.cmd.wincmd("p")
	vim.cmd("belowright 12split")
	session.context_win = vim.api.nvim_get_current_win()
	vim.api.nvim_win_set_buf(session.context_win, session.context_buf)
	vim.cmd.wincmd("p")
	for _, win in ipairs({ session.outline_win, session.context_win }) do
		vim.wo[win].winfixwidth = true
		vim.wo[win].winfixbuf = true
		vim.wo[win].wrap = win == session.context_win
		vim.wo[win].number = false
		vim.wo[win].signcolumn = "no"
		vim.wo[win].cursorline = win == session.outline_win
	end
	pane_keys(session, session.outline_buf)
	pane_keys(session, session.context_buf)
	session.group = vim.api.nvim_create_augroup("insight", { clear = true })
	vim.api.nvim_create_autocmd("BufWinLeave", {
		group = session.group,
		callback = function(event)
			detach(session, event.buf)
		end,
	})
	vim.api.nvim_create_autocmd("BufWinEnter", {
		group = session.group,
		callback = function(event)
			if event.buf == session.code_buf and vim.api.nvim_get_current_win() == session.code_win then
				attach(session, event.buf)
			end
		end,
	})
	vim.api.nvim_create_autocmd("CursorMoved", {
		group = session.group,
		callback = function()
			follow(session)
		end,
	})
	vim.api.nvim_create_autocmd({ "BufWritePost", "FileChangedShellPost" }, {
		group = session.group,
		callback = function(event)
			local name = vim.api.nvim_buf_get_name(event.buf)
			if name == session.path then
				feedback.redraw(session)
			elseif vim.startswith(name, session.root .. "/") then
				rediff(session)
			end
		end,
	})
	vim.api.nvim_create_autocmd("WinClosed", {
		group = session.group,
		callback = function(event)
			local win = tonumber(event.match)
			if win == session.code_win or win == session.outline_win or win == session.context_win then
				vim.schedule(function()
					if M.session == session then
						M.close()
					end
				end)
			end
		end,
	})
	refresh(session)
end

function M.close()
	local session = M.session
	if not session then
		return
	end
	M.session = nil
	agent.stop()
	vim.api.nvim_del_augroup_by_id(session.group)
	for buf in pairs(session.maps) do
		detach(session, buf)
	end
	feedback.close(session)
	if session.code_buf then
		render.clear(session.code_buf)
	end
	render.wipe()
	if vim.api.nvim_tabpage_is_valid(session.tab) then
		if #vim.api.nvim_list_tabpages() == 1 then
			vim.cmd.tabnew()
		end
		vim.cmd("tabclose! " .. vim.api.nvim_tabpage_get_number(session.tab))
	end
end

return M

local H = require("tests.helpers")
local insight = require("insight")
local view = require("insight.view")

local press = H.press
local key_of = H.key_of

local function on_hunk(session)
	vim.api.nvim_set_current_win(session.code_win)
	press("]h")
end

H.test("<leader>ir persists across close and reopen", function()
	H.review(function(session, repo)
		on_hunk(session)
		local key = key_of(session)
		press(",ir")
		H.eq(true, session.reviewed[key])
		insight.close()
		insight.open("")
		session = view.session
		H.eq(true, session.reviewed[key])
		H.eq(
			true,
			table
				.concat(vim.api.nvim_buf_get_lines(session.outline_buf, 0, -1, false), "\n")
				:find("reviewed 1/6", 1, true) ~= nil
		)
		vim.api.nvim_set_current_win(session.outline_win)
		press("s")
		insight.close()
		insight.open("")
		H.eq(1, #view.session.units, "the squash flag persists")
	end)
end)

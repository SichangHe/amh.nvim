-- A newcomer without a login file: `nvim --headless -u NONE -l tests/newcomer.lua`. 2026-12-29: about 15 s after the start, with nothing opened, the updater's
-- reload threw at `conv` (nil), and said "new voice core" though none was new; the sidebar stayed blank.
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.opt.rtp:prepend(vim.fn.getcwd())
local fails, told = 0, {}
local function ck(name, ok, info) if not ok then fails = fails + 1 print(("FAIL %s: %s"):format(name, vim.inspect(info))) end end
vim.notify = function(m) told[#told + 1] = m end
require("zulip").setup({ zuliprc = "/nonexistent/zuliprc", update = { auto = false }, voice = { autoplay = false } })
local core, update = require("zulip.core"), require("zulip.update")
local changed
if core.current_path() then
    update.core_refresh(function(_, c) changed = c end, true)
    ck("a core not in use yet is no new one", changed == false, changed)
end
local err = "not called"
require("zulip.reload").at_once(function(e) err = e end)
vim.wait(5000, function() return err ~= "not called" end)
ck("a reload with nothing opened", err == nil, err)
vim.cmd("Zulip")
local sidebar = require("zulip.sidebar")
local function text() return sidebar.buf and table.concat(vim.api.nvim_buf_get_lines(sidebar.buf, 0, -1, false), "\n") or "" end
vim.wait(5000, function() return text():find("Download zuliprc", 1, true) end)
ck("the sidebar says what to do", text():find("Download zuliprc", 1, true), text())
ck("and nobody is told to wait", not table.concat(told, "\n"):find("reconnecting"), told)
if fails > 0 then os.exit(1) end
print("newcomer ok")
os.exit(0)

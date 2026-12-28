--- The demo video's play: the real plugin in the made-up world of `tests/e2e`, played by a script. `record.sh` records it. Nobody's real conversations, names or paths are in it.
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.o.termguicolors, vim.o.background = true, "light"
vim.o.showtabline, vim.o.laststatus, vim.o.ruler, vim.o.showmode, vim.o.shortmess = 2, 0, false, false, "filnxtToOFcI"
vim.o.wrap, vim.o.linebreak, vim.o.swapfile = true, true, false
package.path = vim.fn.getcwd() .. "/tests/e2e/?.lua;" .. package.path
vim.api.nvim_set_hl(0, "DemoCaption", { fg = "#ffffff", bg = "#1f4e9c", bold = true })
local function caption(text) vim.o.tabline = "%#DemoCaption#  " .. text:gsub("%%", "%%%%"); vim.cmd.redrawtabline() end

local play
local function sleep(ms) vim.defer_fn(function()
    local ok, err = coroutine.resume(play)
    if not ok then vim.fn.writefile({ tostring(err) }, vim.env.DEMO_ERR); vim.cmd("qa!") end
end, ms) coroutine.yield() end
local function wait(what, cond, ms)
    for _ = 1, (ms or 10000) / 50 do if cond() then return end sleep(50) end
    error("never happened: " .. what)
end
--- Keys as a person presses them.
local function press(keys) vim.api.nvim_feedkeys(vim.keycode(keys), "mt", false) end
local function type(text) for c in text:gmatch(".") do press(c) sleep(45) end end

local w
local function any_buf(pattern) return vim.iter(vim.api.nvim_list_wins()):any(function(win)
    return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n"):find(pattern, 1, true) ~= nil end) end
--- The words come into the recognizer one after another, after what was said before.
local take = ""
local function say(text)
    for word in text:gmatch("%S+") do take = vim.trim(take .. " " .. word) w.mic("partial", take) sleep(230) end
end

local function run()
    local conv, hf = require("zulip.conversation"), require("zulip.handsfree")
    local function topic() return conv.current and conv.current.topic end
    caption("Your coding agents write to you in Zulip. amh.nvim shows them in Neovim.")
    sleep(1500)
    vim.cmd.echo('""')   -- the recorder answers no question about the terminal's background, and Neovim says so
    press(vim.g.mapleader .. "oz")
    wait("the list", function() return any_buf("login_page") end)
    sleep(2500)
    caption("Each agent has its own conversation. <Enter> opens one, and it is read aloud.")
    wait("in the list", function() return vim.fn.search("login_page", "w") > 0 end)
    sleep(800)
    press("<CR>")
    wait("the conversation", function() return topic() == "login_page" and any_buf("sign-in form") end)
    sleep(9000)
    caption("<Enter> writes an answer, and <Enter> again sends it.")
    press("<CR>")
    sleep(700)
    press("i")
    type("Good. Yes, add the test too.")
    sleep(500)
    press("<Esc>")
    sleep(400)
    press("<CR>")
    wait("the answer is shown", function() return any_buf("Yes, add the test too") end)
    sleep(2500)
    caption("Hands-free: press c. The microphone is now open.")
    press("c")
    wait("voice control", function() return hf.on end)
    sleep(2500)
    caption('Say: "tornado, switch to search speed"')
    w.mic("kws", "TORNADO")
    sleep(300)
    say("tornado switch to search speed")
    wait("the switch", function() return topic() == "search_speed" end)
    sleep(8500)
    caption('Say: "attention ..." to answer, and "tomato" to send')
    w.mic("kws", "ATTENTION")
    sleep(500)
    say("attention Great, use the index. How long does the slowest search take now?")
    sleep(900)
    say("tomato")
    w.mic("kws", "TOMATO")
    wait("the spoken answer is sent", function() return vim.iter(w.messages()):any(function(m) return m.sender_id == 1 and m.content:find("slowest search") ~= nil end) end)
    sleep(2500)
    w.post("search_speed", "The slowest one takes 40 ms now. It took 900 ms before.")
    sleep(5500)
    caption("github.com/SichangHe/amh.nvim")
    sleep(3000)
    vim.cmd("qa!")
end

vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = function() vim.schedule(function()
    local e2e = require("lib")
    w = e2e.start({ ms_per_char = 55, seed = function(world)
        world.post("release_notes", "The release notes for 2.4 are ready to read.", { unread = false })
        world.post("search_speed", "Search was slow because every request read the whole table.\n\nI tried an index on the title. It makes the common search 20 times faster. Shall I keep it?")
        world.post("login_page", "The sign-in form works again.\n\nThe button did nothing when the name had a space in it. I fixed that in `login.py`.\n\nShall I also add a test for it?")
    end })
    play = coroutine.create(run)
    local ok, err = coroutine.resume(play)
    if not ok then vim.fn.writefile({ tostring(err) }, vim.env.DEMO_ERR) vim.cmd("qa!") end
end) end })
vim.g.mapleader = " "

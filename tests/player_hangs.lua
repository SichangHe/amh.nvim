-- 🧑 "It gets stuck if I switch from the Mac default voice or sound I O to the Headphone." The player process lived on without playing, and nothing noticed.
-- `ZULIP_VOICE_CORE_LIB=... nvim --headless -u NONE -l tests/player_hangs.lua`
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.opt.rtp:prepend(vim.fn.getcwd())
local config = require("zulip.config")
local voice, player = require("zulip.voice"), require("zulip.player")
local failures = 0
local function check(name, got, want)
    if not vim.deep_equal(got, want) then
        failures = failures + 1
        print(("FAIL %s: got %s, want %s"):format(name, vim.inspect(got), vim.inspect(want)))
    end
end
local told = {}
vim.notify = function(m) told[#told + 1] = m end
config.voice.local_tts = nil
voice.tts = function(texts, idx, cb) vim.schedule(function() cb(nil, { id = "b" .. idx, firstIdx = idx, texts = texts, offsetsMs = { 0 }, durationMs = 300 }) end) end
voice.fetch = function(b, cb) b.bytes = "x"; cb() end
voice.play_earcon = function(_, then_do) if then_do then vim.schedule(then_do) end end
player.HUNG_MS = 300
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local function starts() return #vim.fn.glob(dir .. "/start.*", true, true) end
local function read(key, play)
    vim.fn.delete(dir, "rf"); vim.fn.mkdir(dir, "p")
    vim.fn.writefile({ "#!/bin/sh", "cat >/dev/null", ": > " .. dir .. "/start.$$", play }, dir .. "/play")
    vim.fn.setfperm(dir .. "/play", "rwxr-xr-x")
    config.voice.play_cmd = { dir .. "/play" }
    local buf, marked = vim.api.nvim_create_buf(false, true), {}
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Hello there." })
    player.read(buf, key, { { id = 1, sender_id = 2, sender_full_name = "P2", timestamp = 0, content = "Hello there.", flags = { "read" } } }, 0, function(id) marked[#marked + 1] = id end)
    return marked
end

do -- the first player hangs, the next one plays: the reading goes on by itself, to its end
    local marked = read("a", ("[ -e %s/hung ] || { : > %s/hung; exec sleep 60; }; sleep 0.2"):format(dir, dir))
    check("one hang: the reading ends", vim.wait(15000, function() return #marked == 1 and player.run == nil end, 20), true)
    check("one hang: played twice", starts(), 2)
    check("one hang: no error", told, {})
end

do -- every player hangs: said once, and the reading stops
    local marked = read("b", "exec sleep 60")
    check("hangs again: stopped", vim.wait(20000, function() return player.run == nil end, 20), true)
    check("hangs again: tried twice", starts(), 2)
    check("hangs again: not taken as heard", marked, {})
    check("hangs again: told", #vim.tbl_filter(function(m) return m:find("hangs", 1, true) end, told), 1)
end

if failures > 0 then print("FAILED " .. failures); os.exit(1) end
print("player hangs ok")
os.exit(0)

-- A command said to a sleeping wstt whose words come late, as on a slow Mac (`standby_real.lua`): it runs, once, with and without the end word, and what was said before the command word is
-- no command: `nvim --headless -u NONE -l tests/standby_command.lua`. `CASE=1..4`: only that one.
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.opt.rtp:prepend(vim.fn.getcwd())
local config = require("zulip.config")
local api, conv, voice, player, hf, stream = require("zulip.api"), require("zulip.conversation"), require("zulip.voice"), require("zulip.player"), require("zulip.handsfree"), require("zulip.stream")
local lib = require("zulip.core").lib()
if not pcall(function() return lib.vs_transcribed end) then
    print("standby_command skipped: the core library has no vs_transcribed yet") os.exit(0)
end
local fails = 0
local function ck(name, ok, info) if not ok then fails = fails + 1 print("FAIL " .. name .. ": " .. vim.inspect(info)) end end
local v = config.voice
v.autoplay, v.recent = false, false
v.start_word, v.end_word, v.command_word, v.cancel_word = "attention", "tomato", "tornado", "potato"
v.local_stt = { "wstt" }
vim.notify = function() end
voice.play_earcon = function(_, done) if done then vim.schedule(done) end end
voice.earcon = function() end
voice.say = function(_, done) if done then vim.schedule(function() done(true) end) end end
player.read = function() end
api.account = { user_id = 1, site = "https://x.y" }
api.request = function(method, path, _, cb)
    if method == "GET" and path == "/messages" then vim.schedule(function() cb(nil, { messages = {} }) end) end
    return { kill = function() end }
end
local sent = {}
require("zulip.outbox").submit = function(item) sent[#sent + 1] = item.params.content end
local A = { key = "1/a", name = "a", stream_id = 1, topic = "a", channel = "c" }
require("zulip.sidebar").start_events, require("zulip.sidebar").refresh = function() end, function() end
local B = { key = "2/b", name = "bridge", stream_id = 2, topic = "bridge", channel = "c" }
require("zulip.sidebar").rows = { A, B }
-- the made-up wstt
local old, asked, told, err, spawn = false, nil, {}, nil, voice.spawn
stream.can = function(o) return not old and (o == "--standby" or o == "done:") end
voice.spawn = function(cmd, opts, on_exit)
    if not vim.tbl_contains(cmd, "record") then return spawn(cmd, opts, on_exit) end
    asked, err, told = cmd, function(s) opts.stderr(nil, s) end, {}
    return { pid = vim.fn.getpid(), write = function(_, s) told[#told + 1] = { vim.trim(s), vim.uv.now() } end, kill = function() vim.schedule(function() on_exit({ code = 0, stdout = "", stderr = "" }) end) end }
end
local function wait(ms, f) return vim.wait(ms, f or function() return false end, 10) end
local function open() return hf.reply ~= nil end


local C = "\r\27[2K"
local life, shown = vim.uv.new_timer(), C   -- the real one repeats its text, else it counts as dead
-- { name, seconds from the command word to its text, seconds to the end word or nil, the text }
local cases = {
    { "late text", 11, nil, "so I said yes. Tornado. Switch to bridge." },
    { "late text after the end word", 9, 3, "Tornado. Switch to bridge. Tomato." },
    { "quick text", 0.6, nil, "Tornado. Switch to bridge." },
    { "quick text and end word", 1, 2, "Tornado, switch to bridge. Tomato." },
}
for i, c in ipairs(cases) do
    if not vim.env.CASE or tonumber(vim.env.CASE) == i then
        conv.open(A)
        hf.toggle(conv.ctxs[A.key])
        wait(3000, function() return hf.on end) wait(400)
        err("streaming input\n") err("\nmode: standby 0.000\n") err("\ndone: 0.000\n")
        wait(600)
        life:start(3000, 3000, vim.schedule_wrap(function() err(shown) end))
        local t0, texted, ended = vim.uv.now(), false, not c[3]
        err("\nkws: TORNADO t=12.000\n\nmode: live 9.500\n\ndone: 9.500\n")
        wait(300)
        ck(c[1] .. ": the word opens command mode", hf.in_command(), nil)
        while not (texted and ended) do
            wait(100)
            local s = (vim.uv.now() - t0) / 1000
            if not ended and s >= c[3] then ended = true err("\nkws: TOMATO t=15.000\n") end
            if not texted and s >= c[2] then texted, shown = true, C .. c[4] err(shown) err("\ndone: " .. (c[3] and "15.100" or "14.000") .. "\n") end
            if texted and c[3] and c[3] > c[2] and ended then err("\ndone: 15.200\n") end
        end
        ck(c[1] .. ": the command runs", wait(5000, function() return conv.current.key == B.key end), conv.current.key)
        ck(c[1] .. ": command mode ends", wait(c[3] and 4000 or 12000, function() return not hf.in_command() end), nil)
        ck(c[1] .. ": wstt is sent to sleep", wait(8000, function() return #told > 0 and told[#told][1]:find("^standby") ~= nil end), told)
        ck(c[1] .. ": nothing is posted", #sent == 0, sent)
        life:stop() shown = C
        hf.toggle(conv.ctxs[A.key]) wait(300)
    end
end
hf.shutdown()
if fails > 0 then print("FAILED " .. fails) os.exit(1) end
print("standby_command ok")
os.exit(0)

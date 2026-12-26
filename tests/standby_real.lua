-- What a real `wstt record --standby` wrote on a slow Mac (made voices; 2026-12-26), with its times: `nvim --headless -u NONE -l tests/standby_real.lua`. The first text
-- comes 5 to 11 s after the start word, once only after the end word: the reply still goes, whole, without what was said before the start word, and once.
-- `VOICE=daniel` or `samantha`: only that one.
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.opt.rtp:prepend(vim.fn.getcwd())
local config = require("zulip.config")
local api, conv, voice, player, hf, stream = require("zulip.api"), require("zulip.conversation"), require("zulip.voice"), require("zulip.player"), require("zulip.handsfree"), require("zulip.stream")
local lib = require("zulip.core").lib()
if not pcall(function() return lib.vs_transcribed end) then
    print("standby_real skipped: the core library has no vs_transcribed yet") os.exit(0)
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
require("zulip.sidebar").rows = { A }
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

local C, T = "\r\27[2K", "So that was the bridge. Attention! Please move the blue chair next to the window. Tomato."
local takes = {
    samantha = {
        { 0.13, "streaming input\n" },
        { 0.71, "\nmode: standby 0.000\n" },
        { 0.97, "\ndone: 0.000\n" },
        { 5.81, C },
        { 6.16, "\nspeech: start 4.352\n" },
        { 10.85, C },
        { 12.07, "\nspeech: end 9.216\n" },
        { 13.28, "\nspeech: start 10.240\n" },
        { 15.86, C },
        { 15.87, "\nkws: ATTENTION t=12.288\n\nmode: live 9.338\n\ndone: 9.338\n" },
        { 20.86, C },
        { 21.88, "\nkws: TOMATO t=16.640\n" },
        { 21.9, "\nmode: standby 16.640\n" },
        { 21.91, "\ndone: 9.338\n" },
        { 22.61, "\nspeech: end 17.152\n" },
        { 25.6, "\nspeech: start 19.456\n" },
        { 25.93, C },
        { 28.75, "\nseg: 0 9.338 " .. T .. "\n\ndone: 16.640\n" },
        { 31.83, "\nspeech: end 24.320\n" },
        { 33.96, C .. T },
    },
    daniel = {
        { 0.12, "streaming input\n" },
        { 0.79, "\nmode: standby 0.000\n" },
        { 1.06, "\ndone: 0.000\n" },
        { 5.94, C },
        { 5.95, "\nspeech: start 4.352\n" },
        { 11.21, C },
        { 11.79, "\nspeech: end 9.216\n" },
        { 13.05, "\nspeech: start 10.240\n" },
        { 15.48, "\nkws: ATTENTION t=12.288\n" },
        { 15.48, "\nmode: live 9.338\n\ndone: 9.338\n" },
        { 16.4, C },
        { 21.05, C .. "So that was the bridge. Attention, please." },
        { 21.06, "\ndone: 12.544\n" },
        { 21.62, "\nkws: TOMATO t=16.896\n" },
        { 21.62, "\nmode: standby 16.896\n\ndone: 12.544\n" },
        { 22.27, "\nspeech: end 17.408\n" },
        { 23.35, C .. T },
        { 23.35, "\ndone: 16.640\n" },
        { 23.35, "\nseg: 0 9.338 " .. T .. "\n" },
        { 23.35, "\ndone: 16.896\n" },
        { 25.03, "\nspeech: start 19.712\n" },
        { 28.54, C .. T },
        { 31.04, "\nspeech: end 24.576\n" },
        { 33.79, C .. T },
    },
}
conv.open(A)
for _, name in ipairs(vim.env.VOICE and { vim.env.VOICE } or { "samantha", "daniel" }) do
    sent = {}
    hf.toggle(conv.ctxs[A.key])
    wait(3000, function() return hf.on end)
    local from, start, opened = 11, vim.uv.now(), 0   -- nothing happens before
    local closed_early
    for _, l in ipairs(takes[name]) do
        if l[1] > 34 then break end
        local at = l[1] < 5 and l[1] * 100 or 100 + (l[1] - from) * 1000
        wait(math.max(0, start + at - vim.uv.now()))
        err(l[2])
        if l[2]:find("kws: ATTENTION") then wait(200) ck(name .. ": the word opens the reply", open(), nil) opened = 1
        elseif opened == 1 and #sent == 0 and not open() then closed_early = closed_early or l[1] end
    end
    ck(name .. ": the reply goes once and whole", wait(6000, function() return #sent > 0 end) and #sent == 1 and sent[1] == "Please move the blue chair next to the window.", { sent = sent, closed_before = closed_early })
    wait(1500)
    ck(name .. ": nothing more comes of it", #sent == 1 and not open(), sent)
    hf.toggle(conv.ctxs[A.key]) wait(300)
end
hf.shutdown()
if fails > 0 then print("FAILED " .. fails) os.exit(1) end
print("standby_real ok")
os.exit(0)

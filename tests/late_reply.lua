-- A reply whose last words are transcribed after it ended, or after it was sent by hand, goes to the conversation it was said in, not to the one shown by then
-- (2026-12-26, found by review; 🧑 2026-12-19 "things get sent to the wrong thread"): `nvim --headless -u NONE -l tests/late_reply.lua`.
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.opt.rtp:prepend(vim.fn.getcwd())
local config = require("zulip.config")
local api, conv, voice, player, hf = require("zulip.api"), require("zulip.conversation"), require("zulip.voice"), require("zulip.player"), require("zulip.handsfree")
local fails = 0
local function ck(name, ok, info) if not ok then fails = fails + 1 print("FAIL " .. name .. ": " .. vim.inspect(info)) end end
config.voice.autoplay = false
config.voice.start_word, config.voice.end_word, config.voice.command_word, config.voice.cancel_word = "attention", "tomato", "tornado", "potato"
config.voice.local_stt = { vim.fn.getcwd() .. "/tests/fake/wstt" }
vim.env.WSTT_FAKE_SCRIPT, vim.env.WSTT_FAKE_ARGS, vim.env.WSTT_FAKE_FINAL = vim.fn.tempname(), vim.fn.tempname(), ""
vim.fn.writefile({}, vim.env.WSTT_FAKE_SCRIPT)
local said = {}
vim.notify = function(m) said[#said + 1] = m end
voice.play_earcon = function(_, done) if done then vim.schedule(done) end end
voice.earcon = function() end
voice.say = function(_, done) if done then vim.schedule(function() done(true) end) end end
player.read = function() end
api.account = { user_id = 1, site = "https://x.y" }
api.request = function(method, path, _, cb)   -- nothing else is answered
    if method == "GET" and path == "/messages" then vim.schedule(function() cb(nil, { messages = {} }) end) end
    return { kill = function() end }
end
local sent = {}
require("zulip.outbox").submit = function(item) sent[#sent + 1] = { item.params.topic, item.params.content } end
local A = { key = "1/a", name = "a", stream_id = 1, topic = "a", channel = "c" }
local B = { key = "2/b", name = "b", stream_id = 2, topic = "b", channel = "c" }
local U = { key = "3/u", name = "urgent > u", stream_id = 3, topic = "u", channel = "urgent" }
require("zulip.sidebar").start_events = function() end
require("zulip.sidebar").rows = { A, B, U }
require("zulip.sidebar").refresh = function() end
conv.open(A)
hf.toggle(conv.ctxs[A.key])
vim.wait(8000, function() return hf.on end, 20)
vim.wait(300, function() return false end)   -- the core hears of the threads
conv.open(B)
vim.wait(500, function() return false end)   -- and of the switch
vim.api.nvim_buf_set_lines(conv.context().compose(), 0, -1, false, { "typed for b" })
local act = hf.act
act.send_late({ thread = "a", text = "late words", utts = {} })
ck("late words of a hand send go to their conversation", vim.deep_equal(sent, { { "a", "late words" } }), sent)
act.send({ text = "two\nlines", thread = "a" })
ck("so does a reply that ended before its last words were there", vim.deep_equal(sent[2], { "a", "two\nlines" }), sent)
act.send_late({ thread = "urgent > u", text = "yes" })
ck("an urgent conversation is found by the name shown", vim.deep_equal(sent[3], { "u", "yes" }), sent)
act.send_late({ thread = "gone", text = "nobody" })
ck("an unknown one: nothing is sent, and it is said", #sent == 3 and said[#said]:find("not sent", 1, true) ~= nil, { sent, said[#said] })
ck("the box of the conversation shown is untouched", vim.api.nvim_buf_get_lines(conv.composes[B.key], 0, -1, false)[1] == "typed for b" and conv.current.key == B.key, conv.current.key)
require("zulip.sidebar").rows = { B }
act.send_late({ thread = "a", text = "still known" })
ck("one that has left the list is still found", vim.deep_equal(sent[4], { "a", "still known" }), sent)
hf.shutdown()
if fails > 0 then print("FAILED " .. fails) os.exit(1) end
print("late_reply ok")
os.exit(0)

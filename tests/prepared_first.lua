-- The service's own (prepared) speech ends a wait, though the request for the same chunk is still unanswered (web log 2026-12-26 23:28: 24 s of loading sound,
-- the prepared speech was ready after 4 s). `nvim --headless -u NONE -l tests/prepared_first.lua`
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.opt.rtp:prepend(vim.fn.getcwd())
local config, player, voice = require("zulip.config"), require("zulip.player"), require("zulip.voice")
local failures = 0
local function check(name, ok, detail)
    if not ok then failures = failures + 1; print(("FAIL %s %s"):format(name, detail or "")) end
end
vim.notify = function() end
config.voice.local_tts = {}
config.voice.play_cmd = { "sh", "-c", "sleep 5", "play" }
voice.relay_id = 5
require("zulip.api").account = { user_id = 1 }
local asked, fetched = {}, {}
voice.tts = function(texts) asked[#asked + 1] = texts end   -- never answered
voice.fetch = function(bundle, on_done)
    fetched[#fetched + 1] = bundle.id
    bundle.bytes = "x"
    vim.schedule(on_done)
end
local function prepared(id, message_id, texts)
    local offsets = {}
    for i = 1, #texts do offsets[i] = 1000 * (i - 1) end
    voice.handle({ stream_id = 5, sender_id = 9, timestamp = os.time(), content = vim.json.encode({ voice = 1, op = "result", id = id, proactive = true, bundle = true,
        messageId = message_id, firstIdx = 0, texts = texts, offsetsMs = offsets, durationMs = 1000 * #texts, audioURL = "http://127.0.0.1/x" }) })
end
local buf = vim.api.nvim_create_buf(false, true)
player.read(buf, "k", { { id = 7, sender_id = 2, sender_full_name = "P2", timestamp = 0, content = "One paragraph here.", flags = { "read" } } }, 0, function() end)
check("asked for", vim.wait(3000, function() return asked[1] end, 10))
local function state() return player.run and player.run.state end
prepared("other", 8, asked[1] or { "x" })
prepared("stale", 7, { "Another wording." })
vim.wait(200, function() return false end)
check("another message's speech, or an older wording, ends no wait", state() == "loading" and #fetched == 0, vim.inspect({ state(), fetched }))
prepared("right", 7, asked[1] or { "x" })
check("the prepared speech plays", vim.wait(1000, function() return state() == "playing" end, 10), tostring(state()))
check("fetched once", vim.deep_equal(fetched, { "right" }), vim.inspect(fetched))
player.stop()
print(failures == 0 and "prepared_first ok" or ("%d failures"):format(failures))
os.exit(failures == 0 and 0 or 1)

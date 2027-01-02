-- 🧑 "Back end, next are also slow." ("back and next")
-- Speech made for a message is played again without being made again, unless the message was edited. `nvim --headless -u NONE -l tests/back_reuses_speech.lua`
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
require("zulip.api").account = { user_id = 1 }
local asked = {}
voice.tts = function(texts, from, on_done)
    asked[#asked + 1] = table.concat(texts, "|")
    vim.schedule(function() on_done(nil, { firstIdx = from, texts = texts, offsetsMs = vim.tbl_map(function() return 0 end, texts), durationMs = 1000, bytes = "x" }) end)
end
local buf = vim.api.nvim_create_buf(false, true)
local function read(id, content)
    asked = {}
    player.read(buf, "k", { { id = id, sender_id = 2, sender_full_name = "P2", timestamp = 0, content = content, flags = { "read" } } }, 0, function() end)
    check("plays " .. content, vim.wait(3000, function() return player.run and player.run.state == "playing" end, 10))
end
read(7, "One paragraph here.")
check("made the first time", #asked == 1, vim.inspect(asked))
read(8, "Another message.")
read(7, "One paragraph here.")
check("not made again", #asked == 0, vim.inspect(asked))
read(7, "One edited paragraph.")
check("an edited message is made anew", #asked == 1, vim.inspect(asked))
for id = 10, 13 do read(id, "Message " .. id .. ".") end
read(7, "One edited paragraph.")
check("only the last messages are kept", #asked == 1, vim.inspect(asked))
player.stop()
print(failures == 0 and "back_reuses_speech ok" or ("%d failures"):format(failures))
os.exit(failures == 0 and 0 or 1)

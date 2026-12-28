--- `gx` in a conversation opens an ordinary link too, and `gvp` switches previews (`p` dictates): `nvim --headless -u NONE -l tests/link_keys.lua`.
vim.opt.rtp:prepend(vim.fn.getcwd())
local api, config, conv = require("zulip.api"), require("zulip.config"), require("zulip.conversation")
local bad = false
local function ck(name, got, want)
    local ok = vim.deep_equal(got, want)
    bad = bad or not ok
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ": " .. vim.inspect(got)))
end
api.connect = function(_, on_done) api.account = { user_id = 1, site = "https://x" }; on_done() end
api.request = function(_, _, _, on_done) on_done(nil, { messages = { { type = "stream", stream_id = 5, display_recipient = "AMH", subject = "a", id = 4, flags = { "read" }, sender_id = 2, sender_full_name = "b", content = "See [this](https://one.example/a) or https://two.example/b now.", timestamp = 1 } } }) end
require("zulip.events").start = function() end
config.voice.autoplay = false
local opened = {}
vim.ui.open = function(url) opened[#opened + 1] = url end
conv.open({ key = "5/a", name = "AMH > a", stream_id = 5, topic = "a", n_unread = 0 })
vim.wait(1000, function() return vim.fn.search("one.example", "nw") > 0 end)
vim.fn.search("one.example", "w")
vim.api.nvim_feedkeys("gx", "xt", false)
vim.fn.search("two.example", "w")
vim.api.nvim_feedkeys("gx", "xt", false)
ck("gx opens the link under the cursor", opened, { "https://one.example/a", "https://two.example/b" })
local before = config.previews
vim.api.nvim_feedkeys("gvp", "xt", false)
ck("gvp switches previews", config.previews, not before)
if bad then os.exit(1) end
print("link keys ok")

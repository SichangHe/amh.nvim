--- `:checkhealth zulip`: what is missing. Takes well under 1 s, starts nothing.
local M = {}

function M.check()
    local h, config = vim.health, require("zulip.config")
    h.start("reading and replying")
    for _, name in ipairs({ "curl", "git" }) do
        if vim.fn.executable(name) == 1 then h.ok(name) else h.error(name .. " not found") end
    end
    local readable, lines = pcall(vim.fn.readfile, vim.fn.expand(config.zuliprc))
    local account, missing = nil, "cannot be read"
    if readable then account, missing = require("zulip.api").parse_zuliprc(lines) end
    if account then h.ok(config.zuliprc) else h.error(config.zuliprc .. ": " .. missing, "in Zulip open Settings, Account & privacy, API key, Download zuliprc") end
    local ok, err = pcall(require("zulip.core").lib)
    if ok then h.ok("voice core") else h.error(tostring(err)) end
    h.start("voice (optional)")
    for _, name in ipairs({ config.voice.play_cmd[1], "ffmpeg" }) do
        if vim.fn.executable(name) == 1 then h.ok(name) else h.warn(name .. " not found: no sound", "install ffmpeg") end
    end
    h.info(":ZulipVoiceCheck tries speech and the microphone")
end

return M

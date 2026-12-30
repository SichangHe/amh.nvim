--- The program that plays a sound and fades it out when it is stopped.
--- 🧑 Ideally, we only have cuts when the volume is low, or something like that. Otherwise it hurts the ear.
--- `ffplay` ends at once on a signal, in the middle of the wave: a bang in the speaker. `wtts --play` (from v0.4.14) takes the same signal and fades in 20 ms.
--- It plays 16-bit WAV at normal speed only, on a Mac; all else stays with `voice.play_cmd`.
local config = require("zulip.config")
local M = {}

local DEFAULT_PLAY_CMD = vim.deepcopy(config.voice.play_cmd)
local plays = {}   -- program file and its time -> whether it knows `--play` (an update while Neovim runs is asked again)

--- Whether `wtts` knows `--play`. Never waits: false until the answer of the first call is there (one short process per version).
local function known(program)
    local path = vim.uv.fs_realpath(vim.fn.exepath(program)) or ""
    local stat = vim.uv.fs_stat(path)
    if not stat then return false end
    local key = ("%s %d.%d %d"):format(path, stat.mtime.sec, stat.mtime.nsec, stat.size)
    if plays[key] == nil then
        plays[key] = false
        pcall(vim.system, { program, "--help" }, { text = true, timeout = 5000 }, function(r) plays[key] = (r.stdout or ""):find("--play", 1, true) ~= nil end)
    end
    return plays[key]
end

--- The command that plays the sound `bytes` from its standard input and fades on SIGTERM, or nil: use `voice.play_cmd`. It prints on stderr once it plays.
function M.cmd(bytes)
    local v = config.voice
    local program = v.local_tts[1]
    if #v.via > 0 or not program or vim.fs.basename(program) ~= "wtts" or not vim.deep_equal(v.play_cmd, DEFAULT_PLAY_CMD) then return nil end
    local wav = known(program) and require("zulip.local_tts").parse_wav(bytes)
    if not wav or wav.fmt:sub(1, 2) ~= "\1\0" or wav.fmt:sub(15, 16) ~= "\16\0" then return nil end
    return { program, "--play" }
end

return M

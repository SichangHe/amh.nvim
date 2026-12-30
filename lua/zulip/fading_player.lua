--- The program that plays a sound and fades it out when it is stopped.
--- 🧑 Ideally, we only have cuts when the volume is low, or something like that. Otherwise it hurts the ear.
--- `ffplay` ends at once on a signal, in the middle of the wave: a bang in the speaker. `wtts --play` (from v0.4.14) takes the same signal and fades in 20 ms.
--- It plays WAV as it is, on a Mac: another speed, a start inside another format and the like are worked out by `ffmpeg` first (the filters `ffplay` had, so it sounds the same).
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

--- `ffmpeg` works on the whole sound at once, then the player starts. Sound comes in on file 3, as `sh` gives a background program no standard input. A signal to this `sh`, also one that comes before the player runs, is passed on to the player,
--- whose exit code is its own (123: stopped); again and again until it has ended, as a signal that comes while the player is just being started is lost.
local FILTERED = [[end_player() { while kill -TERM $p 2>/dev/null; do sleep 0.05; done; }
trap 'stop=1; [ -z "$p" ] || end_player' TERM
exec 3<&0
f=$1; shift
ffmpeg -loglevel quiet -i - -af "$f" -c:a pcm_s16le -f wav - <&3 | "$@" & p=$!
exec 3<&-
[ -z "$stop" ] || end_player
wait $p; c=$?
[ -z "$stop" ] || c=123
exit $c]]

--- The command that plays the sound `bytes` from its standard input and fades on SIGTERM, or nil: use `voice.play_cmd`. It prints on stderr once it plays.
--- `filter`: `ffmpeg` audio filters to apply (nil: none).
function M.cmd(bytes, filter)
    local v = config.voice
    local program = (v.local_tts or {})[1]
    if #v.via > 0 or not program or vim.fs.basename(program) ~= "wtts" or not vim.deep_equal(v.play_cmd, DEFAULT_PLAY_CMD) or not known(program) then return nil end
    if filter then
        return vim.fn.executable("ffmpeg") == 1 and { "sh", "-c", FILTERED, "sh", filter, program, "--play" } or nil
    end
    local wav = require("zulip.local_tts").parse_wav(bytes)
    if not wav or wav.fmt:sub(1, 2) ~= "\1\0" or wav.fmt:sub(15, 16) ~= "\16\0" then return nil end
    return { program, "--play" }
end

return M

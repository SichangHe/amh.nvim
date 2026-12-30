--- Which program plays a sound, headless: `nvim --headless -u NONE -l tests/fading_player.lua`.
--- A stopped sound fades wherever a player that can fade is there (`wtts --play`), and every sound still plays where it is not. How a fade sounds is tested in works-tts (`scripts/play-test`).
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.opt.rtp:prepend(vim.fn.getcwd())
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local log = dir .. "/log"
local function program(name, lines)
    vim.fn.writefile(vim.list_extend({ "#!/bin/sh" }, lines), dir .. "/" .. name)
    vim.fn.system({ "chmod", "+x", dir .. "/" .. name })
end
local function wtts(help)
    program("wtts", { 'if [ "$1" = --help ]; then echo "' .. help .. '"; exit; fi', "trap 'echo faded >>" .. log .. "; exit 123' TERM", "cat >" .. dir .. "/played.wav",
        "echo wtts $1 >>" .. log, "echo playing >&2", "[ -e " .. dir .. "/long ] && while :; do sleep 0.02; done", "exit 0" })
end
program("ffplay", { "cat >/dev/null", "echo ffplay >>" .. log })
vim.env.PATH = dir .. ":" .. vim.env.PATH
local config = require("zulip.config")
local voice, player, fading = require("zulip.voice"), require("zulip.player"), require("zulip.fading_player")
local wav16 = require("zulip.local_tts").join_wavs({ { fmt = "\1\0\1\0\128\62\0\0\0\125\0\0\2\0\16\0", data = ("\0"):rep(3200), bytes_per_s = 32000 } })
local fails = 0
local function ck(name, ok, info) if not ok then fails = fails + 1 print("FAIL " .. name .. ": " .. vim.inspect(info)) end end
local function heard() local ok, l = pcall(vim.fn.readfile, log); os.remove(log); return ok and table.concat(l, ",") or "" end
local function tone()
    local done = false
    voice.play_earcon("done", function() done = true end)
    ck("the tone ends", vim.wait(5000, function() return done end, 5), "no end within 5 s")
    return heard()
end
local function asked() fading.cmd(wav16); vim.wait(5000, function() return fading.cmd(wav16) ~= nil end, 5) end
config.voice.local_tts = {}
ck("no wtts: ffplay", tone() == "ffplay")
config.voice.local_tts = { "wtts" }
wtts("an old one, --lines only")
fading.cmd(wav16); vim.wait(300)
ck("a wtts that cannot play: ffplay", tone() == "ffplay")
wtts("wtts --play, a new one"); asked()
local l = tone()
ck("a wtts that can: it plays", l == "wtts --play", l)
ck("not WAV: ffplay", fading.cmd("ID3 something") == nil)
ck("32-bit samples: ffplay", fading.cmd((wav16:gsub("\2\0\16\0", "\4\0\32\0", 1))) == nil)
config.voice.play_cmd = { "myplayer" }
ck("a player the user chose is kept", fading.cmd(wav16) == nil)
config.voice.play_cmd = { "ffplay", "-nodisp", "-autoexit", "-loglevel", "quiet", "-i", "-" }
vim.fn.writefile({}, dir .. "/long")
for _, sound in ipairs({ { "a tone", function() voice.play_earcon("done") end }, { "the waiting sound", function() voice.play_loading() end } }) do
    heard(); sound[2]()
    local seen = ""
    vim.wait(5000, function() local ok, t = pcall(vim.fn.readfile, log); seen = ok and table.concat(t, ",") or ""; return seen ~= "" end, 5)
    require("zulip.audio").cancel()
    vim.wait(5000, function() local ok, t = pcall(vim.fn.readfile, log); seen = ok and table.concat(t, ",") or ""; return seen:find("faded") ~= nil end, 5)
    ck(sound[1] .. " that is stopped fades, and is not begun again", seen == "wtts --play,faded", seen)
end
-- at another speed: made by ffmpeg, stopped and ended just the same
os.remove(dir .. "/long")
if vim.fn.executable("ffmpeg") == 0 then program("ffmpeg", { "cat" }) end   -- a machine without it: the sound goes through as it is
local spoken = require("zulip.local_tts").join_wavs({ { fmt = "\1\0\1\0\128\62\0\0\0\125\0\0\2\0\16\0", data = ("\0\16\0\240"):rep(8000 * 2), bytes_per_s = 32000 } })   -- 2 s
local function at_speed(stop_after)
    local code
    heard()
    local proc = voice.spawn(fading.cmd(spoken, "atempo=1.400"), { stdin = spoken, text = false }, function(r) code = r.code end)
    if stop_after then
        vim.wait(5000, function() return vim.uv.fs_stat(log) ~= nil end, 5)
        proc:kill(15)
    end
    ck("a sound at another speed ends", vim.wait(5000, function() return code ~= nil end, 5), "no end within 5 s")
    return code, heard()
end
local code, l2 = at_speed(false)
ck("at another speed: played to its end", code == 0 and l2 == "wtts --play", { code, l2 })
local f = assert(io.open(dir .. "/played.wav", "rb")); local size = #f:read("*a"); f:close()
if vim.fn.exepath("ffmpeg"):find(dir, 1, true) ~= 1 then ck("at another speed: 2 s take 1.43 s", math.abs(size / 32000 - 2 / 1.4) < 0.06, size / 32000) end
vim.fn.writefile({}, dir .. "/long")
code, l2 = at_speed(true)
ck("at another speed: a stop fades", code == 123 and l2 == "wtts --play,faded", { code, l2 })
-- stopped as soon as it is started, at any moment of that: nothing plays on
local mark = "atempo=1.4000" .. vim.fn.getpid()
for ms = 0, 38, 2 do
    local ended = false
    local proc = voice.spawn(fading.cmd(spoken, mark), { stdin = spoken, text = false }, function() ended = true end)
    vim.wait(ms, function() return false end, 1)
    proc:kill(15)
    ck("stopped after " .. ms .. " ms: it ends", vim.wait(3000, function() return ended end, 5), "still there after 3 s")
end
local function left() return vim.tbl_filter(function(p) return p.command:find(dir .. "/wtts", 1, true) or p.command:find(mark, 1, true) end, require("zulip.guard").processes()) end
ck("no player is left", vim.wait(5000, function() return #left() == 0 end, 100), left())
print(fails == 0 and "ok fading_player" or ("FAILED " .. fails))
os.exit(fails == 0 and 0 or 1)

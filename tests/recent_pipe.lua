-- The rolling recording takes the sound from wstt (`wstt record --audio-to PIPE`), whole: `nvim --headless -u NONE -l tests/recent_pipe.lua`. Needs ffmpeg.
-- Recorded through ffmpeg's avfoundation input at 96 kHz, the files held 0.40-0.46 of the time they stated.
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.opt.rtp:prepend(vim.fn.getcwd())
local fails = 0
local function ck(name, ok, info) if not ok then fails = fails + 1 print(("FAIL %s %s"):format(name, vim.inspect(info))) end end
local config, recent, voice, hf, stream = require("zulip.config"), require("zulip.recent"), require("zulip.voice"), require("zulip.handsfree"), require("zulip.stream")
if vim.fn.executable("ffmpeg") == 0 then print("recent_pipe skipped: no ffmpeg") os.exit(0) end
config.voice.recent, recent.SEGMENT_S = true, 2
config.voice.local_stt = { "wstt" }
-- wstt is started with a pipe when its help names the option
local can, asked = true, nil
stream.can = function(o) return o == "--audio-to" and can end
local spawn = voice.spawn
voice.spawn = function(cmd) asked = cmd return { pid = 1, write = function() end, kill = function() end } end
local rec = stream.start("en", { on_partial = function() end, on_exit = function() end })
ck("wstt gets the pipe", rec.audio and vim.tbl_contains(asked, "--audio-to") and vim.tbl_contains(asked, rec.audio) and vim.uv.fs_stat(rec.audio).type == "fifo", asked)
can = false
ck("an older wstt does not", stream.start("en", { on_partial = function() end, on_exit = function() end }).audio == nil and not vim.tbl_contains(asked, "--audio-to"), asked)
voice.spawn = spawn
-- a wstt that writes in real time
local function writer(path, hz) return vim.system({ "ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-re", "-f", "lavfi", "-i", "sine=frequency=" .. hz .. ":sample_rate=16000", "-f", "s16le", path }) end
hf.on = true
voice.listener = { recorder = rec }
local w = writer(rec.audio, 440)
local function run(ms, f) return vim.wait(ms, function() recent.tick() return f and f() or false end, 200) end
run(9000)
local segs = vim.deepcopy(recent.segments())
ck("files were recorded", #segs >= 3, segs)
local stated, real = 0, 0
for _, s in ipairs(segs) do
    local pcm = vim.system({ "ffmpeg", "-nostdin", "-loglevel", "error", "-i", vim.fs.joinpath(recent.dir(), s.name), "-f", "s16le", "-ar", "16000", "-ac", "1", "-" }):wait().stdout
    stated, real = stated + (s.stop - s.start) / 1000, real + #pcm / 32000
end
print(("recorded %.2f s, stated %.2f s"):format(real, stated))
ck("the files hold the time they state", real >= 0.99 * stated and real <= 1.05 * stated, { real, stated })
-- another wstt has the microphone (restarted): the recording goes on from that one
w:kill(9)
local second = { audio = recent.pipe() }
voice.listener = { recorder = second }
local w2 = writer(second.audio, 880)
local n = #recent.segments()
ck("the recording follows a new wstt", run(9000, function() return #recent.segments() >= n + 2 end), recent.segments())
w2:kill(9)
-- a wstt that never opens its end: turning voice control off still ends the recorder
voice.listener = { recorder = { audio = recent.pipe() } }
run(2500)
voice.listener, hf.on = nil, false
local ended = false
run(6000, function() recent.flush(function() ended = true end) return ended end)
ck("a recorder nobody writes to ends", ended, nil)
-- no sound at all (the input device is gone)
local lines, told, vlog, notify = {}, 0, voice.log, vim.notify
voice.log = function(f, ...) lines[#lines + 1] = f:format(...) end
vim.notify = function(m) if m:find("not being recorded") then told = told + 1 end end
local function count(text) return #vim.tbl_filter(function(l) return l:find(text, 1, true) end, lines) end
local function silent_pipe() local path = recent.pipe() return path, vim.system({ "sh", "-c", 'exec 3<>"$1"; sleep 60', "sh", path }) end
local AGAIN, INPUT = "starting the recorder again", function(path) return { "-f", "s16le", "-ar", "16000", "-ac", "1", "-i", path } end
recent.SEGMENT_S = 1
-- from wstt: the recorder is left alone, the user told once, and it goes on when sound is back
local quiet, hold = silent_pipe()
voice.listener, hf.on = { recorder = { audio = quiet } }, true
run(6000)
ck("wstt sends nothing: told once, not started again", told == 1 and count(AGAIN) == 0 and count("recording segments of") == 1, lines)
local n2 = #recent.segments()
local w3 = writer(quiet, 660)
ck("wstt sends again: the same recorder goes on", run(9000, function() return #recent.segments() >= n2 + 3 end) and count("recording segments of") == 1 and count("recording again") == 1, lines)
w3:kill(9) hold:kill(9)
voice.listener, hf.on = nil, false
run(9000, function() ended = false recent.flush(function() ended = true end) return ended end)
-- the microphone through ffmpeg: started again 3 times, then the user is told once and it stays as it is
lines, told = {}, 0
local gone, hold2 = silent_pipe()
config.voice.recent_input, hf.on = INPUT(gone), true
run(45000, function() return told > 0 end)
run(5000)
ck("a microphone without sound: 3 new starts, then told once", count(AGAIN) == 3 and told == 1, lines)
hf.on = false
run(15000, function() ended = false recent.flush(function() ended = true end) return ended end)
hold2:kill(9)
-- a muted microphone sends silence: recorded like any sound
lines, told = {}, 0
config.voice.recent_input, hf.on = { "-re", "-f", "lavfi", "-i", "anullsrc=r=16000:cl=mono" }, true
n2 = #recent.segments()
run(8000)
ck("a muted microphone is recorded, never started again", #recent.segments() >= n2 + 4 and count("recording segments of") == 1 and told == 0, lines)
hf.on = false
run(9000, function() ended = false recent.flush(function() ended = true end) return ended end)
-- ffmpeg that fails at once is not started without end
lines, told = {}, 0
config.voice.recent_input, hf.on = INPUT("/nonexistent"), true
run(8000)
ck("a failing ffmpeg: told once, no more than 4 starts", told == 1 and count("recording segments of") == 4, lines)
hf.on = false
-- a reload, with stand-ins for ffmpeg: a real one that waits on a pipe ends at the first signal on a Mac, and only on Linux hangs as one on a lost microphone does
local bin, path = vim.fn.tempname(), vim.env.PATH
vim.fn.mkdir(bin, "p")
local function stand_in(lines)
    vim.fn.writefile(vim.list_extend({ "#!/bin/sh" }, lines), bin .. "/ffmpeg")
    vim.fn.setfperm(bin .. "/ffmpeg", "rwxr-xr-x")
end
local function alive() return vim.iter(require("zulip.guard").processes()):any(function(p) return p.command:find(bin .. "/ffmpeg", 1, true) and not p.command:find("kill -0", 1, true) end) end
run(3000)
vim.env.PATH = bin .. ":" .. path
-- one that hangs is ended, though no later tick knows it
stand_in({ "trap '' INT TERM", "while :; do sleep 1; done" })
local stall = recent.STALL_SEGMENTS
hf.on, recent.KILL_S, recent.STALL_SEGMENTS = true, 3, 1000   -- else `watch` ends it before the reload
ck("the hung recorder runs", run(5000, alive))
run(6000)   -- it hangs for longer than KILL_S before the reload already
ck("it still runs at the reload", alive())
recent.STALL_SEGMENTS = stall
recent.shutdown()
ck("KILL_S counts from the reload", not vim.wait(2000, function() return not alive() end, 100))
ck("a reload ends a hung recorder", vim.wait(8000, function() return not alive() end, 100))
vim.wait(1500)
-- one that is slow to end and still finishes segments is not ended, and all of them are kept: it takes 8 s after the signal
stand_in({ "for last; do case $prev in -segment_list) list=$last ;; esac; prev=$last; done", "base=${last%-%05d.m4a}; n=0; left=1000; trap 'left=8' INT",
    "while [ $left -gt 0 ]; do sleep 1; f=$base-$(printf %05d $n).m4a; echo sound >$f; echo \"${f##*/},$n.0,$((n + 1)).0\" >>$list; n=$((n + 1)); left=$((left - 1)); done" })
hf.on = true
local before = #recent.segments()
ck("the slow recorder records", run(6000, function() return #recent.segments() >= before + 2 end), recent.segments())
local at = #recent.segments()
recent.shutdown()
ck("a recorder that still finishes segments is not ended", not vim.wait(6000, function() return not alive() end, 100))
ck("it ends by itself", vim.wait(8000, function() return not alive() end, 100))
vim.wait(500)
ck("and loses nothing", #recent.segments() >= at + 7, { at, #recent.segments() })
vim.env.PATH = path
hf.on = false
voice.log, vim.notify = vlog, notify
if fails > 0 then print("FAILED " .. fails) os.exit(1) end
print("recent_pipe ok")
os.exit(0)

-- The rolling recording takes the sound from wstt (`wstt record --audio-to PIPE`), whole: `nvim --headless -u NONE -l tests/recent_pipe.lua`. Needs ffmpeg.
-- 2026-12-26: recorded through ffmpeg's avfoundation input at 96 kHz, the files held 0.40-0.46 of the time they stated.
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
-- the microphone goes away and sends nothing more (AirPods put away, 2026-12-29): the recorder is started again, the user told once, and it records when sound is back
local lines, told, vlog, notify = {}, 0, voice.log, vim.notify
voice.log = function(f, ...) lines[#lines + 1] = f:format(...) end
vim.notify = function(m) if m:find("not being recorded") then told = told + 1 end end
local function restarts() return #vim.tbl_filter(function(l) return l:find("starting the recorder again") end, lines) end
local gone = recent.pipe()
local hold = vim.system({ "sh", "-c", 'exec 3<>"$1"; sleep 60', "sh", gone })
config.voice.recent_input, hf.on = { "-f", "s16le", "-ar", "16000", "-ac", "1", "-i", gone }, true
ck("a silent microphone: started again, 3 times", run(30000, function() return restarts() >= 3 end), lines)
ck("a silent microphone: the user is told once", told == 1, told)
local w3 = writer(gone, 660)
n = #recent.segments()
ck("sound is back: it records again", run(20000, function() return #recent.segments() >= n + 2 end), lines)
local before = restarts()
run(3 * recent.SEGMENT_S * 1000)
ck("a recorder that records is left alone", restarts() == before, lines)
w3:kill(9) hold:kill(9) hf.on = false
voice.log, vim.notify = vlog, notify
if fails > 0 then print("FAILED " .. fails) os.exit(1) end
print("recent_pipe ok")
os.exit(0)

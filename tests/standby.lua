-- The large model runs only while words are needed (`wstt record --standby`): what the plugin tells wstt and when,
-- and that nothing said around the word that wakes it is lost: `nvim --headless -u NONE -l tests/standby.lua`. A made-up wstt: the test writes its lines and reads what it is told.
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.opt.rtp:prepend(vim.fn.getcwd())
local config = require("zulip.config")
local api, conv, voice, player, hf, stream = require("zulip.api"), require("zulip.conversation"), require("zulip.voice"), require("zulip.player"), require("zulip.handsfree"), require("zulip.stream")
local lib = require("zulip.core").lib()
if not pcall(function() return lib.vs_transcribed end) then
    if hf.standby_words() ~= nil then print("FAIL a core that cannot tell when words are needed gets no standby") os.exit(1) end
    print("standby ok (the core library has no vs_transcribed yet: only that)") os.exit(0)
end
local fails = 0
local function ck(name, ok, info) if not ok then fails = fails + 1 print("FAIL " .. name .. ": " .. vim.inspect(info)) end end
local v = config.voice
v.autoplay, v.recent = false, false
v.start_word, v.end_word, v.command_word, v.cancel_word = "attention", "tomato", "tornado", "potato"
v.local_stt = { "wstt" }
local said = {}
vim.notify = function(m) said[#said + 1] = m end
voice.play_earcon = function(_, done) if done then vim.schedule(done) end end
voice.earcon = function() end
voice.say = function(_, done) if done then vim.schedule(function() done(true) end) end end
player.read = function() end
api.account = { user_id = 1, site = "https://x.y" }
api.request = function(method, path, _, cb)
    if method == "GET" and path == "/messages" then vim.schedule(function() cb(nil, { messages = {} }) end) end
    return { kill = function() end }
end
local sent = {}
require("zulip.outbox").submit = function(item) sent[#sent + 1] = item.params.content end
local A = { key = "1/a", name = "a", stream_id = 1, topic = "a", channel = "c" }
require("zulip.sidebar").start_events, require("zulip.sidebar").refresh = function() end, function() end
require("zulip.sidebar").rows = { A }
-- the made-up wstt
local old, v16, asked, told, err, spawn = false, false, nil, {}, nil, voice.spawn
stream.can = function(o) return not old and (o == "--standby" or o == "done:" or not v16 and (o == "--device" or o == "--audio-to")) end
voice.spawn = function(cmd, opts, on_exit)
    if not vim.tbl_contains(cmd, "record") then return spawn(cmd, opts, on_exit) end
    asked, err, told = cmd, function(s) opts.stderr(nil, s) end, {}
    return { pid = vim.fn.getpid(), write = function(_, s) told[#told + 1] = { vim.trim(s), vim.uv.now() } end, kill = function() vim.schedule(function() on_exit({ code = 0, stdout = "", stderr = "" }) end) end }
end
local function wait(ms, f) return vim.wait(ms, f or function() return false end, 10) end
local function last() return told[#told] and told[#told][1] end
local take = ""
local clock = 0   -- how far the made-up wstt is: with every text, past the newest word spotted
local function done(t) clock = math.max(clock, t) err(("\ndone: %.3f\n"):format(clock)) end
local function partial(t) take = vim.trim(take .. " " .. t) err("\r\27[2K" .. take) done(voice.listener.recorder.kws_s + 1) end
local function mode(m, t) err(("\nmode: %s %.3f\n\r\27[2K%s"):format(m, t, take)) if m == "live" then done(t) end end
local function open() return hf.reply ~= nil end
local life = vim.uv.new_timer()   -- the real one repeats its last text, else it counts as dead
life:start(3000, 3000, vim.schedule_wrap(function() if err and voice.listener then err("\r\27[2K" .. take) end end))

conv.open(A)
hf.toggle(conv.ctxs[A.key])
wait(3000, function() return hf.on end)
ck("wstt starts in standby with the start and the command word", table.concat(asked, " "):find("--standby ATTENTION,TORNADO", 1, true), asked)
ck("and follows the Mac's input device", table.concat(asked, " "):find("--device default", 1, true), asked)
err("recording; press Control-C to finish\n") mode("standby", 0)
wait(2600)
ck("nothing is asked while nothing is needed", #told == 0, told)

-- the start word: wstt wakes by itself, with words from before it
err("\nkws: ATTENTION t=12.000\n") mode("live", 10)
ck("the word opens the reply", wait(1000, open), told)
wait(500) partial("and then I left. Attention. Fix") wait(300) partial("the build now.") wait(2500)
ck("wstt is not sent to sleep in a reply", #told == 0, told)
err("\nkws: TOMATO t=18.500\n") partial("Tomato.")
ck("the reply goes, whole, without the words before the start word", wait(8000, function() return #sent > 0 end) and sent[1] == "Fix the build now.", sent)
ck("then wstt is told to sleep, with the second of the newest keyword", wait(6000, function() return #told > 0 end) and last() == "standby 18.500", told)

-- a start word said just then: wstt stays live, and the word counts
err("\nkws: ATTENTION t=21.000\n") mode("live", 10)
ck("a word heard while wstt still runs opens a reply", wait(1000, open), told)
partial("Attention. Second one.") wait(400) err("\nkws: TOMATO t=25.000\n") partial("Tomato.")
ck("the second reply goes", wait(8000, function() return #sent > 1 end) and sent[2] == "Second one.", sent)
ck("and wstt is told again, for the newer keyword", wait(6000, function() return last() == "standby 25.000" end), told)
mode("standby", 26)
local n = #told
wait(1500)
ck("a wstt that sleeps is told nothing more", #told == n, told)

-- a false hit: the transcript has no start word
err("\nkws: ATTENTION t=40.000\n") mode("live", 38) wait(300)
ck("a false hit opens", open(), nil)
partial("Mhm yes.") 
ck("and is undone by its transcript", wait(6000, function() return not open() end), told)
ck("wstt sleeps again", wait(6000, function() return last() == "standby 40.000" end), told)
mode("standby", 45)

-- the human talks, with no word that opens a mode: the prompt being said stops, nothing opens, and a start word in the same speech or later still works
local steps, step = {}, hf.step
hf.step = function(tag, ...) steps[#steps + 1] = tag return step(tag, ...) end
local stops = 0
local stop_sound = hf.act.stop_sound
hf.act.stop_sound = function(...) stops = stops + 1 return stop_sound(...) end
local say = voice.say
voice.say = function() end   -- a prompt that goes on
hf.step(22, "bridge")   -- "bridge" is said
wait(100)
err("\nspeech: start 46.000\n")
ck("speech stops the prompt", wait(1000, function() return stops > 0 end), steps)
err("\nspeech: end 47.000\n") wait(300)
ck("it opens nothing, and it is over", not open() and steps[#steps] == 8, steps)
voice.say = say
err("\nspeech: start 47.500\n") wait(200)
err("\nkws: ATTENTION t=48.000\n") mode("live", 47)
ck("the start word in that speech opens a reply", wait(1000, open), steps)
err("\nspeech: end 49.000\n") wait(200)
partial("Attention. Third one.") wait(400) err("\nkws: TOMATO t=49.500\n") partial("Tomato.")
ck("which goes whole", wait(8000, function() return #sent > 2 end) and sent[3] == "Third one.", sent)
ck("and wstt sleeps", wait(6000, function() return last() == "standby 49.500" end), told)
mode("standby", 50)
hf.step = step

-- speech the model failed on
err("\nlost: 50.000 53.200\n")
ck("lost speech is said", wait(1000, function() return (said[#said] or ""):find("3 s of what you said", 1, true) ~= nil end), said)

-- a hit in silence: no text ever comes, and the reply closes as an empty one does, not after the 30 s that speech without a transcript may take
err("\nkws: ATTENTION t=60.000\n") mode("live", 58)
ck("a hit with no words opens", wait(1000, open), nil)
done(61)
-- a wstt that sleeps while a reply is open (started again in the middle of it) is told to wake
mode("standby", 61)
ck("a sleeping wstt is told to wake while a reply is open", wait(1000, function() return last() == "live" end), told)
mode("live", 60)
ck("the empty reply closes", wait(15000, function() return not open() end), nil)
ck("speech soon after may still be the reply: wstt is not told to sleep for 3 s", not wait(2700, function() return last() == "standby 60.000" end), told)
ck("then it is", wait(4000, function() return last() == "standby 60.000" end), told)
mode("standby", 75)

-- the human puts on a headset in the middle of a reply: the take goes on, the reply goes whole, and wstt sleeps after it
err("\nkws: ATTENTION t=80.000\n") mode("live", 78)
ck("a reply opens", wait(1000, open), told)
local n_sent = #sent
partial("Attention. Before the change") wait(300)
err("\nmic-wait: 81.250\nmic-wait: 83.250\n")
err("\nmic: USB Microphone 7 83.500\n") wait(300)
partial("and after it.") wait(400) err("\nkws: TOMATO t=88.000\n") partial("Tomato.")
ck("a reply said across a change of microphone goes whole", wait(8000, function() return #sent > n_sent end) and sent[#sent] == "Before the change and after it.", sent)
ck("and wstt is told to sleep", wait(6000, function() return last() == "standby 88.000" end), told)
mode("standby", 90)
local _, n_told = table.concat(voice.log_lines(), "\n"):gsub("no sound from the microphone", "")
ck("the log tells once that the microphone gave no sound", n_told == 1, n_told)
ck("the log names the microphone", table.concat(voice.log_lines(), "\n"):find("microphone USB Microphone 7 from 83.50 s", 1, true), nil)

-- wstt that never follows is told again, slowly
hf.toggle(conv.ctxs[A.key]) wait(300)
voice.STANDBY_AGAIN_MS = 600
hf.toggle(conv.ctxs[A.key]) wait(3000, function() return hf.on end)
take = "" err("recording; press Control-C to finish\n") mode("live", 0)
wait(4000)
ck("a wstt that stays live is told again", #told >= 2 and #told <= 5, told)
hf.toggle(conv.ctxs[A.key]) wait(300)
-- a microphone chosen by name; an index says nothing to wstt; v0.12.16 knows no --device, and its `speech:` lines may be the prompt itself
for chosen, given in pairs({ ["MacBook Pro Microphone"] = "MacBook Pro Microphone", ["2"] = "default", auto = "default" }) do
    v.device = chosen
    hf.toggle(conv.ctxs[A.key]) wait(3000, function() return hf.on end)
    ck("device " .. chosen, vim.tbl_contains(asked, "--device") and asked[vim.fn.index(asked, "--device") + 2] == given, asked)
    hf.toggle(conv.ctxs[A.key]) wait(300)
end
v16 = true
hf.toggle(conv.ctxs[A.key]) wait(3000, function() return hf.on end)
err("recording; press Control-C to finish\n") mode("standby", 0)
local speech, n_speech = hf.speech, 0
hf.speech = function(...) n_speech = n_speech + 1 return speech(...) end
err("\nspeech: start 1.000\n") wait(300)
ck("v0.12.16: no --device, and its speech lines are not used", not vim.tbl_contains(asked, "--device") and vim.tbl_contains(asked, "--standby") and n_speech == 0, { asked, n_speech })
hf.speech = speech
hf.toggle(conv.ctxs[A.key]) wait(300)
-- an older wstt, and words of one's own
old = true
hf.toggle(conv.ctxs[A.key]) wait(3000, function() return hf.on end)
ck("an older wstt is started as before", not vim.tbl_contains(asked, "--standby"), asked)
err("recording; press Control-C to finish\n") wait(2600)
ck("and told nothing", #told == 0, told)
v.start_word = "computer"
ck("a start word the spotter does not know: no standby", hf.standby_words() == nil, hf.standby_words())
v.start_word, v.kws = "attention", false
ck("the spotter off: no standby", hf.standby_words() == nil, hf.standby_words())
v.kws, v.standby = true, false
ck("turned off: no standby", hf.standby_words() == nil, hf.standby_words())
life:stop()
hf.shutdown()
if fails > 0 then print("FAILED " .. fails) os.exit(1) end
print("standby ok")
os.exit(0)

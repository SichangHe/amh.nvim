--- Hands-free voice control, Neovim shell. Every decision (modes, replies, commands, what is sent, which sound comes when) is made by the voice core
--- (`zulip-voice/core/src/voice.rs` in github.com/SichangHe/agent_manager, see its DESIGN.md), the same code the web app runs as WASM.
--- This file turns what happens (keywords, transcripts, timers, reading progress, thread changes) into core events and carries out the actions that come back:
--- the compose buffer, the speaker, `player`, `conversation`. It decides nothing about voice control.
local core = require("zulip.core")
local ffi = require("ffi")
local config = require("zulip.config")
local player = require("zulip.player")
local voice = require("zulip.voice")
local M = {
    --- Whether the listener is on.
    on = false,
    --- The open reply (`{ ctx, buf, base, from_win, had_compose }`) while the core has a session open, else `nil`.
    reply = nil,
    --- The conversation of the buffer that switched it on: `{ compose = fn() -> buf, step = fn(unit, delta) }`.
    ctx = nil,
}

local lib, h
local TAG = { config = 0, topics = 1, voice_on = 2, dictating = 3, keyword = 4, onset = 5, partial = 6, final = 7, failed = 8, chunk_started = 9, chunk_ended = 10, message = 11, thread = 12, log_done = 19, cue = 20, announce = 22, loading = 27, conn = 28, queue_end = 29, announce_ready = 36, tap = 13, timer = 14, sound_done = 15, urgent = 16, segment = 17, threads = 18, deleted = 26, here = 30, transcribed = 35 }
local KW = { ATTENTION = 0, POTATO = 1, TORNADO = 2, TOMATO = 3 }
local STATE = { session = 1, command = 2, suspended = 4, choice = 8, held = 16, sound = 32 }
local EARCON = { ready = "ready", command = "command", done = "done", cancel = "cancel", empty = "empty", tick = "tick", pulse_input = "pulseInput", pulse_command = "pulseCommand", error = "error", nothing = "nothing",
    updated = "updated", interrupted = "interrupted", disconnected = "disconnected", limited = "limited", notice = "notice", reload = "reload", ["end"] = "end" }
local timers, rows_by_name = {}, {}
local rows_seen = {}   -- every thread shown or listed, by name: a late reply may be for one that has left the list
local session_run   -- the reading loaded at a session's start
local moved_past_end = false   -- the last spoken move left nothing to read
local after_session   -- the core's answer, at a session's start, to what follows it (`decide_after_session`)
local seen_utt, dictating, last_key, was_playing, had_content, was_run = 0, false, nil, false, false, nil
local poll

local function state() return lib and lib.vs_state(h) or 0 end

--- The wording of a core prompt (the web app's English; spoken or shown).
local function words(p)
    local k, a = p.key, p.args
    local readable = function(n) return (n:gsub("[_>]", " ")) end
    if k == "no_conn" then return "No connection. I can't hear that command. Say cancel, stop, or switch to."
    elseif k == "did_you_mean" then return ("Did you mean %s?"):format(readable(a[1]))
    elseif k == "try_help" then return "Say help for commands."
    elseif k == "help" then return a[1]
    elseif k == "not_command" then return "Not a command. Kept in your reply."
    elseif k == "which" then return "Which agent?"
    elseif k == "switch_to" then return ("Switch to %s?"):format(readable(a[1]))
    elseif k == "choices" then
        return table.concat(vim.tbl_map(function(i) return ("%d, %s."):format(i, readable(a[i])) end, vim.fn.range(1, #a)), " ")
    elseif k == "no_agent" then return "No agent called " .. a[1]
    elseif k == "paused" then return "paused"
    elseif k == "playing" then return "playing"
    elseif k == "sending_log" then return "sending the log"
    elseif k == "log_failed" then return "the log was not sent"
    elseif k == "mic_lost" then return "microphone lost, trying again"
    elseif k == "nav" then
        local dir, count, whole, unread, restart, end_ = tonumber(a[1]), tonumber(a[2]), a[3] == "1", a[4] == "1", a[5] == "1", a[6] == "1"
        local w = unread and "first unread" or end_ and "latest message" or restart and "from the start" or dir == 0 and "again" or (dir > 0 and "next" or "back") .. (whole and " message" or "")
        return w .. (count > 1 and (" " .. count) or "")
    elseif k == "many" then return table.concat(vim.tbl_map(words, a), ", ")
    end
    return ""
end

local function prompt(field)
    local parts = vim.split(field, "\29", { plain = true })
    local key = table.remove(parts, 1)
    if key == "many" then
        return { key = key, args = vim.tbl_map(prompt, vim.split(table.concat(parts, "\29"), "\28", { plain = true })) }
    end
    return { key = key, args = parts }
end

--- Sends the thread list: with a core that has `vs_threads` the core orders it (unread urgent, unread, priority, newest: `rank_threads`); an older core takes it as ordered here (`sidebar.precedes`).
local function push_threads()
    rows_by_name = {}
    local out = {}
    local rows = require("zulip.sidebar").rows or {}
    local ranks = pcall(function() return lib.vs_threads end)
    local prio, closed, urgent = voice.priorities, voice.closed, require("zulip.config").notify.channels
    for i, r in ipairs(rows) do
        local name = (r.name or ""):gsub("^urgent > ", "urgent · ")   -- the core treats urgent-channel threads specially
        rows_by_name[name] = r
        rows_seen[name] = r
        out[#out + 1] = ranks and ("%s\t%d\t%d\t%s\t%d\t%d"):format(name, #rows - i, r.n_unread or 0, r.topic and prio[r.topic] or "", r.topic and closed[r.topic] and 1 or 0, vim.tbl_contains(urgent, r.channel) and 1 or 0)
            or ("%s\t%d"):format(name, #rows - i)
    end
    M.step(ranks and TAG.threads or TAG.topics, table.concat(out, "\n"))
end

local function close_box(reply)
    if not reply.buf then return end   -- a command session has no compose box
    local now, here = vim.api.nvim_get_current_win(), require("zulip.conversation").current
    -- the human opened another thread meanwhile, or works in a window of their own: they stay there (else the old thread comes back, and every later reply goes to it)
    local back = reply.from_win
    if vim.api.nvim_win_get_buf(now) ~= reply.buf then back = now
    elseif here and reply.thread and here.name ~= reply.thread then
        back = vim.fn.win_findbuf(require("zulip.conversation").bufs[here.key] or -1)[1]
    end
    if not reply.had_compose and vim.api.nvim_buf_is_valid(reply.buf) then
        for _, w in ipairs(vim.fn.win_findbuf(reply.buf)) do
            if #vim.api.nvim_list_wins() > 1 then pcall(vim.api.nvim_win_close, w, false) end
        end
    end
    if back and vim.api.nvim_win_is_valid(back) then
        pcall(vim.api.nvim_set_current_win, back)
    end
end

local function show(reply, text)
    if reply.buf and vim.api.nvim_buf_is_valid(reply.buf) then
        vim.api.nvim_buf_set_lines(reply.buf, 0, -1, false, vim.split(vim.trim(reply.base .. " " .. text), "\n"))
    end
end

--- The hands-free context of the conversation that is current at this moment: replies and navigation always go there, never to a context remembered from an earlier one.
-- A voice reply could go to the conversation left before: `M.ctx` (set when voice control was switched on) went stale after a switch to a conversation opened for the first time.
function M.context_now()
    return require("zulip.conversation").context() or M.ctx
end

local function open_reply(command)
    if command then   -- command mode: reading pauses, but there is no compose box
        M.reply = { command = true }
        return
    end
    local from_win, had_compose = vim.api.nvim_get_current_win(), false
    for _, w in ipairs(vim.api.nvim_list_wins()) do
        if vim.tbl_contains(vim.tbl_values(require("zulip.conversation").composes), vim.api.nvim_win_get_buf(w)) then had_compose = true end
    end
    local ctx = M.context_now()
    local cur = require("zulip.conversation").current
    local reply = { ctx = ctx, buf = ctx.compose(), base = "", from_win = from_win, had_compose = had_compose, thread = cur and cur.name or nil }
    if vim.api.nvim_buf_is_valid(reply.buf) then
        reply.base = vim.trim(table.concat(vim.api.nvim_buf_get_lines(reply.buf, 0, -1, false), "\n"))
    end
    M.reply = reply
end

-- A switch says the agent's name and nothing else: every word more delays the reading.
--- What is said at a switch: the topic without its channel.
local function spoken_name(name) return ((name:match("([^>]*)$") or name):gsub("^%s+", ""):gsub("[_>]", " ")) end
--- A switch by voice. The name is asked for first: it covers the time the thread and its speech take, and would else wait behind that speech.
local function switch_row(row)
    if row and M.on then voice.prepare_say(spoken_name(row.name)) end
    if row then return require("zulip.conversation").open(row) end
end

local act = {}
M.act = act   -- for the tests
local AUTOPLAY = 2   -- `dict_send_now`: 1 resume reading, 2 autoplay
--- At a session's start: what the core says follows it, from whether a reading plays now (read by the next `act.play`; any other reading act drops it).
local function decide_after_session()
    local run = player.run
    session_run = run
    -- a hold (command mode, a switch) is not the human's stop: such a reading counts as playing and comes back (else it seems to pause at random)
    local playing = run ~= nil and not player.paused() and (player.held() or run.state == "playing" or run.state == "loading")
    local ok, f = pcall(function() return lib.dict_send_now end)
    after_session = ok and f(1, playing and 1 or 0) or nil
end
-- every ask for a reading (play, read from, navigate) is answered at the next poll, also when the player already plays: the core waits for that start
-- (else its wait ran out while the reading went on, and the reading played on unknown to it: voice core sim `fuzz_polling_shell`)
function act.play()
    was_playing = false
    if moved_past_end and not player.run then   -- the core's Play after a move that ended the reading: the rest of the message skipped is not read
        moved_past_end = false
        return M.step(TAG.chunk_ended, "", 0)
    end
    moved_past_end = false
    local after = after_session
    after_session = nil
    -- what follows a reply or command session is the core's (`app.rs` `after_dictation`, as the web's `dict_send_now`/`dict_finish`): the reading comes back only when
    -- it was playing as the session opened, else autoplay. The last reply must not be read again after each reply: the core's Play after a session
    -- (asked because a run was loaded) continued a run the human had paused, or one held in a message already read, and the agent's last reply played again
    -- (a reading that began since is no such run: stopped here, the answer to a command was loaded twice, and the switch waiting for its end was lost)
    if player.run and after == AUTOPLAY and player.run == session_run then player.stop() end
    session_run = nil
    if player.run then
        player.continue()
    else   -- nothing loaded (e.g. after a switch): continue this conversation's reading where it stopped
        local conv = require("zulip.conversation")
        local cur = conv.current
        local buf = cur and conv.bufs[cur.key]
        -- After "resume", what there is to play must play: the autoplay rule (the core's "A", as the web's `navAsk('A')` and an arrival):
        -- a reading cut off in an unread message goes on there, else the unread messages of this thread; never the core's "C", which also resumes a cut in a message already read
        if buf and not conv.read_unread(buf, cur) then
            voice.log("voice core: Play, but nothing to read in %s: the core is told so", cur.key)
            -- The waiting sound must not play with nothing to play (the core believed something was unread, asked every 3 s and played the waiting sound):
            -- the answer "nothing to read" is the end of the reading, with nothing more
            M.step(TAG.chunk_ended, "", 0)
        end
    end
end
function act.read_from(a)
    was_playing, after_session = false, nil
    local conv = require("zulip.conversation")
    if conv.current then conv.read_message_from(conv.current, a.id, a.chunk) end
end
-- the core now believes nothing plays: the next poll that sees the reading play reports it as a start (else a chunk the core paused and played again between
-- two polls looked unchanged, the core's `Play` was never answered and the reading went on unknown to it: voice core sim `fuzz_polling_shell`)
function act.pause() was_playing = false if player.run and not player.paused() then player.toggle_pause() end end
local last_sound, stopped_sound   -- ids: the sound the core asked for last, and the one it stopped last
function act.sound(a)
    last_sound = a.id
    -- A starting sound can go missing: every sound is logged when the core asks for it and when it ends, so a missing one shows
    local what = a.waiting and "waiting" or a.earcon and ("earcon " .. a.earcon) or a.urgent and ("urgent " .. a.urgent.topic) or a.announce and ("announce " .. a.announce) or ("say " .. words(a.say))
    voice.log("sound %d: %s", a.id or 0, what)
    local done = function() voice.log("sound %d ended", a.id or 0); M.step(TAG.sound_done, "", a.id) end
    if a.waiting then return voice.play_loading(done) end   -- ends at the core's `stop_sound`
    if a.earcon then return voice.play_earcon(EARCON[a.earcon] or "tick", done) end
    if a.urgent then   -- an urgent notice, released by the core only in standby while the human is silent: three high beeps, then the topic when voice control is on
        local topic = (a.urgent.topic:gsub("^urgent [>·] ", ""):gsub("[_>]", " "))
        return voice.play_earcon("notice", a.urgent.speak and function() voice.say("Urgent message from " .. topic, done) end or done)
    end
    local text = a.announce and spoken_name(a.announce) or words(a.say)
    if text == "" then return done() end
    -- An indicator sound must not vanish: speech that fails or times out (e.g. "Connection lost." with the voice service unreachable) becomes a tone, never silence
    voice.say(text, function(ok) if ok == false and stopped_sound ~= a.id then voice.log("voice core: %q could not be spoken: a tone instead", text); voice.play_earcon("notice", done) else done() end end, a.announce and function() M.step(TAG.announce_ready, a.announce) end)
end
function act.warm(a) -- the core's `Warm`: the names of the next and previous thread, made ahead
    voice.warm_say(vim.tbl_map(spoken_name, a.names))
    -- and the first chunks of each one's first unread message (from the conversation's cache: no fetch), through local wtts, one at a time behind everything asked for
    local conv, api = require("zulip.conversation"), require("zulip.api")
    for _, name in ipairs(a.names) do
        local row = rows_by_name[name]
        local shown = row and conv.bufs[row.key] and conv.shown[conv.bufs[row.key]]
        local mine = api.account and api.account.user_id
        local message = shown and vim.iter(shown.messages):find(function(m) return shown.unread[m.id] and m.sender_id ~= mine end)
        if message then voice.warm_chunks(message) end
    end
end
function act.stop_sound() stopped_sound = last_sound voice.log("sound stopped by the core"); voice.stop_making(); require("zulip.audio").cancel() end   -- the sound playing ends and reports its `SoundDone`; what waited was dropped by the core
function act.capture_from(a) voice.log("voice core: command capture from %d ms (the stream keeps everything said after the command word)", a.ms) end
--- The reply of the conversation shown now: when the human or a redirect switched agents mid-reply, the old box gets its own text back and a new reply opens in the shown one.
--- A reply is always sent to the agent shown.
local function follow_shown()
    local reply = M.reply
    if not reply or not reply.ctx then return reply end
    local now = M.context_now()
    if now and now ~= reply.ctx then
        show(reply, "")
        open_reply(false)
        local conv = require("zulip.conversation")
        M.reply.from_win = vim.fn.win_findbuf(conv.current and conv.bufs[conv.current.key] or -1)[1] or reply.from_win   -- after the reply: the thread shown, not the one the reply was begun in
        M.reply.had_compose = reply.had_compose
    end
    return M.reply
end
-- The core owns the preview, and each app shows it its own way: what the microphone heard, in the command line, also with no reply open
function act.heard(a)
    M.heard = a.text
    local w = math.max(20, vim.o.columns - 12)
    local t = a.text:gsub("%s+", " ")
    if vim.fn.strdisplaywidth(t) > w then t = "…" .. vim.fn.strcharpart(t, vim.fn.strchars(t) - w + 1) end
    vim.api.nvim_echo({ { "heard: ", "Comment" }, { t, "Comment" } }, false, {})
end
function act.draft(a) local reply = follow_shown(); if reply then show(reply, a.text) end end
-- speech whose transcription failed goes with the reply as audio: the recognizer here is a stream, which has no clips to fail
function act.unheard(a) voice.log("voice core: could not be transcribed: %s", a.text) end
--- Whether `text` is a reply that already went out, heard again though nobody said it again: it is never sent twice, and the human is told.
local function replayed(text)
    if not voice.replayed(text) then return false end
    voice.log("voice control: NOT sent, this reply already went out and was not said again: %q", text)
    vim.notify("zulip voice: not sent a second time: " .. text, vim.log.levels.WARN)
    return true
end
--- Sends `text` to the thread the core names, which is not the one shown.
local function send_to(name, text)
    if replayed(text) then return end
    local listed = name:gsub("^urgent > ", "urgent · ")   -- as `push_threads` names it
    local row = rows_by_name[listed] or rows_seen[name] or rows_seen[listed]
    voice.log("voice control: reply for %s, not the conversation shown: %s: %q", name, row and "sent there" or "NOT sent, it is not in the list", text)
    if row then require("zulip.conversation").send_text(row, text) end
    vim.notify(row and ("zulip voice: reply sent to " .. name .. ": " .. text) or ("zulip voice: not sent, " .. name .. " is not in the list: " .. text), row and vim.log.levels.INFO or vim.log.levels.ERROR)
end
--- Late speech of a reply sent by hand, for the thread that reply went to (audio, `a.utts`, only from shells that record clips: see `act.unheard`).
function act.send_late(a) if a.text ~= "" then send_to(a.thread, a.text) end end
function act.send(a)
    -- So that no reply is misdirected, the core names the thread the end word was heard in; a reply dictated there goes there, not to a thread opened since
    local reply = (M.reply and a.thread and a.thread ~= "" and M.reply.thread == a.thread) and M.reply or nil
    local here = require("zulip.conversation").current
    if not reply and a.thread and a.thread ~= "" and here and here.name ~= a.thread then return send_to(a.thread, a.text) end   -- it ended before its last words were there, and another thread was opened
    reply = reply or follow_shown()
    if not reply or not reply.buf then
        -- one step ended command mode, opened the reply and sent it: it never had a box (a whole reply said in command mode would be lost)
        open_reply(false)
        reply = M.reply
    end
    if replayed(a.text) then return show(reply, "") end
    show(reply, a.text)
    if reply.buf and vim.api.nvim_buf_is_valid(reply.buf) then
        vim.api.nvim_buf_call(reply.buf, function() vim.cmd("silent write") end)
    end
    voice.log("voice control: reply sent: %q", a.text)
    vim.notify("zulip voice: reply sent: " .. a.text)
end
function act.switch(a) switch_row(rows_by_name[a.text]) end
function act.switch_back()
    local previous = require("zulip.conversation").previous
    if previous then switch_row(previous) else voice.earcon("no_previous"); vim.notify("zulip voice: no previous conversation") end
end
function act.switch_next(a)
    local current = require("zulip.conversation").current
    -- A switch goes to the first thread listed, the most urgent one, not to the next one down.
    -- The core says where (the top of the list it was given that is not this thread); a core that names none (older) leaves it to the same rule here.
    -- (before its first thread change the core does not know the current thread: a name that is the current one is no answer)
    local row = a and a.text and a.text ~= "" and rows_by_name[a.text]
    if row and current and row.key == current.key then row = nil end
    row = row or vim.iter(require("zulip.sidebar").rows):find(function(r) return not (current and r.key == current.key) and not require("zulip.sidebar").is_retired(r) end)
    if row then switch_row(row) else voice.earcon("no_other"); vim.notify("zulip voice: no other conversation") end
end
function act.navigate(a)
    was_playing, after_session, moved_past_end = false, nil, false
    local nav, ctx = a.nav, M.context_now()
    if not ctx then return end
    -- where it goes is the core's (`nav.lua`): the shell names the move, never the message
    if nav.end_ then ctx.last_message()
    elseif nav.restart then ctx.restart_message()
    elseif nav.dir == 0 and player.run then
        if player.paused() then player.toggle_pause() end
        player.replay_chunk()
    elseif nav.whole and nav.dir < 0 then ctx.prev_message(nav.count)
    else ctx.step(nav.whole and "message" or "chunk", nav.dir, nav.count) end
    moved_past_end = not player.run
end
--- The core cut the recording at the end word and wants the utterance as a final transcript, to confirm the end.
function act.flush()
    -- So that the start and end sounds do not loop: the stream recorder has no recording to cut; the end word is confirmed by the transcript that holds it
    -- (a partial or final the stream delivers by itself). Delivering the utterance here made a final without "tomato", which the core took for "not confirmed".
    voice.log("voice core: flush (the stream delivers the transcript by itself)")
end
function act.upload_log() voice.send_log() end
function act.autoplay(a) vim.cmd("ZulipAutoplay " .. (a.text == "1" and "on" or "off")) end   -- autoplay is toggled by voice too
function act.notify(a)
    if a.prompt.key == "ignored" then return voice.log("voice control: ignored %q (no start word)", a.prompt.args[1]) end
    if a.prompt.key == "unrecognized" then return vim.notify(("zulip voice: heard %q, not a command. Say help for commands."):format(a.prompt.args[1])) end
    local text = words(a.prompt)
    if text ~= "" then vim.notify("zulip voice: " .. text) end
end
function act.start_timer(a)
    local t = timers[a.timer]
    if t then t:stop() else t = vim.uv.new_timer(); timers[a.timer] = t end
    t:start(a.ms, 0, vim.schedule_wrap(function() M.step(TAG.timer, "", a.timer) end))
end
function act.cancel_timer(a) if timers[a.timer] then timers[a.timer]:stop() end end
function act.log(a) voice.log("voice core: %s", a.text) end

--- One event to the core; carries out the actions it returns and follows the session's open/close.
local step_now
--- So that no sound plays on while idle: an event raised while a step's actions are carried out (the player reports at once, a sound ends at once)
--- waits for the rest of them. Run at once, its `stop_sound` came before the outer step's waiting sound started, and that sound then played on, stopped by nothing.
local stepping, raised = 0, {}
function M.step(tag, text, a, b, c, d)
    if not lib then return end
    if stepping > 0 then raised[#raised + 1] = { tag, text, a, b, c, d }; return end
    stepping = stepping + 1
    local ok, err = pcall(step_now, tag, text, a, b, c, d)
    stepping = stepping - 1
    if not ok then raised = {}; error(err, 0) end
    while stepping == 0 and #raised > 0 do local r = table.remove(raised, 1); M.step(r[1], r[2], r[3], r[4], r[5], r[6]) end
end
--- The core hears of a thread opened by hand a moment later, when its reading may play already: its "pause" (the old thread's reading) and "play" would then cut the first words and say
--- them twice. With no sound asked before the play, that reading just goes on; `watch` tells the core that it plays.
local function keep_new_reading(recs)
    local conv, run = require("zulip.conversation"), player.run
    if not run or player.paused() or player.held() or not conv.current or run.buf ~= conv.bufs[conv.current.key] then return recs end
    local rest, play = {}, false
    for _, rec in ipairs(recs) do
        local kind = rec:match("^[^\31]*")
        if kind == "sound" and not play then return recs end
        if kind == "play" then play = true elseif kind ~= "pause" then rest[#rest + 1] = rec end
    end
    if not play then return recs end
    was_playing = false
    return rest
end

function step_now(tag, text, a, b, c, d)
    text = text or ""
    local before = state()
    local n = lib.vs_step(h, tag, text, #text, a or 0, b or 0, c or 0, d or 0, core.now())
    local out = n > 0 and ffi.string(lib.vs_out(), n) or ""
    local after = state()
    local open, was_open = bit.band(after, STATE.session) ~= 0, bit.band(before, STATE.session) ~= 0
    local command = bit.band(after, STATE.command) ~= 0
    if open and not was_open then decide_after_session() open_reply(command)
    -- one step can end a command session and open a reply (a sentence said in command mode, the command "restore"): without its box the reply was sent nowhere
    elseif open and not command and M.reply and M.reply.command then open_reply(false) end
    local recs = n > 0 and vim.split(out, "\30", { plain = true }) or {}
    if tag == TAG.thread then recs = keep_new_reading(recs) end
    for _, rec in ipairs(recs) do
        local f = vim.split(rec, "\31", { plain = true })
        local kind = f[1]
        local a_ = { id = tonumber(f[2]), text = f[2], ms = tonumber(f[2]) }
        if kind == "sound" then a_ = { id = tonumber(f[2]), earcon = f[3] == "earcon" and f[4] or nil, say = f[3] == "say" and prompt(f[4]) or nil, announce = f[3] == "announce" and f[4] or nil, urgent = f[3] == "urgent" and { topic = f[4], speak = f[5] == "1" } or nil, waiting = f[3] == "waiting" or nil }
        elseif kind == "navigate" then a_ = { nav = { dir = tonumber(f[2]), count = tonumber(f[3]), whole = f[4] == "1", unread = f[5] == "1", restart = f[6] == "1", end_ = f[7] == "1" } }
        elseif kind == "send" then a_ = { text = f[2], thread = f[3] }
        elseif kind == "send_late" then a_ = { thread = f[2], text = f[3] or "" }
        elseif kind == "notify" then a_ = { prompt = prompt(f[2]) }
        elseif kind == "warm" then a_ = { names = { unpack(f, 2) } }
        elseif kind == "read_from" then a_ = { id = tonumber(f[2]), chunk = tonumber(f[3]) }
        elseif kind == "start_timer" then a_ = { timer = tonumber(f[2]), ms = tonumber(f[3]) }
        elseif kind == "cancel_timer" then a_ = { timer = tonumber(f[2]) }
        end
        if act[kind] then act[kind](a_)
        else
            voice.log("voice core: unknown action %q", kind)
            M.unknown = (M.unknown or 0) + 1
            if M.strict or vim.env.ZULIP_STRICT_ACTIONS == "1" then error(("voice core: unknown action %q"):format(kind), 0) end
        end
    end
    if M.reply and (not open or (open and command and not M.reply.command)) then   -- the reply ended, also when a command session opened in the same step
        local reply = M.reply
        M.reply = open and { command = true } or nil
        close_box(reply)   -- reading resumes by the core's Play (its one rule: after a session, reading that was playing or held comes back)
    end
    require("zulip.player").paint()
end

--- Reading and thread changes, as the core's events (polled: `player` and `conversation` have no hooks for them).
local function sync_dictating()
    local now_dictating = voice.session ~= nil
    if now_dictating ~= dictating then dictating = now_dictating; M.step(TAG.dictating, "", dictating and 1 or 0) end
end

--- The human paused (`on`) or resumed the reading by hand: the core is told, so that it starts nothing over the pause. It took the pause for a chunk that ended and answered
--- Play, which undid it within 0.1 s.
function M.human_pause(on)
    if M.on and lib then M.step(TAG.tap, "", on and 2 or 3) end
end
--- One chunk of the reading ended and the next one started (inside one audio file the player plays them back to back): the core may put a sound between them.
function M.boundary()
    if not (M.on and was_playing) then return end
    M.step(TAG.chunk_ended, "", 1)
    M.step(TAG.chunk_started)
end

--- Tells the core the thread now shown, once per change (polled by `watch`, and first thing before a sound that belongs to the new thread).
local function sync_thread()
    local cur = require("zulip.conversation").current
    if cur and cur.key ~= last_key then
        if cur.name then rows_seen[cur.name] = cur end
        -- the list's count: the one kept in `cur` is from when the thread was first opened (else "switch back" to a thread cut off while it was read reads nothing)
        local row = vim.iter(require("zulip.sidebar").rows or {}):find(function(r) return r.key == cur.key end) or cur
        if last_key then push_threads(); M.step(TAG.thread, cur.name or "", (row.n_unread or 0) > 0 and 1 or 0)
        else M.step(TAG.here, cur.name or "") end   -- the thread shown at start: a reply's end word binds the reply to it (core `Act::Send`)
        last_key = cur.key
    end
end

local function watch()
    sync_dictating()
    local run = player.run
    local playing = run ~= nil and not player.held() and not player.paused() and (run.state == "playing" or run.state == "loading")
    local content = run ~= nil
    -- a new reading that replaced the one playing between two polls (a switch back resumes the thread's reading at once) is a new start: the core took the switch
    -- as the end of the old one, and a reading it does not know of plays on over its prompts and through "pause" (command_flow: "nothing is read while paused")
    -- what the core is told now is what it knows after this poll, unless its answer pauses the reading (`act.pause` makes it unknown again)
    local was, had = was_playing, had_content
    was_playing, had_content = playing, content
    if playing and was and run ~= was_run then M.step(TAG.chunk_ended, "", 1) was = false end
    was_run = run
    if playing and not was then M.step(TAG.chunk_started) elseif (not playing and was) or (not playing and content ~= had) then M.step(TAG.chunk_ended, "", content and 1 or 0) end   -- also when reading appears or goes while nothing plays (held): the core resumes it after a session
    if run and player.held() then   -- switching agents must not leave the reading paused: the core releases a hold whose reason is gone for 2 s
        player.watch_holds(require("zulip.audio").current() ~= nil or M.sound_busy(), voice.session ~= nil or M.reply ~= nil)
    end
    sync_thread()
end

--- The command and the cancel word in use. The two are swapped since the spotter misses "potato" 4 times in 10, "tornado" 1 in 8. One word cannot be both
--- (a setup that names only one of them, from before the swap): the defaults then, as in the web app.
function M.control_words()
    local v = config.voice
    local command, cancel = (v.command_word or "tornado"):lower(), (v.cancel_word or "potato"):lower()
    if command == cancel then return "tornado", "potato" end
    return command, cancel
end
function M.push_config()
    local v = config.voice
    local command, cancel = M.control_words()
    local lines = { "start=" .. (v.start_word or "attention"):lower(), "command=" .. command, "end=" .. (v.end_word or "tomato"):lower(),
        "cancel=" .. cancel, "autoplay=" .. (v.autoplay and 1 or 0), "long_silence_ms=" .. math.floor((v.long_silence_s or 20) * 1000) }   -- after a switch with autoplay on, the core decides, not the shell (whose autoplay was skipped while the command session's reply was still open)
    M.step(TAG.config, table.concat(lines, "\n"))
end

--- The first utterance id a new stream may use: past every id the core has seen, so a restarted `wstt record` (ids from 1 again) is never taken for old speech.
M.turn = 0   -- how often voice control was turned on: utterance numbers start again each time
function M.next_utt() return seen_utt + 1 end

--- What the listener calls with the words said since the last quiet (`quiet`: the speech stopped).
function M.on_text(text, id, quiet)
    if not M.on or text == "" or not id then return end
    sync_dictating()
    if dictating then return end
    if id > seen_utt then seen_utt = id; M.step(TAG.onset, "", id) end
    push_threads()
    M.step(quiet and TAG.final or TAG.partial, text, id, 1000, 0, 0)
end

--- The sidebar row that opening `conversation` really opens: an urgent-channel thread opens the agents' thread of its topic (the core's `redirect_of`, DESIGN step 5); nil: itself.
function M.redirect(conversation)
    if not (conversation.channel and vim.tbl_contains(config.notify.channels, conversation.channel) and conversation.topic) then return nil end
    if not lib then lib = core.lib(); h = lib.vs_new(); M.push_config() end
    push_threads()
    local name = "urgent · " .. conversation.topic
    local n = lib.vs_redirect(h, name, #name)
    return n > 0 and rows_by_name[ffi.string(lib.vs_out(), n)] or nil
end

--- An urgent message arrived in `topic`: the core releases its sound only in standby while the human is neither speaking nor dictating (it runs, quietly, even with voice control off).
function M.urgent(topic)
    if not lib then lib = core.lib(); h = lib.vs_new(); M.push_config() end
    if not poll then poll = vim.uv.new_timer(); poll:start(250, 250, vim.schedule_wrap(watch)) end
    M.step(TAG.urgent, topic)
end

--- Every sound is the core's and shells only play them: a sound the plugin wants (`cue`: a tone by name, `announce`: the agent's name,
--- a problem by name, said as a sentence by the core) is an event of the core, which queues it behind what plays, pauses the reading around it, drops it while the human is in a session
--- and cuts it for speech or a control word. They return false when the core library is older than that (`vs_owns_sounds`): the caller then plays at once, as before.
local function owns(symbol)
    if not lib then
        local ok, l = pcall(core.lib)
        if not ok or not pcall(function() return l[symbol] end) or l[symbol]() ~= 1 then return false end
        lib = l; h = lib.vs_new(); M.push_config()
    elseif not pcall(function() return lib[symbol] end) then return false end
    if not poll then poll = vim.uv.new_timer(); poll:start(250, 250, vim.schedule_wrap(watch)) end
    return true
end
local function owns_sounds() return owns("vs_owns_sounds") end
--- So that a reading does not just cut off mid-message: the shell stopped the speech of message `id` (sent by `sender`) at chunk `idx` because it was deleted;
--- the core decides whether to wait for a replacement, and answers `read_from` or `play`. False when the core library is older (the reading just stays stopped).
function M.deleted(id, sender, idx) if not owns("vs_replaces") then return false end was_playing = false M.step(TAG.deleted, "", id, sender, idx) return true end
--- A message arrived in the conversation shown (`here`); the core knows by its ids whether it replaces a deleted one.
--- `own`: the human wrote it: the core counts it as nothing to read (2 in `a`; a core from before this ignores it, which is as good). So the last reply is not read again after each one.
function M.arrived(id, sender, here, own) if not owns("vs_replaces") then return false end M.step(TAG.message, "", here and (own and 2 or 1) or 0, id, sender) return true end
function M.cue(kind) if not owns_sounds() then return false end M.step(TAG.cue, kind) return true end
-- The thread change goes first: told after the announce (by the next `watch` poll), it interrupted every sound and dropped the announce (e2e urgent_thread_opens_the_agent_thread)
function M.announce(name) if not owns_sounds() then return false end sync_thread() M.step(TAG.announce, name) return true end
--- Facts the core turns into sounds (ABI 3, DESIGN.md "Redesign: one owner per state"): the shell reports, the core decides what is heard.
--- `loading(on)`: the reading's audio is loading or retrying; the core plays its waiting sound after 150 ms (its timer 8), never offline, in a session or while dictating.
--- The waiting sound plays whenever something loads: in voice control also while a thread never shown before is fetched (`what` = "history"; the reading's audio else).
local loads, loading_told = {}, false
function M.loading(on, what)
    loads[what or "audio"] = on or nil
    on = next(loads) ~= nil
    if on ~= loading_told and owns_sounds() then loading_told = on M.step(TAG.loading, "", on and 1 or 0) end
end
--- `conn(state)`: the connection to Zulip, 0 live, 1 retrying, 2 offline; the core says "Connection lost." once, then silence, and "Reconnected.".
function M.conn(s) if owns_sounds() then M.step(TAG.conn, "", s) end end
--- The reading ran out by itself (not a stop, pause or switch): the core plays its end tone.
function M.queue_end() if owns_sounds() then M.step(TAG.queue_end) end end

--- The words that wake the recognizer from standby (`voice.standby`), for `wstt record --standby`; nil when it must always run: turned off, a core that cannot tell when words are
--- needed, or a start or command word the spotter does not know (only its transcript would ever show that word).
function M.standby_words() return config.voice.standby ~= false and M.spotted_words() or nil end
--- The start and command word when the on-device spotter knows both and the core tells when it wants words, else nil.
function M.spotted_words()
    local v = config.voice
    if v.kws == false then return nil end
    local ok, l = pcall(core.lib)
    if not ok or not pcall(function() return l.vs_wants_text end) or not pcall(function() return l.vs_transcribed end) then return nil end
    local start, command = (v.start_word or "attention"):upper(), (M.control_words()):upper()
    if not (KW[start] and KW[command]) then return nil end
    return start .. "," .. command
end

--- Whether words are needed now (the core's `wants_text`); while they are not, the keyword spotter alone may listen.
function M.wants_text() return M.on == true and lib ~= nil and lib.vs_wants_text(h, core.now()) == 1 end

local talking, over   -- the utterance the core was told of by the speech detector alone, while it goes on and when it ended without a word that opens a mode
--- The human started (`on`) or stopped talking while the recognizer sleeps; `utt`: the id a text of it would have. No text comes unless a keyword wakes the recognizer (`M.kws`).
function M.speech(on, utt)
    if on then
        if not M.on or voice.session or M.wants_text() then return end
        push_threads()
        seen_utt, talking, over = math.max(seen_utt, utt), utt, nil
        M.step(TAG.onset, "", utt)
    elseif talking then
        local id = talking
        talking = nil
        if M.on and not M.wants_text() then over = id M.step(TAG.failed, "", id) end   -- in a mode its text is still to come
    end
end

--- An on-device keyword; `seconds` is the audio clock of the word (`kws: WORD t=SECONDS`).
--- `utt`: the recognizer slept, so no text told of the speech that holds the word: the utterance its text will have, which the core hears of first (it binds the word to it, and undoes
--- a false hit by its transcript). Returns whether the core was told of `utt`.
function M.kws(word, _, seconds, utt)
    if not M.on or voice.session then return end
    local heard = utt ~= nil and (utt > seen_utt or utt == talking or utt == over) and not M.wants_text()
    if heard and utt ~= talking then
        push_threads()
        seen_utt, over = utt, nil
        M.step(TAG.onset, "", utt)
    end
    voice.log("voice control: on-device keyword %s", word)
    M.step(TAG.keyword, "", KW[word] or 3, (seconds or 0) * 1000)
    return heard
end

--- Everything said before `seconds` of the audio clock is transcribed, and its words were reported before this.
function M.transcribed(seconds) if M.on then M.step(TAG.transcribed, "", seconds * 1000) end end
--- Whether the core library knows that event (and `caught_up` of its utterance tracker).
function M.tells_progress() return pcall(function() return core.lib().vs_transcribed end) end

--- No words came for utterance `id`, which a keyword opened: its transcript is empty (the core waited for it as speech going on, up to 30 s).
function M.no_words(id) if M.on then M.step(TAG.final, "", id, 0, 0, 0) end end

--- Speech of utterance `id` began, or it cannot be transcribed (`remote_stt.lua`).
function M.onset(id)
    if not M.on or voice.session then return end
    push_threads()
    seen_utt = math.max(seen_utt, id)
    M.step(TAG.onset, "", id)
end
function M.failed(id) if M.on then M.step(TAG.failed, "", id) end end

--- wstt ended a clip (a committed segment): the speech of utterance `id` is over, its transcript is still to come, and it must not hold reading meanwhile (core `ClipEnd`, tag 23).
function M.clip_end(id)
    if not M.on or not id or id > seen_utt or id <= 0 then return end
    M.step(23, "", id)
end

--- A committed segment of the take began at `seconds` of the audio clock (`seg: INDEX START TEXT`): the core cuts the reply at the spotter's end word by time.
function M.segment(text, seconds)
    if not M.on then return end
    M.step(TAG.segment, text, (seconds or 0) * 1000)
end

--- Parts of the take heard again as one recording (`join:` of wstt): the core finds `old` in the reply and puts `new` there if it says the same (tag 32; an older core ignores it).
function M.joined(old, new)
    if not M.on or old == "" or new == "" then return end
    M.step(32, old .. "\31" .. new)
end

--- The recognizer worded utterance `id` differently after it ended (it said `old`): the core puts the new wording into the reply still open (tag 33; only a core that knows it reports such a change).
function M.revised(id, old, text)
    if not M.on or voice.session then return end
    M.step(33, old .. "\31" .. text, id)
end

--- Whether command mode is open now (`player` holds reading that starts meanwhile).
--- Whether a sound of the core's is playing or queued.
function M.sound_busy() return lib ~= nil and bit.band(state(), STATE.sound) ~= 0 end

function M.in_command() return lib ~= nil and bit.band(state(), STATE.command) ~= 0 end

function M.switch_back() act.switch_back() end
function M.next_unread() act.switch_next() end

--- Short state for the status line, or `nil` when off.
function M.label()
    if not M.on then return nil end
    local s = state()
    if bit.band(s, STATE.suspended) ~= 0 then return "voice control: PAUSED (say " .. config.voice.command_word .. " resume)" end
    if bit.band(s, STATE.command) ~= 0 then return "voice control: COMMAND mode" end
    if bit.band(s, STATE.session) ~= 0 then return "voice control: INPUT mode" end
    return "voice control: standby (say " .. config.voice.start_word .. " or " .. config.voice.command_word .. ")"
end

--- Where to cut the listener's speech (the piece-based listener only): short in standby, long inside a reply.
voice.pace = function()
    if M.reply then
        return 900, math.max(4, math.min(config.voice.max_piece_s, 5 * (voice.stt_ms or 2000) / 1000))
    end
    return 450, 4
end

local function stop_timers()
    for _, t in pairs(timers) do t:stop() end
    if poll then poll:stop(); poll:close(); poll = nil end
end

--- A recorder that ended by itself: voice control stays on (only the human's command or `M.shutdown` turns it off); the core says why once (`MicLost`, tag 24), `voice.listen_stream` starts it again.
voice.on_listener_stop = function(reason)
    if not (M.on and reason) then return end
    voice.log("voice control: microphone lost, voice control stays on: %s", reason)
    vim.notify("zulip voice: microphone lost (" .. reason .. "); trying again (see :ZulipVoiceLog)", vim.log.levels.WARN)
    if owns_sounds() then M.step(24, reason:sub(1, 120)) end   -- the core says it (ABI 3 has `MicLost`); no generic error tone
    player.paint()
end

--- The recorder hears again.
voice.on_mic_back = function()
    if not M.on then return end
    voice.log("voice control: microphone back")
    if owns_sounds() then M.step(25, "") end
    player.paint()
end

--- Stop the timers and mark voice control off without saving (a reload; `voice.shutdown` stops the listener); `M.toggle` starts it again.
function M.shutdown()
    stop_timers()
    M.loading(false, "history")
    if lib then M.step(TAG.voice_on, "", 0) end
    M.reply, M.on = nil, false
end

--- `voice.remote` changed: the microphone is opened again the other way, voice control stays on.
function M.relisten()
    if not M.on then return end
    voice.unlisten()
    local tries = 0
    local function again()
        tries = tries + 1
        if voice.listener and tries < 100 then return vim.defer_fn(again, 100) end
        if M.on then voice.listen(M.on_text, function(err) if err then vim.notify("zulip voice: " .. err, vim.log.levels.ERROR) end end, M.kws) end
    end
    again()
end

--- Turn the listener on or off; `ctx.compose()` returns the compose buffer of the conversation.
function M.toggle(ctx)
    if M.on then
        voice.log("voice control off")
        require("zulip.state").save(false)
        M.shutdown()
        voice.unlisten()
        player.paint()
        return vim.notify("zulip voice: voice control off")
    end
    M.ctx = ctx
    if not lib then lib = core.lib(); h = lib.vs_new() end
    voice.listen(M.on_text, function(err)
        if err then
            return vim.notify("zulip voice: " .. err, vim.log.levels.ERROR)
        end
        M.on, M.turn = true, M.turn + 1
        seen_utt, dictating, talking, over = 0, false, nil, nil
        M.push_config()
        M.step(TAG.voice_on, "", 1)
        poll = vim.uv.new_timer()
        poll:start(250, 250, vim.schedule_wrap(watch))
        require("zulip.state").save(true)
        voice.log("voice control on, start word %q, end word %q", config.voice.start_word, config.voice.end_word)
        voice.earcon("ready")
        require("zulip.conversation").voice_came_on()
        player.paint()
        vim.notify(("zulip voice: voice control on; say \"%s\", finish a reply with \"%s\""):format(config.voice.start_word, config.voice.end_word))
    end, M.kws)
end

return M

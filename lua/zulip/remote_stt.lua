--- Speech to text by the voice service while `voice.remote` is on (authored by agents unless marked 🧑).
--- It spares the battery and the GPU of this machine.
--- `wstt record --no-model` (from v0.12.18) keeps the microphone with echo cancellation and the small keyword spotter here, so the start word stays instant, and never loads the large
--- model; what it hears comes through `--audio-to`. `voice.record` cuts that sound at pauses; a piece goes to the service only while the core needs words (input or command mode).
--- Load here: the spotter, and Lua work for 10 frames of sound a second. With an older wstt speech to text stays local.
local config = require("zulip.config")
local M = {}
--- A piece cut this shortly before its keyword was reported still belongs to it: the spotter answers a little late, and the pause after the word may already have cut it.
M.LATE_KEYWORD_MS = 3000
--- After the end or cancel word its piece is cut this soon, not at the next pause.
M.AFTER_END_MS = 300
M.RETRY_MS = { 1000, 3000, 8000 }
--- While Zulip is out of reach a piece is asked again this often without using up its tries, for as long as the core waits for the words of a reply (`REPLY_WAIT_MS`, 5 min).
M.OFFLINE_RETRY_MS, M.OFFLINE_MAX_MS = 5000, 280000
--- No sound at all for this long: the recorder is dead and is started again.
M.DEAD_MS = 10000

--- Whether speech to text is remote: asked for, and this wstt can listen without its model.
function M.enabled()
    local stream = require("zulip.stream")
    return config.voice.remote == true and stream.enabled() and stream.can("--no-model") and stream.can("--audio-to")
end

--- Whether the hands-free listener is remote too: only when the spotter knows the start and command words, for nothing else opens a mode then.
function M.listens() return M.enabled() and require("zulip.handsfree").spotted_words() ~= nil end

--- 16 kHz mono 16-bit samples on stdout, wstt's lines on stderr, until a line on stdin or a signal. `cat` opens the pipe first, so nothing after wstt's start is missed;
--- it ends with wstt, and is ended when wstt never opened the pipe. wstt finishes a take on SIGINT only; SIGTERM, which just kills it, is for one that does not answer.
local SCRIPT = [[p=$1; shift; mkfifo -m 600 "$p" || exit 1; exec 3<&0
cat "$p" & c=$!
"$@" --audio-to "$p" >/dev/null 3<&- & w=$!
end() { ( kill -INT $w; sleep 1.5; kill -TERM $w ) >/dev/null 2>&1 & }
trap end INT TERM
( read -r _ <&3; end ) >/dev/null 2>&1 & r=$!
wait $w; s=$?
while kill -0 $w 2>/dev/null; do wait $w; s=$?; done
sleep 0.2; kill $r $c 2>/dev/null; rm -f "$p"; exit $s]]
function M.cmd()
    local wstt = vim.list_extend(vim.deepcopy(config.voice.local_stt), { "record", "--no-clipboard", "--no-model", "--device", require("zulip.stream").device() })
    return vim.list_extend({ "sh", "-c", SCRIPT, "wstt-pipe", vim.fn.tempname() .. ".pcm" }, wstt)
end

--- The hands-free listener. An utterance is one piece of speech, numbered after the last the core has seen.
function M.listen(on_text, on_done, on_kws)
    local voice, hf = require("zulip.voice"), require("zulip.handsfree")
    local log, parse = voice.log, require("zulip.stream").parser()
    local session
    local id, told, last = hf.next_utt(), false, nil   -- of the piece going on: its number and whether the core knows it; `last`: the piece just cut that nobody needed
    local function send(utt, audio, try, since_ms)
        local turn = hf.turn   -- not of the take: that starts before voice control counts as on
        since_ms = since_ms or vim.uv.now()
        voice.transcribe(audio, function(err, text)
            if not hf.on or hf.turn ~= turn then return end   -- voice control went off; a recorder replaced meanwhile (`relisten`) loses no words, ids go on over takes
            if err then
                local wait = M.RETRY_MS[try]
                if (require("zulip.events").conn_state or 0) ~= 0 and vim.uv.now() - since_ms < M.OFFLINE_MAX_MS then wait, try = M.OFFLINE_RETRY_MS, try - 1 end
                log("remote stt: utterance %d failed (%s)%s", utt, err, wait and (", again in %d ms"):format(wait) or "")
                if wait then return vim.defer_fn(function() if hf.on and hf.turn == turn then send(utt, audio, try + 1, since_ms) end end, wait) end
                vim.notify("zulip voice: part of what you said could not be transcribed: please say it again (its sound: " .. voice.keep_failed(audio) .. ")", vim.log.levels.ERROR)
                return hf.failed(utt)
            end
            log("remote stt: utterance %d heard %q", utt, text or "")
            if vim.trim(text or "") == "" then hf.no_words(utt) else on_text(text, utt, true) end
        end)
    end
    local function on_piece(audio)
        local utt = id
        if told then hf.clip_end(utt) send(utt, audio, 1) else last = { id = utt, audio = audio, at = vim.uv.now() } end
        id, told, session.cut_at_ms = utt + 1, false, nil
    end
    local function on_frame()
        if #session.piece > 0 and not told and hf.wants_text() then told = true hf.onset(id) end
        return session.cut_at_ms ~= nil and vim.uv.now() >= session.cut_at_ms   -- whether to cut now
    end
    local function keyword(word, seconds)
        if hf.wants_text() then
            on_kws(word, nil, seconds, nil)
            if #session.piece > 0 and word ~= config.voice.start_word:upper() then session.cut_at_ms = vim.uv.now() + M.AFTER_END_MS end
            return
        end
        local late = #session.piece == 0 and last and vim.uv.now() - last.at < M.LATE_KEYWORD_MS and last or nil
        local utt = late and late.id or id
        last = nil
        if not on_kws(word, nil, seconds, utt) then return end
        if not hf.wants_text() then   -- an end or cancel word in ordinary talk opened nothing: that talk stays here
            id = math.max(id, utt + 1)
            return hf.no_words(utt)
        end
        if late then hf.clip_end(utt) return send(utt, late.audio, 1) end
        if #session.piece > 0 then told = true else id = utt + 1 hf.no_words(utt) end   -- too quiet for a piece: nothing to transcribe
    end
    local last_frame_ms = vim.uv.now()
    session = voice.record(nil, M.cmd(), on_text, {
        on_piece = on_piece,
        on_frame = function() last_frame_ms = vim.uv.now() if voice.mic_lost then voice.mic_lost = nil voice.on_mic_back() end return on_frame() end,
        on_stderr = function(data)
            for _, item in ipairs(parse(data)) do
                if item.kind == "kws" then log("remote stt: keyword %s at %.2f s of the take", item.word, item.seconds) keyword(item.word, item.seconds)
                elseif item.kind == "speech" then hf.speech(item.on, id)
                elseif item.kind == "mic_wait" then last_frame_ms = vim.uv.now()   -- no sound to send: wstt opens the microphone again by itself
                elseif item.kind == "mic" then log("remote stt: microphone %s from %.2f s of the take", item.name, item.seconds) end
            end
        end,
        on_close = function(result)
            session.watch:stop() session.watch:close()
            hf.speech(false)
            if session.stopped_by_user or not hf.on then return end
            local lost = voice.mic_lost or { tries = 0 }
            voice.mic_lost = lost
            lost.tries = lost.tries + 1
            if lost.tries == 1 then voice.on_listener_stop("the recorder ended: " .. vim.trim(result.stderr or ""):sub(-100)) end
            local delay_ms = math.min(voice.MIC_RETRY_MAX_MS, voice.MIC_RETRY_MS * 2 ^ (lost.tries - 1))
            log("remote stt: recorder lost (try %d); starting it again in %d s", lost.tries, delay_ms / 1000)
            vim.defer_fn(function() if voice.mic_lost == lost and not voice.listener and hf.on then voice.listen(on_text, function() end, on_kws) end end, delay_ms)
        end,
    })
    session.watch = vim.uv.new_timer()
    session.watch:start(1000, 1000, vim.schedule_wrap(function()
        if not session.stopped and vim.uv.now() - last_frame_ms > M.DEAD_MS then
            log("remote stt: no sound from wstt for %d s: starting it again", M.DEAD_MS / 1000)
            last_frame_ms = vim.uv.now()
            session.recorder:write("q\n")
        end
    end))
    on_done()
end

return M

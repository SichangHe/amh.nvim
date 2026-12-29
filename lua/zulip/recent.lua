--- Recent voice (`voice.recent`, `:ZulipVoiceRecent on|off`): a rolling recording of the microphone while voice control or dictation has it open,
--- so `:ZulipVoiceLog` also sends the last few minutes of audio, and `:ZulipVoiceRecent` shows what was heard when, beside the playable segments.
--- It drops what is old so as to take little disk space, and keeps no less than 5 min.
--- `wstt record` owns the transcription and saves no audio, so a second `ffmpeg` records the same microphone (macOS lets both read it) into
--- independent AAC segments of `SEGMENT_S` in `stdpath("state")/zulip_recent`. How many of the oldest to delete, and whether a log uploads them
--- (not on a metered network), are the voice core's (`recent.rs`, `rc_*`), the same rules as the web app's.
local config = require("zulip.config")
local core = require("zulip.core")
local M = { SEGMENT_S = 20, WRAP = 60, max_bytes = nil }   -- WRAP: ffmpeg reuses its segment names after this many, so even a recorder nobody rotates (its Neovim gone) keeps at most WRAP segments (~20 min, ~5 MB)   -- max_bytes: the core's budget (nil: its default, 4 MiB); tests make it tiny

local h, job, run, segs = nil, nil, nil, {}   -- segs: { start, stop, name, bytes } oldest first, as the core keeps them
local flushing = {}

local function log(...) require("zulip.voice").log(...) end
local function lib()
    local got, l = pcall(core.lib)
    if not got then return nil end
    -- an older library: no recent voice (each function checked, as tests/ffi_symbols.lua wants)
    local have = pcall(function() return l.rc_new end) and pcall(function() return l.rc_add end) and pcall(function() return l.rc_locate end)
        and pcall(function() return l.rc_bytes end) and pcall(function() return l.rc_clear end) and pcall(function() return l.rc_upload end)
    if not have then return nil end
    return l
end

function M.dir() return vim.fs.joinpath(vim.fn.stdpath("state"), "zulip_recent") end
local function index_path() return vim.fs.joinpath(M.dir(), "index.json") end
local function save_index()
    pcall(vim.fn.writefile, { vim.json.encode(segs) }, index_path())
end

--- `HHMMSS.mmmZ`: a segment's UTC start, the clock of the web app's segment names (the relay accepts only these).
function M.seg_name(ms)
    local s = math.floor(ms / 1000)
    return os.date("!%H%M%S", s) .. (".%03dZ"):format(ms % 1000)
end

local function now_ms()
    local s, us = vim.uv.gettimeofday()
    return s * 1000 + math.floor(us / 1000)
end
M.now_ms = now_ms

--- The core's bookkeeping, rebuilt from the index of an earlier Neovim (the files stay across restarts).
local function handle()
    local l = lib()
    if not l then return nil end
    if not h then
        h = l.rc_new(M.max_bytes or 0 / 0, 0 / 0)
        local ok, lines = pcall(vim.fn.readfile, index_path())
        local ok2, saved = pcall(vim.json.decode, ok and table.concat(lines, "\n") or "")
        segs = {}
        for _, s in ipairs(ok2 and type(saved) == "table" and saved or {}) do
            if vim.uv.fs_stat(vim.fs.joinpath(M.dir(), s.name)) then
                segs[#segs + 1] = s
                l.rc_add(h, s.start, s.stop, s.bytes)
            end
        end
    end
    return h
end

M.STALL_SEGMENTS, M.MAX_FAILURES = 2, 3
local failures, last_source, last_tick = 0, nil, nil   -- recordings in a row that failed or got no sound; what the last one listened to; when `tick` last ran

--- Tell the user that recent voice is not recorded, and why.
local function say_stopped(why)
    log("recent: not recording: %s", why)
    vim.notify("zulip: recent voice is not being recorded: " .. why, vim.log.levels.WARN)
end

--- A finished segment from ffmpeg's list: renamed to its UTC start, reported to the core, the oldest deleted as it says.
local function keep(file, start, stop)
    local l, hh = lib(), handle()
    local path = vim.fs.joinpath(M.dir(), file)
    local stat = vim.uv.fs_stat(path)
    if not stat then return end
    local name = M.seg_name(start) .. ".m4a"
    os.rename(path, vim.fs.joinpath(M.dir(), name))
    local drop = l.rc_add(hh, start, stop, stat.size)
    if stat.size > 0 then segs[#segs + 1] = { start = start, stop = stop, name = name, bytes = stat.size } end
    for _ = 1, drop do
        local old = table.remove(segs, 1)
        if old then os.remove(vim.fs.joinpath(M.dir(), old.name)) end
    end
    if drop > 0 then log("recent: dropped %d oldest segment(s), kept %d (%d KB)", drop, #segs, math.floor(l.rc_bytes(hh) / 1024)) end
    save_index()
end

--- Reads the segments ffmpeg finished since the last look (`list.csv`: `file,start_s,end_s` per finished segment).
local function collect(r)
    local ok, lines = pcall(vim.fn.readfile, r.list)
    if not ok then return end
    for i = r.seen + 1, #lines do
        local file, a, b = lines[i]:match("^([^,]+),([%d.]+),([%d.]+)$")
        if file then
            if r.stalled then log("recent: recording again") end
            r.seen, r.grew, r.stalled, failures = i, now_ms(), nil, 0
            keep(file, r.t0 + math.floor(tonumber(a) * 1000), r.t0 + math.floor(tonumber(b) * 1000))
        end
    end
end

--- A new named pipe for `wstt record --audio-to` (16 kHz mono, 16 bits), or nil. In Neovim's own temporary directory, which goes with it.
function M.pipe()
    if vim.fn.has("win32") == 1 then return nil end
    local path = vim.fn.tempname() .. ".recent"
    local ok, r = pcall(function() return vim.system({ "mkfifo", "-m", "600", path }):wait(1000) end)
    return ok and r.code == 0 and path or nil
end

--- The pipe of the wstt that has the microphone now (voice control, else dictation); nil: an older wstt, or none.
function M.source()
    if config.voice.recent_input then return nil end
    local voice = require("zulip.voice")
    local rec = voice.listener and voice.listener.recorder or voice.session and voice.session.recorder
    return rec and rec.audio or nil
end

--- The recording command: `voice.recent_input` (ffmpeg input arguments, e.g. for tests), else what wstt hears (`source`), else the microphone of `voice.device` through avfoundation.
--- avfoundation in ffmpeg 8 keeps one buffer and drops it when the next one comes; at 96 kHz more than half of the sound was missing from every file. wstt drops nothing.
function M.cmd(prefix, list, source)
    local input = config.voice.recent_input or source and { "-f", "s16le", "-ar", "16000", "-ac", "1", "-i", source }
    if not input then
        local device = require("zulip.voice").auto_device or (config.voice.device ~= "auto" and config.voice.device) or "default"
        local mac = vim.uv.os_uname().sysname == "Darwin"
        input = { "-f", mac and "avfoundation" or "pulse", "-i", mac and ":" .. device or device }
    end
    return vim.list_extend(vim.list_extend({ "ffmpeg", "-nostdin", "-loglevel", "error" }, input), {
        "-ac", "1", "-c:a", "aac", "-b:a", "32k", "-f", "segment", "-segment_time", tostring(M.SEGMENT_S), "-segment_format", "mp4",
        "-segment_wrap", tostring(M.WRAP), "-segment_list", list, "-segment_list_type", "csv", "-reset_timestamps", "1", prefix .. "-%05d.m4a" })
end

local function start()
    vim.fn.mkdir(M.dir(), "p")
    pcall(require("zulip.guard").reap_recent, M.dir())   -- recorders and segments of Neovims that died: at every start, not once per Neovim
    local t0 = now_ms()
    local prefix = "run" .. t0
    local r = { t0 = t0, source = M.source(), list = vim.fs.joinpath(M.dir(), prefix .. ".csv"), seen = 0 }
    local ok, proc = pcall(vim.system, require("zulip.guard").wrap(M.cmd(vim.fs.joinpath(M.dir(), prefix), r.list, r.source)), { stdin = false, text = true }, vim.schedule_wrap(function(result)
        collect(r)
        os.remove(r.list)
        for _, f in ipairs(vim.fn.glob(vim.fs.joinpath(M.dir(), prefix .. "-*.m4a"), false, true)) do os.remove(f) end   -- an unfinished piece
        if result.code ~= 0 and result.code ~= 255 and result.signal ~= 2 and result.signal ~= 15 and not r.asked then
            log("recent: ffmpeg exit %d: %s", result.code, vim.trim(result.stderr or ""):sub(-200))
            failures = failures + 1
            if failures > M.MAX_FAILURES then say_stopped("ffmpeg fails; `:ZulipVoiceLog` has the reason") end
        end
        if run == r then job, run = nil, nil end
        local waiting = flushing
        flushing = {}
        for _, f in ipairs(waiting) do f() end
    end))
    if not ok then return log("recent: cannot start ffmpeg: %s", tostring(proc)) end
    job, run = proc, r
    log("recent: recording segments of %d s from %s", M.SEGMENT_S, r.source and "wstt" or "the microphone")
end

--- Whether the microphone is open here: voice control or dictation.
function M.mic_open()
    return require("zulip.handsfree").on == true or require("zulip.voice").session ~= nil
end

--- Ask the recorder to end: SIGINT, so that ffmpeg closes the current segment, which is kept; SIGKILL for one that still waits for sound seconds later.
local function finish()
    job:kill(2)
    run.asked = (run.asked or 0) + 1
    if run.asked > (run.source and 3 or 10) then job:kill(9) end
end

--- ffmpeg can wait for good for a microphone that is gone, and nothing says so. A muted microphone is no such case: it sends silence.
--- No finished segment for `STALL_SEGMENTS` segments: ffmpeg on the microphone is started again, at most `MAX_FAILURES` times in a row. One that reads from
--- wstt is left alone: wstt opens the microphone again itself, and the recording goes on in the same file. When nothing helps, the user is told once.
local function watch()
    if run.restart then return finish() end
    local stall_ms = M.STALL_SEGMENTS * M.SEGMENT_S * 1000
    if run.stalled or now_ms() - (run.grew or run.t0) <= stall_ms then return end
    run.stalled, failures = true, failures + 1
    if run.source then return say_stopped("no sound from wstt; it goes on when sound is back") end
    if failures > M.MAX_FAILURES then return say_stopped("no sound from the microphone; switch voice control off and on to try again") end
    log("recent: no new segment for %d s, starting the recorder again", stall_ms / 1000)
    run.restart = true
    finish()
end

--- Every second: record while the setting is on and the microphone is open; pick up finished segments.
function M.tick()
    if not lib() then return end
    local want = config.voice.recent == true and #config.voice.via == 0 and M.mic_open()
    if run and last_tick and now_ms() - last_tick > 5000 then run.grew = now_ms() end   -- the computer slept: no fault of the recorder
    last_tick = now_ms()
    if run then collect(run) end
    if not want or M.source() ~= last_source then failures, last_source = 0, M.source() end
    if want and not job then
        if failures <= M.MAX_FAILURES then start() end
    elseif job and (not want or run.source ~= M.source()) then   -- or another wstt has the microphone now: a new recording from that one
        finish()
    elseif job then
        watch()
    end
    if config.voice.recent ~= true and not job then
        if #segs > 0 then M.clear() end
        M.stop_watch()   -- the 1 s timer runs only while the setting is on (or a recording is closing)
    end
end

--- Ends the segment being recorded (it is kept), then `on_done()`; recording starts again at the next tick.
function M.flush(on_done)
    if not job then return on_done() end
    flushing[#flushing + 1] = on_done
    job:kill(2)
end

function M.clear()
    for _, s in ipairs(segs) do os.remove(vim.fs.joinpath(M.dir(), s.name)) end
    segs = {}
    if handle() then lib().rc_clear(h) end
    save_index()
    log("recent: cleared")
end

function M.segments() handle() return segs end
function M.locate(t) return lib().rc_locate(handle(), t) end

--- The network for `rc_upload`: Neovim cannot tell cellular (a phone's hotspot) from Wi-Fi, so it is unknown (0) unless `voice.recent_metered` says so.
function M.net() return config.voice.recent_metered and 2 or 0 end

--- `rc_upload`: 0 upload, 1 setting off, 2 nothing recorded, 3 metered.
function M.decide()
    local l = lib()
    if not l then return 1 end
    return l.rc_upload(config.voice.recent == true and 1 or 0, #M.segments(), M.net())
end
M.WHY = { [1] = "setting off", [2] = "nothing recorded", [3] = "metered network" }

local function offset(ms) return ("+%d:%04.1f"):format(math.floor(ms / 60000), (ms % 60000) / 1000) end

--- What was heard when: each log entry `{ t, text }` from the oldest segment on, with the segment holding it and the offset into it.
function M.timeline(entries)
    if #segs == 0 then return {} end
    local out = {}
    for _, e in ipairs(entries) do
        if e.t >= segs[1].start then
            local i = M.locate(e.t)
            local where = i ~= i and "(gap)" or (i >= #segs and "(recording)" or ("%s %s"):format(segs[i + 1].name, offset(e.t - segs[i + 1].start)))
            out[#out + 1] = ("%-26s %s"):format(where, e.text)
        end
    end
    return out
end

--- The tar of the kept segments and `timeline.txt` for the relay; `on_done(err, path)`.
function M.bundle(on_done)
    M.flush(function()
        local names = vim.tbl_map(function(s) return s.name end, segs)
        if #names == 0 then return on_done("nothing recorded") end
        vim.fn.writefile(M.timeline(require("zulip.voice").log_entries()), vim.fs.joinpath(M.dir(), "timeline.txt"), "S")
        local tar = vim.fs.joinpath(vim.fn.stdpath("state"), "zulip_recent.tar")
        vim.system(vim.list_extend({ "tar", "-cf", tar, "-C", M.dir() }, vim.list_extend(names, { "timeline.txt" })), { text = true }, vim.schedule_wrap(function(r)   -- ends: tar
            if r.code ~= 0 then return on_done("tar: " .. vim.trim(r.stderr or "")) end
            on_done(nil, tar, #segs)
        end))
    end)
end

--- `:ZulipVoiceRecent`: a buffer with each kept segment and the log lines heard in it; `<CR>` on a segment plays it.
function M.show()
    M.flush(function()
        local lines, at = {}, {}
        if #M.segments() == 0 then
            lines = { config.voice.recent and "No recent voice yet: it records while voice control or dictation has the microphone open." or "Recent voice is off: :ZulipVoiceRecent on" }
        end
        local entries = vim.tbl_filter(function(e) return #segs > 0 and e.t >= segs[1].start end, require("zulip.voice").log_entries())
        for i, s in ipairs(segs) do
            lines[#lines + 1] = ("▶ %s  %d s  %d KB  (<CR> plays)"):format(os.date("%H:%M:%S", math.floor(s.start / 1000)), math.floor((s.stop - s.start) / 1000), math.floor(s.bytes / 1024))
            at[#lines] = s
            for _, e in ipairs(entries) do
                if M.locate(e.t) == i - 1 then lines[#lines + 1] = ("    %s  %s"):format(offset(e.t - s.start), e.text) end
            end
        end
        local buf = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        vim.bo[buf].modifiable = false
        vim.api.nvim_buf_set_name(buf, "zulip-recent-voice-" .. buf)
        vim.keymap.set("n", "<CR>", function()
            local s = at[vim.api.nvim_win_get_cursor(0)[1]]
            if s then M.play(s) end
        end, { buffer = buf })
        vim.api.nvim_set_current_buf(buf)
        M.last_buf = buf
    end)
end

function M.play(s)
    local path = vim.fs.joinpath(M.dir(), s.name)
    local cmd = vim.fn.executable("afplay") == 1 and { "afplay", path } or { "ffplay", "-nodisp", "-autoexit", "-loglevel", "quiet", path }
    if M.player then pcall(function() M.player:kill(15) end) end
    M.player = vim.system(require("zulip.guard").wrap(cmd))
end

--- `:ZulipVoiceRecent on|off` (saved), or without an argument the retrace buffer.
function M.command(arg)
    if arg == "on" or arg == "off" then
        if not lib() then return vim.notify("zulip voice: this voice core library has no recent voice; update it", vim.log.levels.WARN) end
        config.voice.recent = arg == "on"
        require("zulip.state").save()
        M.watch()
        M.tick()
        return vim.notify("zulip voice: recent voice " .. arg .. (arg == "on" and " (recorded while the microphone is open; sent with :ZulipVoiceLog)" or " (deleted)"))
    end
    M.show()
end

local timer
function M.watch()
    if timer then return end
    timer = vim.uv.new_timer()
    timer:start(1000, 1000, vim.schedule_wrap(M.tick))
end

function M.stop_watch()
    if timer then timer:stop() timer:close() timer = nil end
end

--- At a reload and when Neovim ends. A sound recorder closes its segment and ends on SIGINT. One that waits for a microphone that is gone ignores it, and after
--- a reload nobody knows it any more: it kept running for hours. So it is watched on here, and killed `KILL_S` after the reload at the earliest, and only when it
--- has finished no segment for `STALL_SEGMENTS` segments: one that is slow, or still records, ends by itself and loses nothing. The seconds are counted
--- by the timer, so a sleep of the computer is none.
M.KILL_S = 10
function M.shutdown()
    M.stop_watch()
    if not job then return end
    local old, r = job, run
    old:kill(2)
    local function finished()   -- segments in ffmpeg's list
        local ok, lines = pcall(vim.fn.readfile, r.list)
        return ok and #lines or 0
    end
    local asked_s, n, quiet_s = 0, r.seen, (now_ms() - (r.grew or r.t0)) / 1000
    local t = vim.uv.new_timer()
    t:start(1000, 1000, vim.schedule_wrap(function()
        if t:is_closing() then return end
        if job ~= old then return t:close() end   -- it has ended
        asked_s, quiet_s = asked_s + 1, quiet_s + 1
        local now = finished()
        if now > n then n, quiet_s = now, 0 end
        if asked_s >= M.KILL_S and quiet_s > M.STALL_SEGMENTS * M.SEGMENT_S then
            t:close()
            log("recent: the recorder of before the reload hangs, ending it")
            old:kill(9)
        end
    end))
end

return M

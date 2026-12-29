# Voice

(authored by agents unless marked 🧑)

before you change something: [traps that no test catches](pitfalls.md)

🧑 "We should separate out the voice services and allow the NeoVim Zulip plugin to also use it."
🧑 "The agent switching control should also work in nvim"
🧑 "Ideally, the experience would be similar to the web." (model: `agent_managers/zulip-voice/v2/design.md`)

`lua/zulip/voice.lua`: service client and dictation; protocol `agent_managers/zulip-voice/service/protocol.md`
- one event queue (`events.start` with `name = "voice"`, narrowed to the relay channel) delivers results and bundles
    - `call`: POST a JSON request to topic = op; a waiter keyed by request id gets the bot's result; no polling, no deletes or acks (the service sweeps)
    - proactive results with `bundle` are kept in `M.bundles` by message id; read back from topic `tts` after each registration
- `tts(texts, first_idx)`: one request, several chunks, one AAC bundle with `offsetsMs`; `fetch` downloads it, minting a new link when older than 50 s
- `stt`: `POST /user_uploads` (`api.request` with `{ file = path }`), then `stt` with `attachment`
- `blocks`/`chunks`: Lua port of `text.mjs`; blocks keep their line range for highlighting
- dictation: recorder writes 16 kHz 16-bit samples to stdout; `q` on stdin stops it
    - frames of 100 ms: level by root mean square; speech piece cut after `pause_ms` of quiet or `max_piece_s`
    - each piece becomes a WAV, uploaded and transcribed; results go in order to an extmark that follows the insertion
    - finishes when the recorder has exited and its output is read (`settle`); `<Esc>` cancels
    - `player.hold` pauses reading meanwhile
- speech level: threshold is the highest of `silence_rms`, 3 times a tracked quiet floor and a tenth of the decaying peak; on stop the remainder is always sent, and the whole recording when nothing passed
- microphone: `resolve_device`; `auto` on macOS lists avfoundation devices, drops virtual ones, probes candidates for 0.5 s and caches the first with a nonzero signal; all-zero capture clears the cache and reports with the device list
- `log`: in-memory ring of 2000 lines (frame levels every 5 s), sent in parts of 9000 characters (frames, levels, cuts, uploads, transcripts, insertions); `:ZulipVoiceLog` sends it with the relay `log` op
- recent voice (`recent.lua`, `voice.recent`): `ffmpeg` segments of 20 s AAC in `stdpath("state")/zulip_recent`; the voice core (`rc_*`) says which oldest to delete and whether a log uploads them (one tar with `timeline.txt`; the relay unpacks it beside `client.log` under `recent/`)
    - the sound comes from wstt (`--audio-to`, a named pipe; from v0.12.17), which drops nothing and follows a change of the input device; the line "recording segments of 20 s from ..." names the source
    - an older wstt, or remote speech: ffmpeg opens the microphone itself, and at 96000 Hz the files hold only 0.40-0.46 of their stated length: avfoundation in ffmpeg 8 keeps 1 audio buffer and drops it unread when the next comes; no option of ffmpeg helps
    - no new segment for 40 s: ffmpeg on the microphone is started again, 3 times in a row at most; one that reads from wstt is left alone, as wstt opens the microphone again itself. When nothing helps, the user is told once and the log says why
    - wstt never waits for the recorder; a muted microphone is recorded as silence
- a request also while any request waits, one shared read of the relay channel every 3 s (`FALLBACK_MS`), because the event queue can lose results across reconnects; registration backfills the whole channel
- `send_when_done` (`<CR>` while recording): flags the session, stops the recorder; `close` writes the buffer once every piece is in
- `check` (`:ZulipVoiceCheck`): plays 0.3 s of silence, records 4 s, transcribes it, pings the service

audio location: `play_cmd` and `record_cmd` run here, or where `voice.via` says
- 🧑 "I run MVM on the client so that is not an issue": local is the default; `via` for a remote nvim

tests: `tests/voice.lua` against the live service; speaker and microphone replaced by files and `ffmpeg`

below
- [reading aloud](design/voice_reading.md): `player.lua`
- [hands-free voice control](design/voice_handsfree.md): `handsfree.lua`, `switch.lua`
- [listening with wstt](design/voice_listening.md): standby, input device
- [remote speech](design/voice_remote.md): `remote_stt.lua`

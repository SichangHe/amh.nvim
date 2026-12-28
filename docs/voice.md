# Voice

(authored by agents unless marked 🧑)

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
    - known fault (found Dec 26 2026): at 96000 Hz the files hold only 0.40-0.46 of their stated length. ffmpeg 8.0.1 `libavdevice/avfoundation.m` keeps one audio buffer and drops it unread when the next one comes, and `fftools/ffmpeg_demux.c` sleeps 10 ms after an empty read; buffers there probably come every 5 ms (not measured). At 24000 Hz (21 ms) nothing is lost. No ffmpeg option helps; the way out is to take the sound from wstt (`--audio-to`)
- a request also while any request waits, one shared read of the relay channel every 3 s (`FALLBACK_MS`), because the event queue can lose results across reconnects; registration backfills the whole channel
- `send_when_done` (`<CR>` while recording): flags the session, stops the recorder; `close` writes the buffer once every piece is in
- `check` (`:ZulipVoiceCheck`): plays 0.3 s of silence, records 4 s, transcribes it, pings the service

`lua/zulip/player.lua`: reading
- run: queue of items (message, blocks, chunks); `i` item, `idx` 0-based chunk, `state`
- decisions: the core's `play` machine (as the web `player.mjs`); its items are all chunks of the run in a row (`pos_of`, `flat_of`)
    - 🧑 "the Rust core should call. An interface. And adding the [actions] ... to force things to happen"
    - `feed` steps it and runs its actions: silence → `halt`; chunk ended → cursor to that chunk's end, `mark` messages finished; chunk started → highlight; load → `get_bundle`; start → `play_cmd`
    - failed or timed-out load: core retries with backoff (status `⚠ Retrying`), one notification per chunk
    - `paused` (human) vs `held` (dictation, `may_play` 0) kept in Lua; a step while paused/held stays pending (`moved`) until resume
- a bundle plays in one `play_cmd` process started with `-ss` at the chunk's offset; a 100 ms ticker maps elapsed time to the chunk: crossing into the next one is a core `boundary`, else sentence highlight
    - next bundle (or the next message's first) is fetched while one plays; with no pre-rendered bundle the core decides the requests (`pace_first`, `pace_batch`): the chunk waited for alone, the second chunk of a message alone (the first is split short, about 5 s of sound), then up to 12 chunks and 900 characters (local speech 3 chunks)
- message end calls `mark(id)`, which marks it and earlier unread messages read (forward only)
- `autoplay`: unread messages of others, queued once per message id; ignored while dictating
- position and next target are the voice core's (`nav.lua`, core `nav.rs`): the player reports a chunk started (`S`), heard to its end (`E`), its progress (`P`), paused (`Z`), the reading ran out (`Q`) or stopped (`H`); skips, "previous/latest message", restart, resume and autoplay ask the core (`conversation.lua` `carry_out` plays its answer). Quick presses within the core's 350 ms debounce move the target only; the last one plays
- speed: `atempo` filters (two chained above 2.0) passed with `-ss`; elapsed time scales by speed; changing it restarts the chunk
- follow: when `run.following`, a chunk's end moves the cursor there, and a load moves it to the new position; a `CursorMoved` not caused by the player turns it off
- keys: one table in `conversation.open`; voice actions sit on insert/change keys (`i o O a A s S c p r x I`) that do nothing in the read-only buffer, rare ones on `gv` + letter; `tests/run.lua` feeds the real keys; compose buffers only get `<C-g>` (normal), `<C-c>`, and `<CR>`/`<Esc>` while recording
- status line: winbar of conversation windows from `status_line`
- in voice control every switch says "Now on NAME" at the open, before anything is loaded; the waiting sound plays while a thread is fetched for the first time (`conversation.open`, `start_waiting`)
- `after_reading` runs `conversation.switch_to` once the queue ends; `stop` cancels it

audio location: `play_cmd` and `record_cmd` run here, or where `voice.via` says
- 🧑 "I run MVM on the client so that is not an issue": local is the default; `via` for a remote nvim

tests: `tests/voice.lua` against the live service; speaker and microphone replaced by files and `ffmpeg`

`lua/zulip/handsfree.lua`: voice control, ported from the web client (`v2/app.mjs` voice-control section)
- `voice.listen` runs the recorder with `on_text` instead of a buffer; the same level tracking and pause cuts, 1.2 s preroll ring
- `heard`: no reply open: `after_start_word` (fuzzy, aliases) opens one, else the piece is ignored
    - open: pauses `player`, ready earcon, reads `next`/`back` as skips, else types the rest into the compose buffer
    - each piece appends; `strip_end_word` found: send after 1 s of quiet, else after `long_silence_s`; empty: close after `empty_s`
    - send writes the compose buffer, done earcon, resumes the player if the reply paused it
- `voice.earcon`: tones played through `play_cmd`; frames count as silence while it sounds (`mute_until_ms`)
- reading: a pause tells the core (`Z`); a chunk's audio starts where the core says (`nav.seek`: where that very chunk was paused, else its start); skipping forward marks the left message read; `play` from the cursor marks earlier messages read

`lua/zulip/switch.lua`: `matches` ranks threads by squashed name (exact, prefix, substring, edit distance); `run` opens or asks via `vim.ui.select`; handsfree `switch_to` uses it and keeps `choice` for "first/second/third"
    - dictation diagnostics: log lists playback state at start, capture stats (mean, max, floor, clipped samples); the last 2 min of raw audio is saved to `stdpath("cache")/zulip/last_dictation.wav`; `hold` kills every player process

standby (Dec 26 2026; `voice.standby`, default true; `stream.lua`, `voice.lua` `follow`, `handsfree.lua`)
- 🧑 "we should only run the smaller model. At all time and run the large model only for. Input and command mode"
- `wstt record --standby ATTENTION,TORNADO` runs only the keyword spotter until a listed word or our `live`. Used only when `wstt help` names it (`stream.can`, asked once per binary version); an older wstt works as before
- the core says whether text is needed (`vs_wants_text(h, core.now())`: its own clock, not `vim.uv.now()`); the plugin only carries it out: `live` at once, `standby S` after 2 s without need, again every 10 s, because wstt never goes back by itself (S = time of the newest `kws:` line handled; wstt ignores it if a listed word came later)
- lines of wstt, times in seconds of audio
    - `kws: WORD t=S`; `mode: live T` / `mode: standby T` answers every `live` and `standby`; always `live` when the spotter's model is missing
    - `done: T`: all said before T is printed or had no words; the only proof that text is complete. `lost: T1 T2`: a model run failed twice
    - `seg:` may come after `mode: standby`; the last partial is repeated every 5 s in standby
- why `done:` exists: on a slow Mac the first words come seconds late, and guesses by silence (6 s without words, 8 s deaf check, end of reply) lost a reply or cut it to its last word. With `done:` the core waits for the recognizer (`Transcribed`, core `DESIGN.md`)
- price: a start or command word the spotter misses is no longer caught by the large model (2 of 54 in 6.3 h of logs). With wstt v0.12.16 speech without such a word also does not stop the app's own prompts
- `speech: start T` / `speech: end T` in standby (`handsfree.speech`): the human talks, so the prompt being said stops. Used only from a wstt whose `help` names `--audio-to` (v0.12.17): it tells them only while echo cancellation is on, v0.12.16 always. Its author measured on GitHub's Mac: the app's own prompts counted as speech 23 of 23 times without echo cancellation, 0 of 24 with it; not measured with a real loudspeaker in a room
- tests: `standby.lua`; `standby_real.lua` plays raw wstt lines at their real times (record: wstt's stderr of a made-up clip, unedited); `standby_command.lua`. No test joins the real plugin, real wstt and a microphone

input device (Dec 27 2026; `stream.lua` `device`)
- 🧑 "does not handle switching. Input devices automatically"
- a wstt whose `help` names `--device` (v0.12.17) gets `--device NAME` for a name in `voice.device`, else `--device default`: it follows the Mac's input device within the same take, so mode, times and an open reply go on; a named device that is absent means the default. An index means something to ffmpeg only, so the picker saves the name
- `mic: NAME T` at the start and at each change goes to the log (`stream: microphone NAME from T s of the take`)
- tested here with a made-up wstt; the switching itself by wstt's author with virtual devices only

remote speech (Dec 27 2026; `voice.remote`, `:ZulipVoiceRemote on|off`, remembered in the state directory; `remote_stt.lua`, `local_tts.follow_remote`)
- 🧑 "an option to use remote for. The S D T and T T S and so on ... They are draining the batteries and burning GPU like crazy"
- on: the voice service makes the speech and no `wtts` runs; `wstt record --no-model` (from v0.12.18) keeps the microphone, echo cancellation and the keyword spotter here, so start words stay instant. With an older wstt recognizing stays local
- its sound comes through `--audio-to` and is cut at pauses; a piece is sent only while the core wants words (input and command mode, dictation), plus the last piece of up to 3 s before a start word, because the spotter answers a little late. Other talk never leaves the machine
- price: no partial text while talking, words come after a pause plus the way to the service and back, and nothing is recognized offline
- `wstt record` that ends by itself while voice is on is started again after 2, 4, .. 30 s, here (`remote_stt.lua` `on_close`) as in local listening (`voice.lua` `listen_stream`). wstt v0.12.18 counts on it: when macOS's echo cancellation blocks itself at a device change (2 of about 220 test switches), it ends about 16 s later, server too, and only a new one works
- a failed piece is asked again after 1, 3 and 8 s, and every 5 s for up to 280 s while Zulip is out of reach; after that its sound is kept as `not_transcribed.wav` in the cache directory (the last one only); the voice core puts the pieces of a reply in order by their numbers
- the voice queue's poll may use the calls kept for sends while a transcription is awaited: in a busy minute the answer waited for the call cap (found by the e2e test)
- tests: e2e `remote_speech_runs_no_local_engine`, `remote_listening_runs_no_model`, `remote_words_survive_a_switch_and_an_outage` with a made-up wstt. `real_wstt_without_its_model` with the real one and a generated clip, run by hand on GitHub's Mac (2026-12-27, build 417ed91 of v0.12.18): the start word opened the reply, its 3 pieces arrived, one post. Not tested: a real microphone

releasing: `main` installs itself on the human's computer once the `test` workflow is green, so push an exact commit (`git push origin SHA:refs/heads/main`), never `HEAD` from a waiting job, and keep unapproved work in a worktree

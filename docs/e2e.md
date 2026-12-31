# End-to-end playtests

the gate that runs the real plugin, not a model of it
- `tests/e2e/all.sh` runs each scenario of `tests/e2e/flows.lua` in its own headless Neovim
    - the real `lua/zulip/*` and the real voice core library, loaded as a user's Neovim does
    - library = the published release asset in a fresh data dir; `ZULIP_VOICE_CORE_LIB` picks another (the core's release workflow tests the one it is about to publish)
    - `nvim --headless -u NONE -l tests/e2e/run.lua NAME` runs one; `--list` / `--known` name them
- `tests/ffi_symbols.lua` (in `tests/all.sh`): every core function the plugin calls exists in the published library or is behind `pcall(function() return lib.NAME end)` with a fallback

the world around the plugin (nothing in the plugin is replaced)
- `fake_zulip.py`: HTTP stub, the endpoints the plugin calls (`/register`, `/events` long poll, `/messages`, `/messages/flags`); control calls under `/_ctl/`
- `fake/wstt`: prints on stderr what the test appends to `$E2E_MIC` (`partial`, `kws`, `seg`, `die`), repeats the take every 0.5 s as the real one
- `fake/wtts`: silent WAV of `$E2E_MS_PER_CHAR` ms per character; logs each text as `spoken`
- `/_ctl/relay` (`w.relay("refuse"|"hang")`): the voice relay channel drops or never answers its calls
- `fake/play`: reads the WAV, sleeps its length, logs `play_start` / `play_end` / `play_cut`
- every fake appends to `$E2E_LOG`; `lib.lua` adds the plugin's tones (`earcon`); assertions read that timeline and the buffer

writing a scenario
- state the observable timeline in a comment, then `e2e.start`, `e2e.open`, `e2e.voice_on`, `w.reply`, `w.command`, `w.post`, `w.delete`, `w.edit`, `w.mic`
- waits are on conditions (`e2e.wait`), never fixed sleeps longer than the thing waited out
- a scenario that fails on the current code and is a known bug goes to `known_failing` with the reason; `all.sh` reports it and fails when it starts to pass

scenarios shared with the web app
- `SHARED_TESTS=path/to/agent_manager/zulip-voice/shared-tests tests/e2e/shared.sh [NAME...]` runs that list on the real plugin (`shared.lua`); its README there describes the steps
- CI skips them, with a warning, while agent_manager is private: run them by hand before a push
- compared: what is read aloud, said, posted, left unread; never timing
- a known failure is listed beside its scenario (`known_failing.nvim`), and the run fails when it starts to pass
- `SHOW=1` prints the outcome of `shared.lua NAME`, `STEPS=1` its steps
- `w.net(false)` cuts the whole server off

run on a machine without `ffmpeg` or with a core not yet published
- `ZULIP_VOICE_CORE_LIB=.../target/release/libvoice_core.so`; never the debug library: its slowness gives false failures. Rerun a failure with the same library before calling it load
- scenarios `*_onto_*` write a second library beside the first: one directory for each, else they overwrite a loaded library and crash
- without `ffmpeg` these fail, not by a fault: unit `local_tts`, `hold_leadin`, `loading_sound`, `fixes_reading`, `pause_after_start`, `queue_end`, `recent_voice`, `reconnect_resume`, `lookahead_stall`, `tts_supersede`; e2e `recent_voice_goes_with_a_log`. `exit_after_stop` may time out on Linux, with old code too; e2e `history_wait_follows_voice_control` fails under load and passes alone
- a green run of this repository does not prove a test stable: `fixes_reading` failed in 5 of 15 runs with c5bf439 and the core f764991 (repeated spoken cues held up the reading; cured in core adbcf9d), yet passed here; only the core's run showed it
- a test that fails only in CI may need a busy machine: run it 40 times, 14 at once (`seq 40 | xargs -P 14`); `after_reply` failed 7 of 40 so (voice control coming on goes on with a paused reading by itself when autoplay is on: known, not changed)
- order of a change in both repositories: the plugin first (the core's release run tests the plugin's main), unless a new plugin test needs the new core: then the core first. Shared scenarios that need a new core go to agent_manager's main only after the plugin's own run ended

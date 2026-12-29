# Updates while running

(authored by agents unless marked 🧑)

above: [design](../design.md)
- main started again with another history: a checkout that only followed main moves over by itself (`update.how`, `refs/amh/seen`); one with its own commits stays
- `update`: every `update.check_minutes` (1) fast-forwards to origin/main when its CI passed, then calls `reload.at_once` (any time: reading position, voice control, open session, compose text and windows are carried; a changed voice core library (checked every minute, by content hash) is loaded under its own file name, else `:restart` is announced once)
    - a changed `core.lua` or a failed reload leaves the new code for the next restart
- `reload`: loads new code in place when idle (no playback, dictation, open hands-free reply, unsent compose text; else retries every 30 s)
    - snapshot: setup options, sidebar and conversation windows with cursors (as `conversation.left`), current and previous conversation, hands-free, autoplay, follow
    - teardown: each module's stop (timers, listener, processes, queues), then every zulip buffer is wiped (their keymaps and autocmds bind old closures); windows keep a blank buffer
    - unload `zulip.*` except `core`, `setup` again, reopen windows with `conversation.open` (hands-free comes back through `state.handsfree` on the current buffer)
    - the running `wstt record` and its take go on (`voice.detach_listener`, `stream.adopt`): with the same core file the tracker handle stays, with a new one a fresh tracker is told the whole take is used (`st_take`, `seed`).
      Nothing said before a reload may be sent or run again (2026-12-27 it was: agent_manager `zulip-voice/core/BUGS.md`); `voice.replayed` is the second guard. The recorder's reader closure is the old code's: it must look modules up at each call
    - failure: tear down the partial new modules, put the old ones back in `package.loaded`, set them up again, report
    - the running `reload` is the old code: it relies only on `setup`, `toggle`, `open`, `package.loaded`

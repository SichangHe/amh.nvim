# Reading aloud

(authored by agents unless marked 🧑)

above: [voice](../voice.md)

`lua/zulip/player.lua`: reading
- run: queue of items (message, blocks, chunks); `i` item, `idx` 0-based chunk, `state`
- decisions: the core's `play` machine (as the web `player.mjs`); its items are all chunks of the run in a row (`pos_of`, `flat_of`)
    - `feed` steps it and runs its actions: silence → `halt`; chunk ended → cursor to that chunk's end, `mark` messages finished; chunk started → highlight; load → `get_bundle`; start → `play_cmd`, or the player that fades out when stopped (`fading_player.lua`: `wtts --play`, behind `ffmpeg` for another speed or format)
    - failed or timed-out load: core retries with backoff (status `⚠ Retrying`), one notification per chunk
    - `paused` (human) vs `held` (dictation, `may_play` 0) kept in Lua; a step while paused/held stays pending (`moved`) until resume
- a bundle plays in one `play_cmd` process, the WAV cut in Lua at the chunk's offset (`-ss` only for other formats: [traps](../pitfalls.md)); a 100 ms ticker maps elapsed time to the chunk: crossing into the next one is a core `boundary`, else sentence highlight
    - next bundle (or the next message's first) is fetched while one plays; with no pre-rendered bundle the core decides the requests (`pace_first`, `pace_batch`): the chunk waited for alone, the second chunk of a message alone (the first is split short, about 5 s of sound), then up to 12 chunks and 900 characters (local speech 3 chunks)
- message end calls `mark(id)`, which marks it and earlier unread messages read (forward only)
- `autoplay`: unread messages of others, queued once per message id; ignored while dictating
- position and next target are the voice core's (`nav.lua`, core `nav.rs`): the player reports a chunk started (`S`), heard to its end (`E`), its progress (`P`), paused (`Z`), the reading ran out (`Q`) or stopped (`H`); skips, "previous/latest message", restart, resume and autoplay ask the core (`conversation.lua` `carry_out` plays its answer). Quick presses within the core's 350 ms debounce move the target only; the last one plays
- speed: `atempo` filters (two chained above 2.0) passed with `-ss`; elapsed time scales by speed; changing it restarts the chunk
- follow: when `run.following`, a chunk's end moves the cursor there, and a load moves it to the new position; a `CursorMoved` not caused by the player turns it off
- keys: one table in `conversation.open`; voice actions sit on insert/change keys (`i o O a A s S c p r x I`) that do nothing in the read-only buffer, rare ones on `gv` + letter; `tests/run.lua` feeds the real keys; compose buffers only get `<C-g>` (normal), `<C-c>`, and `<CR>`/`<Esc>` while recording
- status line: winbar of conversation windows from `status_line`
- in voice control every switch says the agent's name, nothing else, at the open, before anything is loaded; the waiting sound plays while a thread is fetched for the first time (`conversation.open`, `start_waiting`)
- `after_reading` runs `conversation.switch_to` once the queue ends; `stop` cancels it

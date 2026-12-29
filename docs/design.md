# Design

(authored by agents unless marked 🧑)

🧑 request: "Yes have an agent build a Zulip nvim integration"

before you change something: [traps that no test catches](pitfalls.md)

modules in `lua/zulip/`
- `config`: option table; `setup` overrides it in place
- `api`: async calls to the Zulip REST API through `curl`
    - `on_done(err, result)` on the main loop; errors are returned, not thrown
    - `connect`: reads `zuliprc`, then `GET /users/me` for the account's user id; runs once
    - key reaches `curl` as a `-K -` config on standard input
        - why: command arguments are visible to other users of the machine
    - Zulip answers errors as JSON `result = "error"`; `msg` becomes `err`, `code` the fourth value
    - every call waits for a slot of the core's call cap: at most 60 starts a minute (the key's 200 shared with the web page's 100 and the relay's 20)
        - a `RATE_LIMIT_HIT` (another user of the key) pauses all calls for 10 s
    - returns a job; `kill` stops it whether it waits for a slot or runs
- `core`: the voice core, Rust state machines shared with the voice web app, loaded through LuaJIT FFI
    - 🧑 "Keep the core in agent manager. And. Produce public. Binarys releases through GitHub actions. And then. The Zulip plugin would just. Download that binary."
    - source `zulip-voice/core` in SichangHe/agent_manager; Verus proves each machine's rules, seeded simulations test them under faults; `src/ffi.rs` documents the C functions
    - `build.lua` (lazy.nvim runs it on install and update) and first use download release `voice-core-abi<ABI>` of this repository (copied by hand from agent_manager, which builds it: `gh release upload`) for this OS and CPU into `stdpath("data")/zulip/`
        - `ABI` in `core.lua` must equal `ABI` in `src/ffi.rs`; a signature change bumps both, so an older plugin keeps its release
    - one clock for every call: `vim.uv.now()`
- `events`: owns one queue while the sidebar is visible
    - 🧑 "Can it be push-based"
    - `POST /register` subscribes to `message` and `update_message_flags` before fetching the initial snapshot
    - the core's `conn` decides; this module runs the requests and feeds back outcomes
        - one request at a time; polls ask from the queue's latest event id, which never goes back
        - after registering, one `dont_block` poll; then long polls
        - failures keep the queue and retry the poll with backoff (0.5 s doubling, at most 8 s); the first failure of an outage is reported once
        - `BAD_EVENT_QUEUE_ID`: register a new queue silently, then refresh (the old one is gone, nothing to release)
        - `RATE_LIMIT_HIT`: wait 10 s, not counted as a failure
        - a poll running over 70 s is killed and retried (3 s tick)
    - curl timeout: the server's advertised long-poll timeout plus 10 s, else 100 s
    - stop cancels the poll and timers, releases the queue, ignores old callbacks
        - a registration completed after stop releases its newly created queue
    - [Zulip register API](https://zulip.com/api/register-queue): "This endpoint returns a `queue_id` and a `last_event_id`; these can be used in subsequent calls to the \"events\" endpoint to request events from the Zulip server using long-polling."
- `sidebar`: owns the conversation list and its buffer
    - one `GET /messages` for the newest `n_recent` messages, grouped by `conversations`
        - snapshot after registration or relevant events gives list, order and unread counts without maintaining a second message cache
        - unread: message without the `read` flag, not sent by the account itself
    - conversation: channel topic `{ stream_id, topic }` or direct message `{ user_ids }`
        - `key`: `STREAM_ID/TOPIC` with the topic in lower case, or sorted user ids joined by `,`; unique, so buffer names start with it
    - `refreshing` serializes snapshots; `pending` retains events arriving during a snapshot for another refresh
    - failed snapshots retry; generation checks ignore replies from before sidebar close
    - each refresh calls `conversation.reload_changed`
    - hiding or wiping the buffer, or exiting Neovim, stops event delivery
- `conversation`: message and compose buffers, sending; see [conversation](design/conversation.md)
- `update`, `reload`: the plugin updates itself while it runs; see [updates](design/updates.md)
- `viz`: previews under upload links via snacks.nvim image placements
    - `uploads`: matches `/user_uploads/...` links, relative or with the server address
    - downloads once into `stdpath("cache")/zulip`; PDFs become `FILE.png`, first page by `pdftoppm`, skipped without it
    - `toggle` (`gvp`) flips `config.previews` and redraws every conversation buffer; off means placements cleared
- `voice`: speech through the voice service, agent switching; see [voice](voice.md)

tests: [tests](tests.md)

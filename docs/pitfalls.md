# Traps

(authored by agents unless marked 🧑)

problems that came up before and that no test catches; read the part you are about to touch. Faults with a test, also of the plugin: [bugs of the voice apps](https://github.com/SichangHe/agent_manager/blob/main/zulip-voice/core/BUGS.md); the web app, relay and core: [their traps](https://github.com/SichangHe/agent_manager/blob/main/zulip-voice/pitfalls.md)

before you push: every open Neovim takes `main` within minutes
- the updater looks at the newest commit only, and wants at least 1 check on it, all green
    - a `[skip ci]` commit on top holds back the tested commits below it: push it only after they are installed
    - each push starts the wait for CI (about 11 minutes) again: few pushes
- CI runs on Linux only: 4fe613b, the plugin did not load on a Mac, as `shasum -a 256` lost its argument there
    - changed shell commands, `ps`, FFI or sound: run them on a Mac first
- CI uses the published voice core: a new core can turn `main` red without a change here (a2f573d), and no update goes out
    - red without a reason: look for a newer core first; let scenarios compare texts, not count sounds
- recordings of the user: a change of the recorder or of how long they are kept can delete them for good; ask the user first

before you change the voice core's functions
- LuaJIT ignores a second `ffi.cdef` of a function with another signature, without an error: after an update in place the old signature stays (tried Dec 29)
    - a new function may stay undeclared too, when the new core was loaded before the plugin commit that declares it (read in `core_refresh`, not tried): call it only behind `pcall`, with the old one as fallback
    - a changed signature gets a new function name; a new `ABI` number alone does not help a Neovim that is running

before you start a process or read its output
- a child outlives a crashed Neovim, and the microphone stays on: start long-running ones through `voice.spawn` or `guard.wrap`
- `wstt` finishes a take on SIGINT only; SIGTERM loses it. The fake `wstt` treats both alike, so tests stay green
- libraries inside an engine print to its standard output too ("Using cached model at: ..."): accept only lines of the expected form (`local_tts`)
- `ffplay -ss` on a piped WAV stops after under 1 s and exits with 0: cut the WAV in Lua (`player.lua`), `-ss` only for other formats
- `vim.fn.writefile` waits for the disk: pass `"S"` for anything written on the way to a sound or a redraw

before you write a test or a comment
- text of the user is private and this repository is public: test texts are made up, never taken from logs or recordings; quote only what is about this plugin
    - Dec 29: dictated research had to be removed from tests

before you change sending or saved files
- a message sent through the Zulip API is unread for its own sender: set `read_by_sender = true` on every new way of sending
- a new format of a saved file gets a new file name: older Neovims still run and write the old one without a lock (59ab9d6)
- a saved setting beats a new default: list the old default in `state.apply`, and change the web app's default too

before you change recording
- a tone of ours at the start of a piece makes the service's speech detector drop the whole piece: samples are zeroed while a tone sounds (`feed_frame`)

before you blame the plugin
- `wstt` and `wtts` are installed apart from it: look at their versions first; an old one keeps running after an install (`wstt quit`)
- "start words got slow" can be a missed detection: look in the log whether the spotter fired
- 1 test run by hand uses the cached core, which may be old: `XDG_DATA_HOME=$(mktemp -d)`, as `tests/all.sh` does
- a new fake server in Python can take over 5 s to start on macOS, which looks up its own name: replace `socket.getfqdn`, as in `fake_zulip.py`
- a recording or screenshot for the public: check every frame and transcript, as a misheard word can become a private name

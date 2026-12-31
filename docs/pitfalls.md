# Traps

(authored by agents unless marked 🧑)

problems that came up before and that no test or check catches; read the part you are about to touch. `tests/source_rules.lua` keeps out others: its messages say why. Faults with a test, also of the plugin: [bugs of the voice apps](https://github.com/SichangHe/agent_manager/blob/main/zulip-voice/core/BUGS.md); the web app, relay and core: [their traps](https://github.com/SichangHe/agent_manager/blob/main/zulip-voice/pitfalls.md)

before you push: every open Neovim takes `main` within minutes
- the updater looks at the newest commit only, and wants at least 1 check on it, all green
    - a `[skip ci]` commit on top holds back the tested commits below it: push it only after they are installed
    - each push starts the wait for CI (about 11 minutes) again: few pushes
- GitHub's Mac has no microphone, no real `wstt` and no speakers: run a change of recording or sound on a Mac first
- CI uses the published voice core: a new core can turn `main` red without a change here (a2f573d), and no update goes out
    - red without a reason: look for a newer core first; let scenarios compare texts, not count sounds
- recordings of the user: a change of the recorder or of how long they are kept can delete them for good; ask the user first

before you change the voice core's functions
- LuaJIT ignores a second `ffi.cdef` of a function with another signature, without an error: after an update in place the old signature stays (tried)
    - a new function may stay undeclared too, when the new core was loaded before the plugin commit that declares it (read in `core_refresh`, not tried): call it only behind `pcall`, with the old one as fallback
    - so a changed signature gets a new function name (checked against `tests/ffi_signatures.txt`); a new `ABI` number alone does not help a Neovim that is running

before you start a process or read its output
- libraries inside an engine print to its standard output too ("Using cached model at: ..."): accept only lines of the expected form (`local_tts`)
- `ffplay` cannot fade when stopped, and feeding it bit by bit from Neovim would leave gaps whenever Neovim is busy: hence `wtts --play`
- a player process that lives says nothing about sound: while the output device changes (AirPods), macOS may start no sound for many seconds. `wtts --play` goes on from where it was and prints `late N` (ms); any player that runs 3 s past the end of its sound is ended and its chunks are read again, once (`hung` in `lua/zulip/player.lua`, `tests/player_hangs.lua`)
- a signal to a program that `sh` is just starting can be lost, in the child before `exec` or in `sh` before `wait`: repeat it until the program is gone (`fading_player.lua`; `tests/fading_player.lua` stops at every moment of the start)
- `ffplay -ss` on a piped WAV stops after under 1 s and exits with 0: cut the WAV in Lua (`player.lua`), `-ss` only for other formats

before you write a test or a comment
- text of the user is private and this repository is public: test texts are made up, never taken from logs or recordings; comments and docs say in plain words what must work, without quoting the user, dates or devices. The check finds only account folders and dated quotes

before you change sending or saved files
- a new format of a saved file gets a new file name: older Neovims still run and write the old one without a lock (59ab9d6)
- files saved before Dec 2026 hold every setting, also those at the default: until those are gone, a new default needs the old one listed in `state.apply`

before you change recording
- a tone of ours at the start of a piece makes the service's speech detector drop the whole piece: samples are zeroed while a tone sounds (`feed_frame`)

before you blame the plugin
- `wstt` and `wtts` are installed apart from it: look at their versions first; an old one keeps running after an install (`wstt quit`)
- "start words got slow" can be a missed detection: look in the log whether the spotter fired
- 1 test run by hand uses the cached core, which may be old: `XDG_DATA_HOME=$(mktemp -d)`, as `tests/all.sh` does
- a new fake server in Python can take over 5 s to start on macOS, which looks up its own name: replace `socket.getfqdn`, as in `fake_zulip.py`
- a recording or screenshot for the public: check every frame and transcript, as a misheard word can become a private name

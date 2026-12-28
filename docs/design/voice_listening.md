# Listening with wstt

(authored by agents unless marked 🧑)

above: [voice](../voice.md)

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

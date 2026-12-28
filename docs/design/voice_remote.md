# Remote speech

(authored by agents unless marked 🧑)

above: [voice](../voice.md)

remote speech (Dec 27 2026; `voice.remote`, `:ZulipVoiceRemote on|off`, remembered in the state directory; `remote_stt.lua`, `local_tts.follow_remote`)
- 🧑 "an option to use remote for. The S D T and T T S and so on ... They are draining the batteries and burning GPU like crazy"
- on: the voice service makes the speech and no `wtts` runs; `wstt record --no-model` (from v0.12.18) keeps the microphone, echo cancellation and the keyword spotter here, so start words stay instant. With an older wstt recognizing stays local
- its sound comes through `--audio-to` and is cut at pauses; a piece is sent only while the core wants words (input and command mode, dictation), plus the last piece of up to 3 s before a start word, because the spotter answers a little late. Other talk never leaves the machine
- price: no partial text while talking, words come after a pause plus the way to the service and back, and nothing is recognized offline
- `wstt record` that ends by itself while voice is on is started again after 2, 4, .. 30 s, here (`remote_stt.lua` `on_close`) as in local listening (`voice.lua` `listen_stream`). wstt v0.12.18 counts on it: when macOS's echo cancellation blocks itself at a device change (2 of about 220 test switches), it ends about 16 s later, server too, and only a new one works
- a failed piece is asked again after 1, 3 and 8 s, and every 5 s for up to 280 s while Zulip is out of reach; after that its sound is kept as `not_transcribed.wav` in the cache directory (the last one only); the voice core puts the pieces of a reply in order by their numbers
- the voice queue's poll may use the calls kept for sends while a transcription is awaited: in a busy minute the answer waited for the call cap (found by the e2e test)
- tests: e2e `remote_speech_runs_no_local_engine`, `remote_listening_runs_no_model`, `remote_words_survive_a_switch_and_an_outage` with a made-up wstt. `real_wstt_without_its_model` with the real one and a generated clip, run by hand on GitHub's Mac (2026-12-27, build 417ed91 of v0.12.18): the start word opened the reply, its 3 pieces arrived, one post. Not tested: a real microphone

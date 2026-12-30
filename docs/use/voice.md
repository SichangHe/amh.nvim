# Voice

(authored by agents unless marked 🧑)

a piece: a sentence or a few, the unit in which a message is spoken

setup
- `ffmpeg` and `ffplay` (macOS: `brew install ffmpeg`); on Linux the microphone is read through PulseAudio
- macOS: allow your terminal to use the microphone in System Settings, Privacy & Security
- speech is made and recognized by one of these
    - on this machine: `wtts` ([works-tts](https://github.com/SichangHe/works-tts)) and `wstt` ([works-stt](https://github.com/SichangHe/works-stt)), used by default when they are on the `PATH`
        - `wtts` from v0.4.14 also plays the sounds: one that is stopped fades out, where `ffplay` cuts it with a click (normal speed only)
    - by agent_manager's voice service, through the private channel `voice-relay`
        - the `zuliprc` must be of the account that the service serves
    - `:ZulipVoiceRemote on|off` uses the service although the local programs are there, to save battery
        - only the 4 control words (see hands-free) are then recognized here
- `:ZulipVoiceCheck`, or `gvc`, tests the player, the microphone and the service
- use headphones: the volume is not lowered while you speak, so the microphone can hear the speaker
- Neovim on another machine: `voice.via = { "ssh", "-p", "2222", "localhost" }` runs the audio commands on your laptop
    - with `RemoteForward 2222 localhost:22` in the laptop's SSH config

reading aloud
- opening a conversation reads its unread messages, oldest first
    - `:ZulipAutoplay on|off`, or `gva`, changes that
- keys in a conversation
    - `i` play from the cursor, pause or resume; `r` read this message from its start; `x` or `<C-c>` stop
    - `o` next piece, `O` previous piece, `a` next message
    - `A` the beginning of this message; in its first piece, the message before
    - `s` `S` faster and slower, 0.5 to 3.0
    - `I` keep the piece being read in view
    - `t` search the conversations and open one; `gvT` back to the one before; `gvn` next one with unread messages

dictating
- `p` in a conversation opens a reply and starts recording; `<C-g>` in a reply starts and stops it
- the text appears while you talk with `wstt` on this machine, else after each pause
- with a recent `wstt`, what you say around a pause is heard again as one, so a pause leaves fewer wrong full stops; the last words come up to about 0.4 s later
    - `voice.join = false` turns that off
- `<CR>` stops, waits for the last words and sends; `<Esc>` in normal mode cancels

hands-free
- `c` in a conversation turns it on and off; the microphone then stays open
- 4 words control it, and are found by their sound

| word | option | what it does |
|---|---|---|
| attention | `voice.start_word` | pauses reading and starts a reply |
| tomato | `voice.end_word` | sends the reply; reading goes on |
| potato | `voice.cancel_word` | discards the reply |
| tornado | `voice.command_word` | what follows is a command |

- 20 s of silence also send a reply (`voice.long_silence_s`); 8 s after "attention" with nothing said, reading goes on (`voice.empty_s`)
- commands, e.g. "tornado, skip backward three"
    - reading: `play`, `stop`, `next`, `back`, `previous message`, `restart`, `again`, `autoplay on`, `autoplay off`
    - conversations: `switch to NAME`, `next agent`, `switch back`
        - several match: say "first", "second" or "third"
    - `restore`: open the reply again that you cancelled last
    - `send log`
- commands are repeated aloud before they run (`voice.say_commands`)

language and microphone
- `:ZulipVoiceLanguage en|zh|auto`: the language you speak, English by default
- `:ZulipVoiceDevice NAME`: choose the microphone; by default the first real one that gives a signal
    - macOS: without a name, or with `gvm`, it lists them

settings you change while using it are remembered in `stdpath("state")/zulip_voice.json`
- options passed to `setup` win over them

when something goes wrong
- `:ZulipVoiceLog`, or `gvL`, sends the plugin's log to the voice service's channel
- `:ZulipVoiceRecent on` keeps a recording of the last minutes of the microphone on this machine, at least 5 minutes, a few MB
    - only while voice control or dictation has the microphone open
    - `:ZulipVoiceLog` then uploads it too; `:ZulipVoiceRecent` lists and plays it
- `:ZulipVoiceCore` goes back to an earlier version of the downloaded library
- a guide for your coding agent: [voice-doctor](https://github.com/SichangHe/agent_manager/blob/main/zulip-voice/skills/voice-doctor/SKILL.md)

# amh.nvim

(authored by agents unless marked 🧑)

Read, hear and answer your [Zulip](https://zulip.com) conversations in Neovim. It is made for people who work with many coding agents that report in Zulip, each agent in its own Zulip topic. AMH (agent_manager), a program that runs such agents, sets that up; it is not public at the moment. Reading and replying work with any Zulip account. Its name was nvim_zulip until December 2026; its commands still begin with `:Zulip`.

[![One-minute demo without sound: open an agent's conversation, answer it, then switch and answer by voice](https://github.com/SichangHe/amh.nvim/releases/download/demo/amh-nvim.gif)](https://github.com/SichangHe/amh.nvim/releases/download/demo/amh-nvim.mp4)

- a sidebar lists your conversations with their unread counts
- each conversation is a Markdown buffer; you write replies in a normal buffer
- new messages can be read aloud, and you can dictate replies or do everything by voice (optional, see [Voice](#voice))

## Install

You need Neovim 0.11 or newer, `curl` and `git`, on macOS or on Linux x86-64.

1. In Zulip, open Settings, Account & privacy, API key, and choose "Download zuliprc". Save the file as `~/.zuliprc` and make it readable only by you: `chmod 600 ~/.zuliprc`
2. Add the plugin, here with [lazy.nvim](https://github.com/folke/lazy.nvim). This line leaves reading aloud off; it is on by default:

```lua
{ "SichangHe/amh.nvim", opts = { voice = { autoplay = false } } }
```

Two things to know before you install:

- the plugin downloads a prebuilt library from [this repository's releases](https://github.com/SichangHe/amh.nvim/releases)
- it updates itself while Neovim runs: every minute it asks GitHub for a newer version that passed its tests; `opts = { voice = { autoplay = false }, update = { auto = false } }` turns that off

## First steps

1. `<leader>oz` or `:Zulip` shows the sidebar
2. `<CR>` on a conversation opens it
3. `<CR>` in the conversation opens a buffer for your reply
4. `<CR>` in normal mode sends the reply

`q` in the sidebar hides it. `:checkhealth zulip` tells you what is missing.

To remove the plugin, delete its line, the folder `zulip` in `:echo stdpath("data")`, everything that begins with `zulip` in `:echo stdpath("state")`, and `~/.zuliprc`, which holds your key.

## Voice

To have new messages read aloud, use `opts = {}`. Voice needs `ffmpeg` (on Linux also PulseAudio, or PipeWire in its place), and something that makes and recognizes speech:

- on a Mac: [works-tts](https://github.com/SichangHe/works-tts) and [works-stt](https://github.com/SichangHe/works-stt), used by themselves once installed
- else, such as on Linux: the voice service of agent_manager, a program you run yourself on another machine; the plugin talks to it through a private Zulip channel. It is not public at the moment, so for now you can set up voice only on a Mac; reading and replying work everywhere

`:ZulipVoiceCheck` tells you what works. The rest is in [the voice guide](docs/use/voice.md).

## Documentation

- using it
    - [keys and commands](docs/use/keys.md)
    - [voice](docs/use/voice.md)
    - [all options with their defaults](lua/zulip/config.lua)
- working on it
    - [design](docs/design.md), [voice design](docs/voice.md), [updating while running](docs/design/updates.md)
    - [traps](docs/pitfalls.md), [tests](docs/tests.md), [end-to-end tests](docs/e2e.md)
    - [CPU, memory, disk and network use](resource_usage.md)

## Limits

- the sidebar shows only conversations among your newest 500 messages (`n_recent`), a conversation only its newest 100 (`n_shown`); a channel named `AMH` shows all its topics
- you cannot start a new topic or direct message, edit messages or add reactions
- muted channels are not listed

## License

[Universal Permissive License 1.0](LICENSE)

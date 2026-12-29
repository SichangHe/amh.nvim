# Keys and commands

(authored by agents unless marked 🧑)

AMH: the program that runs the agents, [agent_manager](https://github.com/SichangHe/agent_manager); its `amh` command names each agent's task, and the task's topic in the channel `AMH` has the same name

everywhere
- `<leader>oz`, `:Zulip`: show or hide the sidebar
    - the first time after Neovim starts, it also opens the conversation shown last
- `:ZulipSwitch [NAME]`: search the conversations and open one
- `:ZulipUpdate`: update the plugin now, only to a version whose tests passed

sidebar
- a conversation is a channel topic (`channel > topic`) or a direct message (the other people's names)
- the number before it counts its unread messages; your own never count
- `<CR>` open, `r` refresh, `q` hide
- `o` show or hide the retired conversations
    - retired: AMH closed its agent
    - hidden only when nothing in them is unread

conversation
- `<CR>` write a reply
    - in visual mode: quote the selection in it
- `R` reload; new messages also appear by themselves, without moving the cursor
- `gf` on a task name such as `[some_task]` or `some_task.md`: open the topic of that name
- `gx` open the upload on this line, else the link
    - an upload goes to a `viz` command when there is one, else to the system's opener
- images and the first page of PDFs show under their link
    - needs [snacks.nvim](https://github.com/folke/snacks.nvim) images, a terminal that can show them, e.g. Kitty, and `pdftoppm` for PDFs
    - `gvp` shows or hides them; option `previews = false` turns them off
- a `new messages` line shows where the unread ones start
- a message is marked read once the cursor passes its last line, or once it was read aloud
- more keys, for voice: [voice](voice.md)

reply
- `<CR>` in normal mode, or `:w`: send
- `:ZulipUpload PATH`: upload a file and insert its link
- offline: the reply waits in a file under `stdpath("state")` and is sent once the server answers again
    - `:ZulipRecover` opens replies left by old versions of the plugin, as drafts
        - check in Zulip that they were not sent before you send them

urgent messages
- a new message in the channel `urgent` shows a desktop notification (Linux: needs `notify-send`), also while the sidebar is hidden
- options: `notify = { enabled, channels }`

agents run by AMH
- `:ZulipKeywords [en|zh]` lists the words that control an agent when a message starts with them, e.g. to interrupt or replace it
    - `<CR>` on one starts a reply with it
    - needs the `amh` command on this machine
- a message from someone else with a line `[switch: TASK]` opens that task's conversation once it was read aloud

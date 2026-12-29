# Conversations

(authored by agents unless marked 🧑)

above: [design](../design.md)
- `conversation`: message buffer and compose buffer per conversation key
    - `load`: `GET /messages` narrowed by `channel` + `topic` or `dm`, `apply_markdown = false` so content is the Markdown as written
        - serialize loads per buffer and coalesce concurrent requests; a failed load retries after `refresh_ms` only if the buffer is still displayed
        - `M.shown[buf]`: each message's heading and last text row (`spans`) and the unread IDs
        - `mark_seen` on `CursorMoved`: `POST /messages/flags` adds `read` to each unread message whose last row the cursor moved below, unless `mark_read = false`
        - reload keeps each window's view: cursor and top line stay on the same message at the same offset; the first load goes to the marker or the end
        - new-messages marker: a line above the first message without the `read` flag
            - `b:zulip_new_id` keeps that message across reloads, because marking read clears the flags; a later unread batch moves it
            - a cursor on the last line moves to the marker when the load found unread messages, else to the new last line
        - narrow operators `channel` and `dm` need Zulip server 9+
    - `reload_changed`: reloads a displayed buffer when `b:zulip_newest_id` differs from the list's `newest_id`
    - `goto_tag` (`gf`): `tag` takes `NAME` from `[NAME]`, `NAME.md` or a bare word; opens the sidebar row whose topic equals it ignoring case, in the current window; no match runs the built-in `gf`
        - 🧑 "should work, regardless. Of whether there is exists messages from that agent"
        - the list has the newest `n_recent` messages' topics, then every other AMH topic of a task that is not closed (`GET /users/me/ID/topics`, at most once a minute); amh opens a topic for each agent
        - a name not listed: the topics are fetched anew once (`sidebar.find_or_fetch`; also for `[switch: ]` lines and `:ZulipSwitch NAME`)
    - `compose`: one `acwrite` buffer; `BufWriteCmd` sends, so `:w` works
    - `send`: `POST /messages`, `type` `stream` or `direct`; then deletes the compose buffer and reloads
        - each message moves through the core's `outbox` machine: after a post with no answer it is looked for among the conversation's 50 newest messages (own, same text, sent since) before any new post, so it is not posted twice, unless the server accepts the first one only after that look
        - no answer: the message moves to a file of the account, `stdpath("state")/zulip_outbox3-*.txt` (`outbox_store`), with its machine state and is retried every 15 s and when the server answers again; a message failing only for lack of a connection is never dropped
        - refused by the server: the compose buffer stays with the error; a queued one is dropped with the error
        - a library that cannot be loaded is reported; the compose buffer stays
    - `render` prepends the server address to links starting `](/`, so Neovim can open them

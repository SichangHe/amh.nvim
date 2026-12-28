# Tests

(authored by agents unless marked 🧑)

- all that CI runs: `tests/all.sh`
- offline: `env -u ZULIPRC nvim -l tests/run.lua` (rendering, cursor, marking read), `nvim -l tests/events.lua` (events, reconnects)
- against a live server, with your account
    - `ZULIPRC=path nvim -l tests/run.lua` sends one direct message from the account to itself
    - `ZULIPRC=path nvim -l tests/voice.lua` needs the voice service
- the whole plugin against a made-up server: [end-to-end tests](e2e.md)

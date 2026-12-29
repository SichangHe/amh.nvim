# Tests

(authored by agents unless marked 🧑)

- all that CI runs: `tests/all.sh`
- offline: `env -u ZULIPRC nvim -l tests/run.lua` (rendering, cursor, marking read), `nvim -l tests/events.lua` (events, reconnects)
- against a live server, with your account
    - `ZULIPRC=path nvim -l tests/run.lua` sends one direct message from the account to itself
    - `ZULIPRC=path nvim -l tests/voice.lua` needs the voice service
- the README's demo video plays in the same made-up world: `tests/demo/record.sh OUT_DIR` records it, then `gh release upload demo --clobber` with the GIF and the MP4
- the whole plugin against a made-up server: [end-to-end tests](e2e.md)

releasing: first read [the traps](pitfalls.md). `main` installs itself on the human's computer once the `test` workflow is green, so push an exact commit (`git push origin SHA:refs/heads/main`), never `HEAD` from a waiting job, and keep unapproved work in a worktree

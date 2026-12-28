# Hands-free voice control

(authored by agents unless marked 🧑)

above: [voice](../voice.md)

`lua/zulip/handsfree.lua`: voice control, ported from the web client (`v2/app.mjs` voice-control section)
- `voice.listen` runs the recorder with `on_text` instead of a buffer; the same level tracking and pause cuts, 1.2 s preroll ring
- `heard`: no reply open: `after_start_word` (fuzzy, aliases) opens one, else the piece is ignored
    - open: pauses `player`, ready earcon, reads `next`/`back` as skips, else types the rest into the compose buffer
    - each piece appends; `strip_end_word` found: send after 1 s of quiet, else after `long_silence_s`; empty: close after `empty_s`
    - send writes the compose buffer, done earcon, resumes the player if the reply paused it
- `voice.earcon`: tones played through `play_cmd`; frames count as silence while it sounds (`mute_until_ms`)
- reading: a pause tells the core (`Z`); a chunk's audio starts where the core says (`nav.seek`: where that very chunk was paused, else its start); skipping forward marks the left message read; `play` from the cursor marks earlier messages read

`lua/zulip/switch.lua`: `matches` ranks threads by squashed name (exact, prefix, substring, edit distance); `run` opens or asks via `vim.ui.select`; handsfree `switch_to` uses it and keeps `choice` for "first/second/third"
    - dictation diagnostics: log lists playback state at start, capture stats (mean, max, floor, clipped samples); the last 2 min of raw audio is saved to `stdpath("cache")/zulip/last_dictation.wav`; `hold` kills every player process

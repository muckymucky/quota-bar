# Quota Bar

Native macOS menu bar app showing remaining AI quota for Claude, Codex, Gemini (`agy`), and DeepSeek balance.

The menu bar text rotates through Claude, Codex and Gemini without stopping, in MonoLisa if it is installed. Each percentage is green from 25% left, amber below 25% and red below 10%. Each agent shows its 5-hour (`5h`) and weekly (`wk`) windows, with the time until each resets after `↻`. With Reduce Motion on, the text stays still at full width.

## Build & Test

```sh
./build.sh test      # compile and run Core unit tests
./build.sh           # build build/QuotaBar.app
./build.sh install   # build, quit running copy, install to ~/Applications/QuotaBar.app
```

## CLI Modes

```sh
build/QuotaBar.app/Contents/MacOS/QuotaBar --dump
build/QuotaBar.app/Contents/MacOS/QuotaBar --snapshot build/snap
build/QuotaBar.app/Contents/MacOS/QuotaBar --enable-login-item
```

## Tokens

Each window shows the tokens used since it opened, counted from the logs on this Mac: `~/.claude/projects`, `~/.codex/sessions` and `archived_sessions`, and `~/.gemini/antigravity-cli/conversations`. The total includes cached input; hover for the split. Use on other devices isn't counted. `--dump` prints the total as the last column.

## Sources

- **Claude**: `~/.local/bin/claude -p /usage` (converted from % used to % left)
- **Codex**: `/opt/homebrew/bin/codex app-server` (`account/rateLimits/read`)
- **Gemini**: `~/.local/bin/agy usage` (`Gemini Models` rows only)
- **DeepSeek**: `https://api.deepseek.com/user/balance` using `.env.API_KEY` from `~/.deepcode/settings.json`

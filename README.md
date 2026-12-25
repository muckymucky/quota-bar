# Quota Bar

Native macOS menu bar app showing remaining AI quota for Claude, Codex, Gemini (`agy`), and DeepSeek balance.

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

## Sources

- **Claude**: `~/.local/bin/claude -p /usage` (converted from % used to % left)
- **Codex**: `/opt/homebrew/bin/codex app-server` (`account/rateLimits/read`)
- **Gemini**: `~/.local/bin/agy usage` (`Gemini Models` rows only)
- **DeepSeek**: `https://api.deepseek.com/user/balance` using `.env.API_KEY` from `~/.deepcode/settings.json`

# Quota Bar

See how much Claude, Codex and Gemini quota you have left, scrolling through your Mac's menu bar.

<img src="docs/menu-bar.gif" width="294" alt="Menu bar text scrolling through Claude, Codex and Gemini with coloured percentages and reset times">

Each agent shows its 5-hour limit and then its weekly one, each followed by the time until it resets. Green means 25% or more left, amber is under 25%, and red is under 10%.

Click it for the full picture:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/dropdown-dark.png">
  <img src="docs/dropdown-light.png" width="300" alt="Dropdown with a bar, tokens used and reset time for each limit, and the DeepSeek balance">
</picture>

## Install

You need macOS 15 or later and Apple's command line tools (`xcode-select --install`), version 16 or later. There is nothing else to download.

```sh
git clone https://github.com/muckymucky/quota-bar.git
cd quota-bar
./build.sh install
open ~/Applications/QuotaBar.app
```

Click the gear in the dropdown for the settings, and tick **Start at login** there to keep it running.

## Change how it looks

The gear also has the styles.

**Menu bar:** Text is the scrolling line above, and **Menu bar width** sets how much of it shows at once (Static shows all of it without scrolling). Stacked and Bars put the 5-hour limit above the weekly one and take less room. Pick a narrower one if macOS hides Quota Bar because the menu bar is full.

<img src="docs/menu-bar-stacked.png" width="355" alt="Stacked style: two small rows of percentage and time left beside each name">

<img src="docs/menu-bar-bars.png" width="253" alt="Bars style: two small bars beside each name">

**Dropdown:** Detailed is the one above. The others are Lines, Numbers and Rings, where token counts and exact reset times move to a tooltip.

<img src="docs/dropdown-lines.png" width="250" alt="Lines style: one line for each limit"> <img src="docs/dropdown-numbers.png" width="250" alt="Numbers style: large percentages side by side"> <img src="docs/dropdown-rings.png" width="250" alt="Rings style: the 5-hour limit around the weekly one">

In every style except Text and Detailed, amber means a limit won't last until it resets if you keep using it at the same rate, and red still means under 10%. The upright mark on a bar is where even use would have left you.

## Where the numbers come from

Quota Bar asks the tools you already have, so there is no separate login. It refreshes every 5 minutes.

| | Source | You need |
|---|---|---|
| **Claude** | `claude -p /usage` | Claude Code, signed in with a subscription |
| **Codex** | `codex app-server` | Codex CLI, signed in |
| **Gemini** | `agy usage` | Antigravity CLI, signed in |
| **DeepSeek** | DeepSeek's balance API | An API key in `~/.deepcode/settings.json`, under `env.API_KEY` |

A tool you don't have shows an error in the dropdown and is left out of the menu bar. The tools are looked for in `~/.local/bin`, Homebrew, `/usr/local/bin` and a few other usual places. If yours is somewhere else, link it into `~/.local/bin`.

**Tokens used** is counted from the logs on your Mac, including cached input, so use on other devices isn't in it. Hover over a count for the split.

## Good to know

- Quota Bar only contacts DeepSeek itself. The other tools contact their own services, and your logs stay on your Mac.
- The text uses [MonoLisa](https://www.monolisa.dev) if you have the Nerd Font version, and the system's monospaced font if not.
- With Reduce Motion on, the text stays still at full width.

## Commands

```sh
./build.sh          # build build/QuotaBar.app
./build.sh test     # run the tests
build/QuotaBar.app/Contents/MacOS/QuotaBar --dump            # print the current readings
build/QuotaBar.app/Contents/MacOS/QuotaBar --snapshot <dir>  # draw the dropdown from sample data
```

## Status

I made this for myself and share it as is. It reads output that these tools can change at any time, so an update may break it, and I don't promise support. Fork it and make it yours.

If you want more services and an app with regular updates, try [CodexBar](https://github.com/steipete/CodexBar).

## Licence

[MIT](LICENSE)

# Claude Pulse · macOS

A lightweight macOS menu bar monitor for your Claude subscription usage. Pure bash — no compilation, no Xcode, no Swift.

![License: MIT](https://img.shields.io/badge/license-MIT-green)
![Platform: macOS](https://img.shields.io/badge/platform-macOS-blue)
![Shell: Bash](https://img.shields.io/badge/shell-bash-orange)

---

<p align="center">
  <img src="docs/images/menu-bar.png" width="400" alt="Claude Pulse menu bar" />
</p>

## What It Does

Claude Pulse sits in your macOS menu bar and shows your Claude subscription utilization at a glance:

- **Session** — your current 5-hour session utilization with reset countdown
- **Weekly** — 7-day rolling usage across all models with reset countdown
- **Per-model limits** (e.g. Fable) — picked up automatically from the API, with reset countdown + local reset time
- **Plan badge** — shows your subscription tier (Free / Pro / Max 5x / Max 20x)
- **Color-coded** — green under 50%, then yellow / orange / red as usage climbs
- **Auto-refreshing** — updates every 5 minutes, with a 60-second API cache to stay respectful
- **Refresh Now** — click to force an immediate update from the dropdown

Click the `◉` icon in your menu bar for the full dropdown: one bar per limit, reset times, and your plan.

### Color Thresholds

| Utilization | Color | Hex |
|-------------|-------|-----|
| 0–49% | 🟢 Green | `#6ee7b7` |
| 50–74% | 🟡 Yellow | `#FF9800` |
| 75–89% | 🟠 Orange | `#FF5722` |
| 90–100% | 🔴 Red | `#F44336` |

Grey means the number is not current:

| Menu bar | Meaning |
|----------|---------|
| `◉ 42% ⚠` | The last refresh failed, or your login expired. This is the last known number |
| `◉ ?` | The session figure can't be read, or the session has reset since the last good refresh |
| `◉ ⚠` | Nothing to show yet. Open the dropdown for the reason |

## Why This Exists

I wanted to see my Claude usage without opening a browser. Existing solutions are well-built native Swift apps — but I wanted something simpler. No Xcode. No compilation. No Gatekeeper prompts on unsigned binaries. Just a shell script you can read top to bottom in five minutes.

This is the opposite end of the spectrum: a bash script of a few hundred lines that runs on [SwiftBar](https://swiftbar.app), uses `jq` for JSON parsing, and reads credentials from your existing Claude Code installation. If it breaks, you fix it in a text editor.

## Prerequisites

| Dependency | Why | How you get it |
|-----------|-----|--------|
| [Claude Code](https://code.claude.com/docs/en/setup) | Its login is what the plugin reads (stored in macOS Keychain) | Install it, run `claude` and sign in |
| [Homebrew](https://brew.sh) | Installs the two below, if you don't have them | Install it yourself |
| [SwiftBar](https://swiftbar.app) | Puts the plugin in the menu bar | The installer adds it |
| [jq](https://jqlang.org) | Reads the API's replies | The installer adds it (recent macOS already has it) |
| python3 | Reads reset times | Comes with Apple's command line tools: `xcode-select --install` |

> **Sign in to Claude Code first.** Without its login there is nothing to show.

## Install

```bash
git clone https://github.com/G-biggy/claude-pulse-mac.git
cd claude-pulse-mac
./install.sh
```

The installer installs SwiftBar and jq if they are missing, links the plugin into your SwiftBar plugins folder, and checks that there is a Claude Code login. It's safe to run again.

**Keep the folder.** SwiftBar runs the script from it, so moving or deleting it removes Pulse from the menu bar. If you move it, run `./install.sh` again.

If macOS asks whether to open SwiftBar, or whether `security` may read `Claude Code-credentials`, allow it. Then look for `◉` in your menu bar.

## Update

```bash
git pull
```

If you downloaded a zip instead, run `./install.sh` from the new folder.

## Uninstall

```bash
./uninstall.sh
```

Removes the link from SwiftBar and the cached usage numbers. It does not touch SwiftBar or your Claude Code login.

## How It Works

1. Reads your Claude Code OAuth token from macOS Keychain
2. Calls Anthropic’s usage API
3. Caches each good reply and reuses it for 60 seconds
4. Formats the data as a SwiftBar menu bar plugin
5. Auto-refreshes every 5 minutes
6. Never refreshes the token or writes to the Keychain. Claude Code owns its login; if the token has expired, the menu shows the last known numbers and asks you to open Claude Code
7. Marks old numbers as old: if a refresh fails, the menu bar turns grey with `⚠`, and a limit that has reset since shows `?`. After a rate limit it waits at least 10 minutes before asking again, longer if it keeps happening

The plugin never saves your token, and sends it nowhere except Anthropic’s API.

## API Details

Same as the [Android version](https://github.com/G-biggy/claude-pulse-android) — this script uses **undocumented** Anthropic endpoints:

**Usage data:**
```
GET https://api.anthropic.com/api/oauth/usage
Authorization: Bearer <access_token>
anthropic-beta: oauth-2025-04-20
```

> **These endpoints are undocumented and may change without notice.** If the API changes, the script will show an error state in the menu bar. Check this repo for updates.

## Configuration

Edit the top of `claude-pulse.5m.sh` to change:

| Variable | Default | What It Does |
|----------|---------|-------------|
| `CACHE_MAX_AGE` | `60` | Seconds a reply is reused before asking again |
| Filename `5m` suffix | `5m` | SwiftBar refresh interval (rename the link in your plugins folder to `1m`, `10m`, etc.; delete it by hand before reinstalling or uninstalling) |

## Project Structure

```
claude-pulse-mac/
├── claude-pulse.5m.sh   # The plugin script (this is the whole thing)
├── install.sh           # One-command installer
├── uninstall.sh         # Clean removal
├── tests/               # run.sh (plugin), install.sh (installer)
├── LICENSE              # MIT
└── README.md
```

## Security Notes

- The token is read from macOS Keychain (or from Claude Code’s own `~/.claude/.credentials.json` if it uses that) and the plugin keeps no copy
- The token is never transmitted anywhere except directly to Anthropic’s servers over HTTPS
- No analytics, no tracking, no telemetry — the script talks to one host: `api.anthropic.com`
- API responses are cached at `~/Library/Caches/claude-pulse/`, readable only by your account, and reused for 60 seconds

## Troubleshooting

### No ◉ in the menu bar

Pulse can be running while macOS hides it. Check these in order:

1. **SwiftBar is running.** Open it from Applications.
2. **macOS allows it in the menu bar** (macOS 26 and later). Go to System Settings > Menu Bar, find **Allow in the Menu Bar**, and switch SwiftBar on.
3. **It isn't behind the notch.** On a MacBook with a notch and a full menu bar, icons that don't fit are not shown. Quit a few menu bar apps, then hold Command and drag `◉` towards the clock.
4. **SwiftBar is looking in the right folder.** SwiftBar’s settings show its plugins folder, which should contain `claude-pulse.5m.sh`. If not, run `./install.sh` again.

### Signed out of Claude Code (v1.5 and earlier)

Versions up to v1.5 renewed Claude Code’s login themselves. To save it they deleted the Keychain entry and wrote a new one, so a failure could leave you signed out. Update to a newer version, which only reads the login. If you were signed out, run `claude` and sign in again.

### ◉ shows a warning

Open the dropdown: it says why. If it mentions credentials or an expired token, run `claude`. The token lasts a few hours and only Claude Code renews it; the next refresh picks up the new one.

### Rate limited

Pulse waits at least 10 minutes before asking again, longer if it keeps happening. **Refresh Now** respects the wait.

### Token scope error

Sign out and in again inside Claude Code: run `claude`, type `/logout`, then `/login`. This signs you out of Claude Code until you finish signing in.

## Acknowledgments

Companion project to [Claude Pulse · Android](https://github.com/G-biggy/claude-pulse-android).

Inspired by [Blimp-Labs/claude-usage-bar](https://github.com/Blimp-Labs/claude-usage-bar).

## Disclaimer

This project is not affiliated with, endorsed by, or officially supported by Anthropic. It uses undocumented API endpoints that may change at any time. Use at your own discretion.

## License

MIT — do whatever you want with it. See [LICENSE](LICENSE) for details.

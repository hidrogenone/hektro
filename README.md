<p align="center"><img src="design/logo/hektro-icon.svg" width="112" alt="Hektro icon"></p>

# Hektro

A native Mac board for your coding agents. Claude Code, Codex and plain zsh consoles run as cards on one large, zoomable board, so you can see which agent is working and which one is waiting for you.

<p align="center"><img src="docs/images/board.jpg" alt="Part of a Hektro board: Claude Code, Codex and zsh cards, one of them waiting for an approval"></p>

## What it does

- **Board**: real terminals as cards you can move, resize, zoom and arrange in a grid.
- **Status**: each card says Working, Ready or Needs you.
- **Resume**: quit and reopen; the layout comes back and Hektro offers to resume each conversation.
- **Teams and orchestrators**: start several agents together, link them and send them work.
- **Loops**: repeat a prompt on an interval or until a goal is met.
- **Handoff**: write a brief from one agent's conversation and place it in another console.
- **Claude accounts and usage**: run consoles on more than one Claude account and see each one's limits.
- **Themes, notes and a practice board** with pretend consoles.

Hektro is free. It has no account of its own, no paywall and no telemetry. Agents run on your Mac with your own Claude or ChatGPT sign-in.

## Requirements

- A Mac with Apple silicon, macOS 14 or later
- Claude Code or Codex, installed and signed in (zsh consoles work without them)
- To build: an Xcode with Swift 6.2 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen)

## Install

Download `Hektro.dmg` from the [latest release](https://github.com/hidrogenone/hektro/releases/latest), open it and drag Hektro into Applications. The release is signed with a Developer ID and notarized by Apple. It does not update itself yet: watch the repository's releases to hear about a new version.

## Build

```sh
brew install xcodegen
git clone https://github.com/hidrogenone/hektro.git
cd hektro
make app-build
open build/dd/Build/Products/Debug/Hektro.app
```

A build made this way is signed ad hoc, and its update feed is empty, so it never updates itself.

## Test

```sh
make kit-test        # the core package
make app-model-test  # app model checks, no window
make app-test        # UI tests: these move the real pointer
```

## Layout

| Path | Contents |
| --- | --- |
| `Packages/HidroVibeKit` | Core: terminals, status, launch, teams, loops, storage |
| `HidroVibe` | The SwiftUI and AppKit app |
| `Tests`, `HidroVibeUITests` | App model checks and UI tests |

`HidroVibe` is the project's original name and is still used inside the code.

## What Hektro reads and writes

- Its own data lives in `~/Library/Application Support/Hektro` (`Hektro-dev` for a Debug build).
- Settings are kept in macOS preferences. Data folders from Hektro's earlier names (`Hydrion`, `HidroVibe`) are renamed by a build with the release bundle id.
- Hooks are passed to Claude Code per console; Hektro reads your Claude settings files for the status line and does not edit them.
- Conversation files of Claude Code and Codex are read locally for resume, captions and handoffs. A handoff sends part of the conversation and a git summary to the agent you chose for Hektro's own tasks, Claude Code or Codex.
- Tokens of extra Claude accounts are kept in your login Keychain.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems as described in [SECURITY.md](SECURITY.md).

## Licence

Copyright © 2026 HIDROGENONE S.R.L. The code is under the [GNU General Public License v3.0](LICENSE). The Hektro name and logo are not covered by that licence: please give a modified version you distribute its own name and icon.

Hektro uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT) and [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT); their full licence texts are in [ThirdPartyLicenses.txt](HidroVibe/Resources/ThirdPartyLicenses.txt), which is also inside the app. Hektro is an independent project, not affiliated with Anthropic or OpenAI.

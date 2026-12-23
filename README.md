# Lock-In

Lock-In is a local macOS menu bar app for timing study sessions and reducing distractions. It includes a countdown timer, a stopwatch, and local study history.

## Features

- Timer presets from 30 minutes to 3 hours, plus custom durations from 1 to 720 minutes.
- Do Not Disturb integration through two Apple Shortcuts.
- A session-only clock-click blocker with configurable width. It targets a region of the menu bar and may also affect nearby icons.
- An on-demand panel and optional minute display in the menu bar. v1.5 reduces background polling and redraws. Battery savings have not been benchmarked.

## Install

Requires macOS 13 or newer and Apple Command Line Tools. Download the ZIP from [Releases](https://github.com/saini-girish/lock-in/releases), extract it, and run `bash Install.command` from the extracted folder. The installer builds and signs the app locally and places it in `~/Applications`.

Follow [the setup guide](README.txt) to configure the Shortcuts and Accessibility permission. Start sessions with Do Not Disturb off. Lock-In turns it off at the end of a session and does not restore a previous Focus mode.

# Athenal

[![CI](https://github.com/hemingtsai/Athenal/actions/workflows/ci.yml/badge.svg)](https://github.com/hemingtsai/Athenal/actions/workflows/ci.yml)

A native macOS terminal for local and remote sessions, built on
[libghostty](https://ghostty.org/).

Athenal organises terminal processes as **Workspaces**, **Screens**, and
**Sessions**. A Workspace is a local named grouping; each Screen is one split
layout inside that Workspace and contains one or more Session panes. A Session
pins its Runner at creation and can be shown in more than one pane. Closing a
view does not end its Session; closing a Screen ends every Session it shows.
Existing Sessions can be merged into another Screen in the same Workspace by
dragging their Sidebar row onto the Screen, or by choosing “Move to Current
Screen” from the Session context menu.
Remote sessions are plain SSH + tmux sessions, so no Athenal agent is installed
on the remote host.

## Status

Athenal 1.0 is available from
[GitHub Releases](https://github.com/hemingtsai/Athenal/releases/latest). The
repository is public from day one; a feature is considered complete only when
it is implemented, tested, documented, and passes the release gates.

- Minimum macOS: 26
- Architecture: Apple Silicon (arm64)
- Toolchain: Xcode 27 / Swift 6.4
- Terminal core and renderer: libghostty (GhosttyKit)
- Remote: system `ssh` + `tmux`
- Release: ad-hoc-signed DMG (notarisation, Homebrew and automated updates are out of scope)

## Design and architecture

The product and architecture decisions are recorded in
[docs/architecture.md](docs/architecture.md). The short version:

- A normal Dock GUI renders terminal views with libghostty and talks to a
  user-level menu-bar daemon over authenticated local IPC.
- A separate Session Host process owns terminals and survives daemon restarts.
- Terminal views attach through a bounded replay journal followed by ordered
  output, with at most one interactive view per session at a time.
- Ended local sessions keep a bounded final-screen snapshot with configurable
  retention (default seven days / 256 MiB). Terminal output is never written as
  an unbounded log.
- Remote sessions use one dedicated tmux session per pane; tmux is only the
  keep-alive layer, while Athenal owns Screens, splits, and view state.

## Building

Requirements: macOS 26+, Xcode 27 (Swift 6.4). The first build downloads the
pinned GhosttyKit XCFramework.

```sh
./scripts/bundle-app.sh debug
open dist/Athenal.app
```

Run the assembled application, not the bare SwiftPM executable: the GUI needs
the embedded `Athenal Daemon` login-item helper and the GhosttyKit resource
bundle. On first launch the app registers the Daemon as a login item. The
Daemon owns the Workspace document, appears in the menu bar, and can reopen the
GUI while local Sessions keep running.

The development app currently includes the custom Athenal window shell, a
Workspace → Screen → Session sidebar, titlebar Screen tabs, split panes with
draggable dividing lines, same-Screen pane reordering with edge docking that
can switch between horizontal and vertical layouts, left/right/up/down splits,
mirrored pane views, per-Runner accent colors, a detached per-user
Session Host, a
menu-bar Daemon, local profiles with shell, environment, working-directory and
startup-command fields, a Settings window, Launch at Login control, a searchable
Command Palette and Quick Open, configurable keybindings with a visual
recorder, desktop notifications with unread markers, menu-bar counting and
automatic local zsh and bash 4+ shell integration, and SSH + tmux Runners for
remote Sessions. Detached remote Sessions are restored after a Host restart or
a full quit; ended local Sessions keep a final-screen snapshot with configurable
retention. The tray Quit flow asks separately whether remote tmux sessions
should be kept or ended, and remote splits inherit the focused remote working
directory. Noto Serif SC and IBM Plex Mono are bundled for the interface,
identifiers and terminal, with a custom icon and terminal palette. The
interface, settings, dialogs, Daemon menus, and terminal notifications are
available in English and Simplified Chinese. Workspace state is owned by the
Daemon. Local Sessions automatically take the name of their foreground program
(for example `zsh`, `vim`, or `node`) and can be given a persistent display
name from the Session context menu, by double-clicking a Session row or split
pane title, or through File → Rename Session…. Screens can be renamed
independently by double-clicking a Sidebar Screen row or Screen tab, from the
Screen context menu, or through File → Rename Screen…. Closing a Screen or its
× ends the Session(s) shown in that Screen and closes every view of them; Close
View removes only that pane view. Acknowledging Ghostty's exited-terminal
overlay for an exited local Session ends and removes it instead of moving it to
Background; a disconnected remote view detaches but keeps its tmux Session
reconnectable. Deleting a Workspace ends all of its Sessions after
confirmation; Sessions not shown in a Screen appear in the Background group.
The menu-bar Daemon shows Workspace, Session, running, and unread counts;
lists Workspaces and Sessions for direct opening; and opens Quick Open through
“Search Sessions…” even when the GUI has to be launched first.
Release validation is recorded in
[docs/release-validation.md](docs/release-validation.md).

## Development checks

Run the package tests and the localization gate before proposing a change:

```sh
swift test
python3 scripts/check-localization.py
```

The localization gate checks that every key used in source has both English and
Simplified Chinese strings and that format specifiers match across languages.

## Releasing

Releases are built by GitHub Actions when a version tag is pushed:

```sh
git tag -a v1.0.0 -m "Athenal 1.0.0"
git push origin v1.0.0
```

The release workflow runs the tests and localization gate, builds the Apple
Silicon ad-hoc-signed DMG with `scripts/release-dmg.sh`, verifies the signature,
and publishes the DMG plus its SHA-256 checksum to GitHub Releases. To produce
the same artifact locally:

```sh
./scripts/release-dmg.sh 1.0.0
```

The DMG contains an Applications shortcut and an `Installation.txt` with the
Gatekeeper flow for ad-hoc-signed builds. The app bundle carries the MIT/Apache
and third-party license files, including Ghostty, libghostty-spm, and
DisplayLink texts under `Contents/Resources/Licenses/ThirdParty/`.

## License

Athenal is dual-licensed under **MIT OR Apache-2.0**, at your option.

- [LICENSE-MIT](LICENSE-MIT)
- [LICENSE-APACHE](LICENSE-APACHE)

Third-party components and fonts retain their own licenses; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

# Athenal

A native macOS terminal for local and remote sessions, built on
[libghostty](https://ghostty.org/).

Athenal organises terminal processes as **Workspaces** and **Sessions**. A
Workspace is a local, named grouping; a Session pins its Runner at creation and
can be shown in more than one split or window. Closing a view does not end the
process. Remote sessions are plain SSH + tmux sessions, so no Athenal agent is
installed on the remote host.

## Status

Athenal is under active development towards its 1.0 release. The repository is
public from day one; a feature is considered complete only when it is
implemented, tested, documented, and passes the release gates.

- Minimum macOS: 26
- Toolchain: Xcode 27 / Swift 6.4
- Terminal core and renderer: libghostty (GhosttyKit)
- Remote: system `ssh` + `tmux`
- Release: Developer ID signed and notarised DMG, Homebrew Cask, Sparkle updates

## Design and architecture

The product and architecture decisions are recorded in
[docs/architecture.md](docs/architecture.md). The short version:

- A normal Dock GUI renders terminal views with libghostty and talks to a
  user-level menu-bar daemon over authenticated local IPC.
- A separate Session Host process owns terminals and survives daemon restarts.
- Terminal state is handed to views as a snapshot followed by an ordered VT
  stream, with at most one interactive view per session at a time.
- Ended sessions are retained as bounded, compressed snapshots. Terminal output
  is never written as an unbounded log.
- Remote sessions use one dedicated tmux session per pane; tmux is only the
  keep-alive layer, while Athenal owns tabs, splits, and view state.

## Building

Requirements: macOS 26+, Xcode 27 (Swift 6.4). The first build downloads the
pinned GhosttyKit XCFramework.

```sh
swift build
swift run Athenal
```

For a real application bundle (recommended while developing; the bundle is
required for reliable input-method and Launch Services behaviour):

```sh
./scripts/bundle-app.sh debug
open dist/Athenal.app
```

The development app currently includes the custom Athenal window shell, a
Workspace → Session sidebar, titlebar tabs, the status bar, a detached
per-user Session Host, and locally persisted workspace state. The remaining
1.0 work is tracked in the milestones of this repository.

## License

Athenal is dual-licensed under **MIT OR Apache-2.0**, at your option.

- [LICENSE-MIT](LICENSE-MIT)
- [LICENSE-APACHE](LICENSE-APACHE)

Third-party components and fonts retain their own licenses; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

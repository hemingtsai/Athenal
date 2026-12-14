# Athenal architecture

This document records the decisions that constrain implementation. It is the
working architecture, not a wish list.

## Product constraints

- Athenal is a daily-use macOS 26+ application. The 1.0 release must not contain
  placeholder primary flows.
- Workspaces are local named groups and are never synchronised. Sessions belong
  to one Workspace, pin their Runner at creation, and do not migrate.
- Closing a view, tab, or window never ends a Session. `End Session` is an
  explicit destructive action. A Session that exits naturally remains readable
  with its final screen until retention cleanup.
- Each window shows one Workspace. A Workspace may be open in several windows,
  each with independent tab and split layouts over a shared Session tree. One
  Session may be mirrored into several views.
- The UI design language is Zroutery's Industrial Desktop: neutral monochrome,
  hairlines, square corners, no cards, no navigation icons, Noto Serif SC for
  interface copy and IBM Plex Mono for identifiers and terminal content.
- Remote hosts use the system `ssh` and `tmux`; there is no remote agent.
  Runner entries hold a display name and an SSH target. Authenticated connection
  details stay in the system SSH configuration. Each pane maps to one tmux
  session; tmux does not own Athenal's splits.
- Persisted data must have a retention policy and a hard size cap. Terminal
  output is not logged.

## Processes and state

```
GUI (Athenal.app, Dock application)
  | XPC, versioned, peer validated
Daemon (user LaunchAgent, menu bar + control plane)
  | Unix domain socket
Session Host (one process per logged-in user)
  |- PTY -> local shells
  '- ssh -> remote tmux sessions
```

- The Daemon persists workspaces, runners, profiles, sessions, window layouts,
  settings and ended-session snapshots. It restarts after a crash through
  launchd. A normal Quit exits successfully and is not restarted until the next
  login or launch.
- The Session Host owns live terminals, terminal mirrors, PTY/SSH connectors,
  shell-integration state, and notification events. It survives a Daemon crash.
  A Host crash interrupts local sessions; remote tmux survives.
- The GUI owns presentation only. Durable changes go through the Daemon.
- There is no root service and no session survival across user logout.

## Terminal data path

- The Host holds the authoritative terminal using libghostty-vt and exposes
  snapshots of complete terminal state. It does not embed a renderer or fonts.
- A view receives a binary snapshot on attach, reconnect, or focus promotion,
  followed by ordered VT output chunks from a known sequence number. Raw output
  history is not replayed to new views.
- At most one interactive view per Session may answer terminal queries. Other
  mirrored views are read-only observers. Focus transfer is completed through a
  fresh snapshot so terminal queries are not answered twice.
- The focused view owns the terminal dimensions. Resizes reach the Host and are
  broadcast to every view. Backpressure is per view; a slow view is detached and
  resynchronised rather than blocking the PTY.
- On process exit the Host captures a final snapshot, marks the Session exited,
  and releases runtime resources. Views become read-only.
- Shell integration follows Ghostty's OSC 133 / OSC 7 protocols. Local sessions
  inject supported shell integration automatically. Remote sessions depend on
  what the remote shell already emits.

## Persistence and retention

- Only exited sessions (and sessions ended while quitting Athenal) produce
  snapshots on disk. Active terminal state stays in memory.
- Defaults: 7-day lifetime, 256 MiB total store, 4 MiB per session; the oldest
  history is truncated first and then the oldest entries are evicted.
- There are no per-session output logs. Diagnostics and crash records are
  bounded and contain no terminal content. Diagnostics export is explicit.
- Database migrations are versioned and take a recovery copy before running.

## Implementation status

The current development tree implements:

- the Athenal application bundle, custom titlebar, collapsible Workspace →
  Session sidebar, titlebar tabs, status bar, and empty-workspace state;
- a detached Session Host reached over a user-only Unix socket, with a
  `posix_spawn` PTY helper, session create/list/attach/detach/input/resize/end,
  title/cwd metadata, and graceful process-exit events;
- a persisted workspace/tab state store and GUI-owned workspace tree.

Still ahead before 1.0: the menu-bar Daemon and its ownership of persistent
state, snapshots/retention (the Host currently keeps a bounded in-memory VT
replay journal), split trees and mirrored views, notifications, profiles,
keybinding configuration, SSH/tmux runners, Sparkle updates, and release
signing/notarisation.

## Repository and release

- Public repository: `hemingtsai/Athenal`. All commits use
  `hemingtsai <hemingtsai@hotmail.com>`.
- License: MIT OR Apache-2.0. Third-party notices are kept separately.
- Release gating: tests, accessibility/localisation checks, performance budgets,
  Developer ID signature, notarisation, Sparkle-signed appcast, DMG, and
  Homebrew Cask must all pass.

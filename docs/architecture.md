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
  | local IPC: versioned JSON over a peer-validated Unix socket
Daemon (embedded login-item helper, menu bar + control plane)
  | Unix domain socket
Session Host (one process per logged-in user)
  |- PTY -> local shells
  '- ssh -> remote tmux sessions
```

- The Daemon persists workspaces, local profiles, runners, remote Session
  records, settings (including keymap overrides), and window/tab/pane layout in
  the current state document, and is the intended home for ended-session
  snapshots. It starts at login as an SMAppService login item. A normal Quit
  exits successfully; the GUI starts the helper again on demand.
- The Session Host owns live terminals, terminal mirrors, PTY/SSH connectors,
  shell-integration state, and notification events. It survives a Daemon
  or GUI exit. A Host crash interrupts local sessions; remote tmux survives.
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
- Shell integration follows Ghostty's OSC 133 / OSC 7 protocols. Local zsh and
  bash 4+ sessions receive the Ghostty integration automatically. macOS's
  `/bin/bash` 3.2 ignores the `ENV` injection contract; it can source the
  bundled `ghostty.bash` from its own startup file instead. Remote sessions
  depend on what the remote shell already emits.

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
- an embedded menu-bar Daemon registered as a login item, owning the
  workspace/tab document over a peer-validated Unix socket, with Open Athenal
  and a confirmed Quit that ends local sessions;
- binary split trees with draggable dividers, pane headers that appear only in
  split tabs, focus transfer, close-view/close-tab actions, and mirrored panes
  of one Session;
- versioned layout persistence (version 1's flat tab list migrates to pane
  trees), including per-tab focused-pane state;
- GUI and Daemon lifetime separation: quitting the GUI leaves the Daemon and
  Host alive, and reopening the GUI reconnects to the same sessions;
- a Settings window with Launch at Login control, local profiles (shell,
  arguments, environment, working directory, startup command), and a
  keybinding editor with live shortcut recording, conflict detection, unbinding
  and restore-defaults;
- New Session with Profile, Command Palette, and Quick Open, all driven from the
  persisted keymap so menu shortcuts and palette displays stay in sync;
- desktop notifications from OSC 9, OSC 777 and long-running command completion
  (OSC 133), with local zsh and bash 4+ shell integration injected from the
  bundled Ghostty scripts, in-app unread markers, a Daemon menu-bar unread count, and
  UserNotifications delivery that opens the originating Session when clicked.
  Notifications can be turned off in Settings and the system permission pane is
  linked from there;
- local and remote Runners managed in Settings, with a Runner chooser for new
  Sessions. Remote Sessions use `/usr/bin/ssh -tt` and one dedicated tmux
  session per pane on the `athenal` tmux socket, with the tmux status line
  hidden. Detach or network loss leaves remote tmux running and a disconnected
  Session can be reattached with Reconnect Session. Remote Session metadata is
  durable, so detached Sessions are restored after a Host restart or a full
  Athenal quit. End Session asks the remote tmux server to kill its Session, and
  a missing tmux prints installation guidance in the terminal. The tray Quit
  flow asks separately whether remote tmux sessions should be kept or ended.
  Child processes start with a clean signal environment so SIGWINCH resizes
  reach ssh, tmux and interactive programs. Splitting a remote Session
  inherits the focused pane's remote working directory: the Host asks the
  remote tmux server for `pane_current_path` over a BatchMode SSH query and
  uses an absolute result for the new tmux Session. When non-interactive SSH
  authentication is unavailable the last known path is retained. The Host also
  tracks OSC 7 in raw terminal output.

Each Session has at most one interactive view, preferring the focused pane.
That view may send input, terminal responses, and PTY resize requests; other
views of the same Session render read-only. A non-focused split pane still owns
the size of its distinct Session. Today mirrored panes attach through the
Host's bounded replay journal. The binary snapshot protocol remains the next
step for exact mirror resynchronisation and long-session retention.

Still ahead before 1.0: snapshots/retention (the Host currently keeps a bounded
in-memory VT replay journal), fresh-snapshot mirror resynchronisation, multiple
windows, Sparkle updates, localisation, bundled fonts and app icon, and the
signed release pipeline.

## Repository and release

- Public repository: `hemingtsai/Athenal`. All commits use
  `hemingtsai <hemingtsai@hotmail.com>`.
- License: MIT OR Apache-2.0. Third-party notices are kept separately.
- Release gating: tests, accessibility/localisation checks, performance budgets,
  code signature, Sparkle-signed appcast, and DMG must all pass. Apple
  notarisation and a Homebrew Cask are explicitly out of scope.

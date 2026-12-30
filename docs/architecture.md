# Athenal architecture

This document records the decisions that constrain implementation. It is the
working architecture, not a wish list.

## Product constraints

- Athenal is a daily-use macOS 26+ application. The 1.0 release must not contain
  placeholder primary flows.
- Workspaces are local named groups and are never synchronised. Sessions belong
  to one Workspace, pin their Runner at creation, and do not migrate.
- Closing a view never ends a Session. Closing a Screen (the tab-level split
  container) or deleting a Workspace ends every Session it shows and is an
  explicit destructive action; `End Session` remains available for one Session.
  A Session that exits naturally remains readable with its final screen until
  retention cleanup.
- Athenal is single-window. The window shows one Workspace with independent
  Screen and split layouts. One Session may be mirrored into several views.
- Each Runner can carry a semantic accent color from a fixed palette. The
  color is presentation only: it tints the focused Session's pane header,
  active Screen tab, and Sidebar markers without changing Session identity.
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

- The Daemon persists workspaces, optional per-Session display titles, local
  profiles, runners (including optional accent colors), remote Session records,
  settings (including keymap overrides), and window/Screen/pane layout in the
  current state document. It
  starts at login as an SMAppService login item. A normal Quit exits
  successfully; the GUI starts the helper again on demand.
- The Daemon's status menu summarizes Workspace and Session counts, running
  Sessions, and unread notifications. It lists Workspaces and recent Sessions
  as direct-jump actions and exposes “Search Sessions…”, which opens the GUI's
  Quick Open. Menu actions are queued in the Daemon and consumed through the
  `takeAction` IPC operation, so the same path works when the GUI is closed and
  has to be launched by the menu action.
- The Session Host owns live terminals, terminal mirrors, PTY/SSH connectors,
  shell-integration state, notification events, and local closed-session
  snapshot files. It survives a Daemon or GUI exit. A Host crash interrupts
  local running sessions; remote tmux survives.
- The GUI owns presentation only. Durable changes go through the Daemon.
- There is no root service and no session survival across user logout.
- Runtime sockets and locks live in the user's private macOS temporary
  directory. The first launch of this layout atomically moves an existing,
  owned `/tmp/athenal-<uid>` directory into place so a running Host stays
  reachable. The directory must be a non-symlink owned by the current user and
  is forced to mode 0700. Both sides of every connection validate the peer UID,
  and a new listener refuses to replace an already accepting socket.

## Terminal data path

- The Host owns PTY/SSH connectors, a bounded 32 MiB raw replay journal per
  Session, and process metadata. It does not render terminal content; each GUI
  view emulates through libghostty's in-memory terminal backend.
- Journal trimming keeps whole escape sequences and UTF-8 scalars, prepends a
  terminal reset, and reports truncation through the Session summary so the
  status bar can show that older history was trimmed.
- For running local Sessions the Host samples the foreground process group of
  the PTY, publishes the executable name as the automatic Session title, and
  keeps snapshots in step. Remote Sessions keep their Runner/SSH label. The GUI
  deliberately ignores Ghostty's directory/command title callbacks so they
  cannot overwrite the process name.
- When a GUI surface is created or reattached, it waits for the terminal's first
  real IO-thread grid resize before attaching to the Host. The raw journal
  replay is therefore parsed at the actual viewport width rather than the
  terminal library's default grid; otherwise cursor-positioned prompt lines
  reflow incorrectly and leave stray characters after a Session switch.
- A view attaches by replaying the Session's journal, then follows live output.
  Mirrored and reattached views are rebuilt from that bounded history, which is
  the current resynchronisation mechanism.
- At most one interactive view per Session may answer terminal queries. Other
  mirrored views are read-only observers; the focused view is preferred as the
  interactive one.
- Resizes from an interactive view reach the Host and are applied to the
  Session's PTY. Each distinct Session in a split owns its own dimensions.
- On process exit the Host marks the Session exited and, for local Sessions,
  writes a final snapshot. The PTY reader is the sole owner of the master file
  descriptor and clears it after reaping the child. End and Host shutdown only
  signal processes that have not been reaped, so a recycled PID cannot receive
  a stale signal. Views receive the exit and become read-only.
- Acknowledging the exited-terminal overlay for an exited local Session ends it
  through the Host end path; its panes, Session record, and local snapshot are
  removed. A remote disconnect only detaches that view, preserving its tmux
  Session for reconnect. Close View and the pane-header close button remain
  detach-only actions.
- Remote working-directory queries run off the Host connection thread under a
  five-second hard timeout. The SSH query also enables server-alive probing so
  an established but unresponsive connection cannot hold up input, resize, or
  list requests.
- Each Host connection has a bounded pending-send budget. A client that falls
  far behind is disconnected instead of allowing PTY output to grow Host memory
  without limit; the 32 MiB per-Session replay bound is unchanged.
- Shell integration follows Ghostty's OSC 133 / OSC 7 protocols. Local zsh and
  bash 4+ sessions receive the Ghostty integration automatically. macOS's
  `/bin/bash` 3.2 ignores the `ENV` injection contract; it can source the
  bundled `ghostty.bash` from its own startup file instead. Remote sessions
  depend on what the remote shell already emits. The Host also scans raw OSC 7
  for working-directory metadata, so a remote host name does not block cwd
  tracking.

## Persistence and retention

- Local snapshots are written when a Session exits naturally, and for running
  local Sessions when Athenal quits. Between exits, active terminal output
  remains in memory.
- The Host reads the saved snapshot policy before its first prune. If the state
  document is temporarily unreadable, it preserves history under the widest
  policy until the Daemon supplies the authoritative settings; changing the
  policy in Settings applies it immediately.
- Each snapshot stores metadata plus the last 4 MiB of the Session journal. The
  default policy is a 7-day lifetime and a 256 MiB total payload budget. Payload
  is truncated from the front when over the per-session limit, and the oldest
  snapshots are evicted first. General Settings exposes the lifetime and total
  budget.
- A fresh Host restores snapshots as exited local Sessions, so their Screens,
  metadata, and final screens return after a Host restart or full quit.
- There are no per-session output logs; snapshot retention is the only
  terminal-content persistence.
- Snapshot metadata include the payload length and SHA-256 digest. Incomplete,
  corrupt, or mismatched pairs are moved to a recovery directory instead of
  being deleted. Metadata from an unknown future format version is retained in
  place and ignored by the current loader.
- The workspace document carries user-chosen Session display titles separately
  from the Host's runtime title. The override survives GUI and Daemon restarts,
  is removed when the Session is removed, and falls back to the runtime title
  when absent.
- A Screen can also carry its own name independent of its Session titles. An
  empty name falls back to the focused Session's title; the custom name stays
  with the Screen through splits, focus changes, and relaunches.
- The workspace document and snapshot metadata carry versions. State version 8
  adds Runner accent colors and per-Screen expansion state; version 9 adds
  custom Screen names. Older documents decode missing fields as neutral,
  expanded, and unnamed. Migrations fill newer defaults.
- The Daemon keeps a last-known-good backup of the workspace document. A
  corrupt main file is quarantined and the backup is restored automatically;
  documents from a newer Athenal version are rejected without being rewritten.
  Save failures keep the latest state pending, retry with backoff, and the GUI
  flushes pending state before allowing termination.

## Implementation status

The current development tree implements:

- the Athenal application bundle, custom titlebar, collapsible Workspace →
  Screen → Session sidebar with a Background group for undisplayed Sessions,
  titlebar Screen tabs, status bar, and empty-workspace state;
- a detached Session Host reached over a user-only Unix socket, with a
  `posix_spawn` PTY helper, session create/list/attach/detach/input/resize/end,
  title/cwd metadata, and graceful process-exit events;
- an embedded menu-bar Daemon registered as a login item, owning the
  workspace/Screen document over a peer-validated Unix socket, with Open Athenal
  and a confirmed Quit that ends local sessions, retains their closed-session
  history, and asks separately about remote sessions;
- binary split trees with draggable dividers, left/right/above/below insertion,
  pane headers that appear only in split Screens, and directional pane dragging
  within one Screen: dropping on the center swaps positions, while dropping on
  the top, bottom, left, or right side re-docks the pane there and can change
  the split orientation. Focus transfer and mirrored panes of one Session are
  preserved. Close View
  detaches one pane; closing a Screen (including its × button) ends every
  Session shown in it and removes their other views;
- existing Sessions can move between Screens in the same Workspace without
  restarting their Host process, by dragging a Sidebar Session row onto a
  Screen or choosing “Move to Current Screen”. The target gains a split pane;
  an emptied source Screen is removed, and a Session already present in the
  target is focused rather than duplicated;
- Workspace deletion that ends every Session in the Workspace after
  confirmation, then removes the grouping; deleting the last Workspace creates
  a fresh default Workspace;
- versioned layout persistence (version 1's flat tab list migrates to pane
  trees), including per-Screen focused-pane and expansion state;
- GUI and Daemon lifetime separation: quitting the GUI leaves the Daemon and
  Host alive, and reopening the GUI reconnects to the same sessions;
- a Settings window with Launch at Login control, local profiles (shell,
  arguments, environment, working directory, startup command), and a
  keybinding editor with live shortcut recording, conflict detection, unbinding
  and restore-defaults. General, Profiles, and Runners share aligned label and
  control columns, with flat custom-drawn selectors;
- persistent Session display names editable from the Session context menu, by
  double-clicking a Sidebar Session row or split pane title, or through
  File → Rename Session…, shown
  consistently in the sidebar, Screen tabs, pane headers, Quick Open, and
  notifications. Without an override, a local Session uses its running
  program's executable name;
- independent Screen names editable by double-clicking a Sidebar Screen row or
  titlebar Screen tab, from the Screen context menu, or through
  File → Rename Screen…. Clearing the name returns the Screen to the focused
  Session's title;
- per-Runner accent colors selected from a preset light/dark palette in
  Settings, applied immediately to existing Sessions' pane headers, active
  Screen tab, and Sidebar markers;
- New Session with Profile, Command Palette, and Quick Open, all driven from the
  persisted keymap so menu shortcuts and palette displays stay in sync;
- desktop notifications from OSC 9, OSC 777 and long-running command completion
  (OSC 133), with local zsh and bash 4+ shell integration injected from the
  bundled Ghostty scripts, in-app unread markers, a Daemon menu-bar unread count, and
  UserNotifications delivery that opens the originating Session when clicked.
  Notifications can be turned off in Settings and the system permission pane is
  linked from there;
- durable closed-session history for ended local Sessions: Host snapshot files
  with metadata, a 4 MiB per-session payload, 7-day/256 MiB defaults,
  configurable lifetime and total limits in Settings, and restoration after a
  Host restart or full quit;
- bundled Noto Serif SC and IBM Plex Mono typefaces, a custom Athenal app icon,
  and a light/dark terminal palette that follows the system appearance;
- third-party license texts for Ghostty, libghostty-spm, DisplayLink, and the
  bundled fonts. The app bundle carries them under
  `Contents/Resources/Licenses/`, and CI verifies the required files.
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
Host's bounded replay journal and ended local Sessions persist a final-screen
snapshot. Connection-wide send backpressure and terminal-safe trimming are in
place. A binary terminal snapshot format, per-view backpressure, and full GUI
reconnection after a Host restart remain post-1.0 refinements.

## Localization

The GUI, Daemon, and Session Host share one English/Simplified Chinese resource
bundle in `AthenalCore`. English copy is the source and the key; translations
live in `en.lproj/Localizable.strings` and `zh-Hans.lproj/Localizable.strings`.
Command titles and groups, Settings pages, dialogs, error descriptions, Daemon
menu items, menu-bar status text, and command-completion notifications all use
the same helper.

The resource bundle is copied into both `Athenal.app` and the `Athenal Daemon`
helper. Helper executables locate the bundle from their executable path, and a
missing bundle falls back to the English key rather than aborting startup.
`scripts/check-localization.py` is the release gate for key coverage and format
specifier compatibility between languages. The terminal engine's own
process-exit overlay is drawn by the bundled Ghostty library and remains in
English; terminal output is never translated.

## CI and releases

`.github/workflows/ci.yml` runs on GitHub's `xcode-27` macOS 27 runner. It runs
the package tests, the localization gate, a debug app bundle, bundle-content
checks, and verifies the ad-hoc code signature. Pushes to `main` and pull
requests are checked.

`.github/workflows/release.yml` runs on `v*` tags. It repeats the test and
localization gates, builds an Apple Silicon release app with the tag's version,
packages the DMG and SHA-256 checksum through `scripts/release-dmg.sh`, and
publishes a GitHub Release. The disk image contains an Applications link,
`Installation.txt` with the Gatekeeper flow for ad-hoc-signed builds, and the
project and third-party license files. The release workflow requires
`contents: write`; the regular CI job is read-only.

## Validation

The 1.0 validation record in [release-validation.md](release-validation.md)
covers the automated gates, localization, accessibility and performance pass,
DMG packaging, and clean installation.

## Repository and release

- Public repository: `hemingtsai/Athenal`. All commits use
  `hemingtsai <hemingtsai@hotmail.com>`.
- License: MIT OR Apache-2.0. Third-party notices are kept separately.
- Release gating: tests, accessibility/localisation checks, performance checks,
  an ad-hoc signature, and a DMG must all pass. Apple notarisation, a Homebrew
  Cask, multi-window, and automated updates are explicitly out of scope.

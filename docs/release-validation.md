# Athenal 1.0 validation

This is the historical validation record for the `v1.0.0` tag. Test counts and
key counts below describe that tag, not the current development tree; current
results are enforced by CI.

Athenal 1.0.0 was validated on 2026-12-15 on an Apple Silicon Mac running macOS
27.2.1, Xcode 27.0, and Swift 6.4. The package deployment target is macOS 26.

## Automated gates

- `swift test`: 52 tests, 0 failures.
- `python3 scripts/check-localization.py`: 243 keys in both `en` and `zh-Hans`;
  all 44 format keys have matching conversion sequences.
- GitHub Actions CI (`ci.yml`, `xcode-27` runner): tests, the localization gate,
  a debug app bundle, required bundle contents, and ad-hoc signature
  verification pass.
- Release packaging (`scripts/release-dmg.sh 1.0.0 1`): release build, app and
  helper version stamping, ad-hoc signature verification, DMG creation, and
  SHA-256 generation succeed. The DMG mounts and contains the app, Applications
  link, `Installation.txt`, and license files.

## Published release

The `v1.0.0` tag triggered the release workflow, which repeated the test and
localization gates, built the release, and published the GitHub Release. The
attached `Athenal-1.0.0.dmg` is 21,045,760 bytes. GitHub's asset digest
(`sha256:b1a98fb579ce7f2096c7575400c6e57e7e8223401b1fb69ac909886ee56b017d`)
matches both the attached `.sha256` file and the hash printed by the release
build.

## Clean install and UI

- A locally built 1.0.0 DMG with the same app code as the published release was
  installed into `/Applications` and launched. The GUI, Daemon, and Session Host
  all run from the installed application bundle.
- A fresh state contains one workspace (`通用`), the local Runner and profile,
  and no test runner, remote session, or snapshot. The default local Session
  opens normally.
- Menus, the Settings pages, the New Workspace sheet, the sidebar and status
  bar, and the runner/profile labels are localised. The Daemon menu bar item and
  its menu are localised.
- A local Session Host request sent over its Unix socket returned a localised
  error string, confirming that helper processes can load the `AthenalCore`
  resource bundle.
- Launch at Login is registered and the Settings page reports it enabled.

## Accessibility pass

- Custom controls expose accessibility roles, labels, values or actions:
  checkboxes, titlebar tabs and controls, pane headers, sidebar rows, Settings
  navigation rows, command palette rows, and the terminal surface.
- Profile, Runner, and General settings fields have accessibility labels.
- The Settings navigation supports keyboard focus; Tab moves between navigation
  rows and Space or Return activates the focused row. This was verified in the
  installed app.
- Quick Open provides keyboard selection of workspaces and sessions. This was a
  focused code and keyboard pass, not a full VoiceOver audit.

## Performance

- Launch to main window for the installed release, with warm system caches:
  0.63 s.
- Idle resident memory after that launch: GUI 136 MiB, Daemon 76 MiB, Session
  Host 10 MiB. Idle CPU was 0-0.4%.
- These are measurements on the validation machine, not a benchmark.

## Cleanup

- Test workspaces, Sessions, snapshots, and the test remote Runner were backed
  up locally and removed.
- The test tmux wrapper and extraction on the OrbStack VM, and the test
  `localhost` SSH known-hosts entry, were removed.
- The installed app remains at `/Applications/Athenal.app`.

## Known limitations

- Release builds are ad-hoc signed and not notarised by Apple, so macOS requires
  Open Anyway on first launch. Automated updates and Homebrew are out of scope.
- The published app is Apple Silicon only.
- The bundled Ghostty engine draws its own process-exit overlay in English.
  Terminal output is never translated.

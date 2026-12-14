# Third-party notices

Athenal itself is dual-licensed under MIT OR Apache-2.0. The following
components are used under their own licenses.

## Ghostty / libghostty

- Project: Ghostty — https://github.com/ghostty-org/ghostty
- License: MIT
- Copyright: 2024 Mitchell Hashimoto, Ghostty contributors

Athenal uses the Ghostty terminal core and renderer through the
`libghostty-spm` distribution.

## libghostty-spm / GhosttyKit

- Project: libghostty-spm — https://github.com/lakr233/libghostty-spm
- License: MIT
- Copyright: 2026 @Lakr233

The pinned distribution contains additional MIT-licensed Swift host code and
patches to libghostty for Apple hosts. The binary artifact carries the Ghostty
and libghostty-spm license texts and a source manifest under
`Headers/Licenses/`.

## DisplayLink

- Project: DisplayLink — https://github.com/Lakr233/DisplayLink
- License: MIT
- Copyright: its respective authors

## Fonts

The bundled interface font Noto Serif SC and terminal font IBM Plex Mono are
licensed under the SIL Open Font License 1.1. Their license files and copyright
notices are added when the font resources are incorporated.

## Sparkle

Sparkle 2 (auto-updates) is planned and will be listed with its license and
copyright notice when the dependency is added.

---

This file is a summary. The authoritative license texts for each distribution
are kept with the corresponding dependency and, for binary artifacts, in the
notices shipped inside the application.

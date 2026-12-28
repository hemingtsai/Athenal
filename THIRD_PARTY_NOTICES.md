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
and libghostty-spm license texts and a source manifest. Athenal places those
files under `Contents/Resources/Licenses/ThirdParty/` in the app bundle.

## DisplayLink

- Project: DisplayLink — https://github.com/Lakr233/DisplayLink
- License: MIT
- Copyright: 2024 Lakr Aream

The DisplayLink license text is also shipped under
`Contents/Resources/Licenses/ThirdParty/DisplayLink/`.

## Noto Serif SC

- Project: Noto Serif SC (Noto CJK), distributed via Google Fonts
- License: SIL Open Font License 1.1
- Copyright: 2012 Google Inc. All Rights Reserved.
- Files: `Support/Fonts/NotoSerifSC.ttf`, `Support/Fonts/OFL-NotoSerifSC.txt`

Noto Serif SC is the interface typeface used by Athenal.

## IBM Plex Mono

- Project: IBM Plex Mono, distributed via Google Fonts
- License: SIL Open Font License 1.1
- Copyright: © 2017 IBM Corp. with Reserved Font Name "Plex".
- Files: `Support/Fonts/IBMPlexMono-*.ttf`, `Support/Fonts/OFL-IBMPlexMono.txt`

IBM Plex Mono is the terminal and identifier typeface used by Athenal.

---

This file is a summary. The authoritative license texts for each distribution
are kept with the corresponding dependency and, for binary artifacts, in the
notices shipped inside the application.

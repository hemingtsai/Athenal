#!/usr/bin/env python3
"""Check that every localization key used in source has both English and
Simplified Chinese strings, and that format specifiers agree across languages.

This is a release gate; run it with:

    python3 scripts/check-localization.py
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCALIZATION_DIR = ROOT / "Sources" / "AthenalCore" / "Localization"
LANGUAGES = ("en", "zh-Hans")
KEY_PATTERN = re.compile(r'(?:(?:Athenal)?L10n)\.(tr|fmt)\(\s*"((?:\\.|[^"\\])*)"')
FORMAT_PATTERN = re.compile(
    r"%%|%(?!%)(?:\d+\$)?[-+0# ]*(?:\d+|\*)?(?:\.\d+|\*)?"
    r"(?:hh|h|ll|l|q|L|z|t|j)?([@dDiouxXeEfFgGaAcCsSp])"
)


def load_strings(language: str) -> dict[str, str]:
    path = LOCALIZATION_DIR / f"{language}.lproj" / "Localizable.strings"
    if not path.is_file():
        raise SystemExit(f"missing localization file: {path.relative_to(ROOT)}")
    try:
        result = subprocess.run(
            ["plutil", "-convert", "json", "-o", "-", str(path)],
            check=True,
            capture_output=True,
            text=True,
        )
    except FileNotFoundError:
        raise SystemExit("plutil is required to validate Localizable.strings (run on macOS)")
    except subprocess.CalledProcessError as error:
        raise SystemExit(f"invalid strings file {path.relative_to(ROOT)}: {error.stderr.strip()}")
    return json.loads(result.stdout)


def swift_sources() -> list[Path]:
    roots = (ROOT / "Sources", ROOT / "Tests")
    return sorted(path for root in roots if root.exists() for path in root.rglob("*.swift"))


def used_keys() -> tuple[set[str], set[str]]:
    all_keys: set[str] = set()
    format_keys: set[str] = set()
    for path in swift_sources():
        for match in KEY_PATTERN.finditer(path.read_text(encoding="utf-8")):
            function, key = match.groups()
            all_keys.add(key)
            if function == "fmt":
                format_keys.add(key)
    return all_keys, format_keys


def format_specifiers(value: str) -> list[str]:
    """Return full specifiers so position, width, length, and argument count
    must all match. Literal %% escapes are consumed and ignored."""
    return [
        match.group(0)
        for match in FORMAT_PATTERN.finditer(value)
        if match.group(0) != "%%"
    ]


def main() -> int:
    tables = {language: load_strings(language) for language in LANGUAGES}
    used, format_keys = used_keys()
    problems: list[str] = []

    english_keys = set(tables["en"])
    chinese_keys = set(tables["zh-Hans"])
    for language in LANGUAGES:
        missing = sorted(used - set(tables[language]))
        if missing:
            problems.append(
                f"{language}: {len(missing)} used key(s) are missing from Localizable.strings",
            )
            problems.extend(f"  {key!r}" for key in missing)

    for key in sorted(english_keys - chinese_keys):
        problems.append(f"zh-Hans: missing key {key!r}")
    for key in sorted(chinese_keys - english_keys):
        problems.append(f"en: missing key {key!r}")

    for key in sorted(format_keys & english_keys & chinese_keys):
        english_formats = format_specifiers(tables["en"][key])
        chinese_formats = format_specifiers(tables["zh-Hans"][key])
        if english_formats != chinese_formats:
            problems.append(
                f"format mismatch for {key!r}: en={english_formats}, zh-Hans={chinese_formats}",
            )

    print(
        f"used keys: {len(used)}; en entries: {len(english_keys)}; "
        f"zh-Hans entries: {len(chinese_keys)}; format keys: {len(format_keys)}",
    )
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    print("localization check passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

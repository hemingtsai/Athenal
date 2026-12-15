#!/usr/bin/env python3
"""Generate Support/Athenal.icns and the 1024px design source.

This is an asset-authoring helper, not part of the release build. It needs
Pillow and macOS's iconutil. The bundled Noto Serif SC variable font supplies
the serif monogram, keeping the icon consistent with the interface typeface.
"""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
FONT = ROOT / "Support" / "Fonts" / "NotoSerifSC.ttf"
DESIGN_SIZE = 1024.0
SUPERSAMPLE = 4


def render(target: int) -> Image.Image:
    size = target * SUPERSAMPLE
    scale = size / DESIGN_SIZE
    image = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)

    margin = 96 * scale
    radius = 160 * scale
    draw.rounded_rectangle(
        [margin, margin, size - margin, size - margin],
        radius=radius,
        fill="#111111",
        outline="#333333",
        width=max(1, int(7 * scale)),
    )

    font = ImageFont.truetype(str(FONT), int(800 * scale))
    font.set_variation_by_name("Bold")
    bbox = draw.textbbox((0, 0), "A", font=font)
    glyph_width = bbox[2] - bbox[0]
    glyph_height = bbox[3] - bbox[1]
    cursor_width = 80 * scale
    cursor_height = 118 * scale
    gap = 26 * scale

    group_width = glyph_width + gap + cursor_width
    left = size / 2 - group_width / 2
    top = (size - glyph_height) / 2
    draw.text(
        (left - bbox[0], top - bbox[1]),
        "A",
        font=font,
        fill="#F3F1EA",
    )

    cursor_x = left + glyph_width + gap
    baseline = top + glyph_height
    draw.rounded_rectangle(
        [cursor_x, baseline - cursor_height, cursor_x + cursor_width, baseline],
        radius=4 * scale,
        fill="#F3F1EA",
    )

    return image.resize((target, target), Image.Resampling.LANCZOS)


def main() -> None:
    iconset = tempfile.TemporaryDirectory(prefix="athenal-icon-")
    iconset_path = Path(iconset.name) / "Athenal.iconset"
    iconset_path.mkdir()
    sizes = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]
    rendered: dict[int, Image.Image] = {}
    for filename, target in sizes:
        if target not in rendered:
            rendered[target] = render(target)
        rendered[target].save(iconset_path / filename)

    subprocess.run(
        ["iconutil", "-c", "icns", str(iconset_path), "-o", str(ROOT / "Support" / "Athenal.icns")],
        check=True,
    )
    rendered[1024].save(ROOT / "Support" / "AthenalIcon-1024.png")
    iconset.cleanup()


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Shrink the bundled Manrope fonts to the scripts the interface needs.

The upstream files also carry Vietnamese and Latin Extended-B glyphs, which
the app never renders: interface texts are Russian or English. The subset
keeps Latin, Cyrillic, punctuation, currency and the symbols used by the
design system, and drops the rest — the four files shrink by about a third.

The unicode ranges must cover every character the interface shows, including
user-provided names and titles in Cyrillic, so do not narrow them further
without checking `flutter test` and the l10n files.

Run from app/ after installing fonttools:

    python3 -m pip install fonttools
    python3 tool/subset_fonts.py
"""

from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont

FONTS = Path(__file__).resolve().parent.parent / "assets" / "fonts" / "manrope"
UNICODES = (
    "U+0000-00FF,U+0100-024F,U+0259,U+02BB-02BC,U+02C6,U+02DA,U+02DC,"
    "U+0300-0301,U+0303-0308,U+0329,U+0400-045F,U+0490-0491,U+04B0-04B1,"
    "U+1C80-1C8A,U+2000-206F,U+20A0-20BF,U+2100-214F,U+2190-21FF,"
    "U+2200-22FF,U+25A0-25FF,U+FB00-FB06"
)


def main() -> None:
    for path in sorted(FONTS.glob("Manrope-*.ttf")):
        font = TTFont(path)
        options = subset.Options()
        # Keep every layout feature (kerning, ligatures) and the name table:
        # the OFL requires the copyright and license records to stay.
        options.layout_features = ["*"]
        options.name_IDs = ["*"]
        subsetter = subset.Subsetter(options=options)
        subsetter.populate(unicodes=subset.parse_unicodes(UNICODES))
        subsetter.subset(font)
        font.save(path)
        font.close()
        print(f"{path.name}: {path.stat().st_size} bytes")


if __name__ == "__main__":
    main()

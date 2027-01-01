#!/usr/bin/env python3
"""Makes assets/fonts/icons.ttf from JetBrainsMonoNerdFont-Regular.ttf: every icon, without the letters, hinting and
glyph names, which Bungur never uses. Needs fonttools. Usage: tools/icon-font.py SOURCE.ttf OUT.ttf"""
import sys
from fontTools import subset
from fontTools.ttLib import TTFont

font = TTFont(sys.argv[1])
# The same ranges as ICONS in src/faces.blood.
icons = [c for c in font.getBestCmap() if 0xE000 <= c <= 0xF8FF or 0xF0000 <= c <= 0xFFFFD]
o = subset.Options(hinting=False, layout_features=[], glyph_names=False, notdef_outline=True, recalc_bounds=False)
o.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14]
o.drop_tables += ["PfEd", "GDEF", "GSUB", "GPOS", "gasp"]
s = subset.Subsetter(o)
s.populate(unicodes=icons)
s.subset(font)
font.save(sys.argv[2])

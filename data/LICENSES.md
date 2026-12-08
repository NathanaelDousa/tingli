# Data licenses

- `app/cedict.tsv`: derived from CC-CEDICT (https://www.mdbg.net/chinese/dictionary?page=cedict),
  Creative Commons Attribution-ShareAlike 4.0 International.
- `app/hsk.tsv`: derived from complete-hsk-vocabulary by drkameleon
  (https://github.com/drkameleon/complete-hsk-vocabulary), MIT License.
- `app/chars.tsv`: derived from Make Me a Hanzi dictionary.txt (https://github.com/skishore/makemeahanzi),
  GNU LGPL v3.
- `app/strokes.tsv`: derived from Make Me a Hanzi graphics.txt, Arphic Public License.

Regenerate with `python3 -I scripts/build_data.py "$PWD"` after downloading the sources into `data/raw/`.

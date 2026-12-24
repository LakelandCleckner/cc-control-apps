# Making tips.lua

`apoth` and `inv` can show full texts for affixes, gems and enchantments. Those texts belong to the mods, so they aren't in this repository. Two small Python scripts collect them from the jars you already have:

```
python tools/scan_jars.py path/to/mods raw.json
python tools/build_tips.py raw.json tips.lua
```

Copy `tips.lua` to the computer, next to the app. Do it again after updating Apotheosis or its add-ons. Without the file the apps still work and show shorter texts.

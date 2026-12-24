# apoth: the Apotheosis tables app

Menu Terminal app (panelkit) for enchanting, reforging, augmenting, gem cutting and salvaging. Runs from `home` or alone (`apoth`).

![Six pages of the app](images/apoth.png)

## Requirements
- Apotheosis with Apothic Enchanting
- **CC Apotheosis Tables** on the server, for the enchanting, reforging, augmenting and gem cutting tables
- **CC Menus** (Menu Terminal, server and clients), CC: Tweaked, and `panelkit.lua` next to the app
- Advanced Peripherals with an RS Bridge or ME Bridge: gear and materials come from storage
- `tips.lua` next to the app (optional): texts for affixes, gems and enchantments. Make it from your own mod jars, see [tooltips.md](tooltips.md)

Put the terminal, the bridge and the tables on the computer's cable, each with a wired modem.

Pages: 1 Enchant, 2 Reforge, 3 Augment, 4 Gems, 5 Salvage, 6 Storage (search, All/Gear/Gems/Mats, RS/AE2 switch saved in apoth.sys).

## Item safety
- Gear goes straight between storage and a table (`bridge.exportItem(table, {name, nbtHash, count, toSlot})`, `importItem(table, {fromSlot, count})`), never through the terminal's buffer. If storage is full, things stay in the table.
- Before spending, the table is read again and compared with what was shown ("It changed, look again").
- Clicks within 0.4 s after an action are dropped (double clicks). Another player's first click only shows their choices.
- Reforging to a lower rarity and infusion ask twice.
- Salvage row = buffer slots 1-12 (the storage app keeps its hands off them). The first click notes slot, name, nbt, count; the second must match exactly (8 s). Each item is checked again before it goes in. Stops when storage is full or the bridge is gone.
- `app.flush` is overridden: slots and grids always stay in the layout, or the screen would close and reopen on tab changes.

## Gem cutting slots
1 base, 2 second gem (same kind and purity), 3 gem dust, 4 material.

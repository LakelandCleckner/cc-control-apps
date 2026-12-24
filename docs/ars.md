# ars: Ars Nouveau from the computer

Run `ars` on the computer, then right-click the Menu Terminal. It runs Ars Nouveau's rituals, turrets and helpers. Without the CC Machines add-on only the Storage Lectern tab works.

![Six pages of the app](images/ars.png)

## Requirements
- Ars Nouveau
- **CC Machines** on the server
- **CC Menus** (Menu Terminal, server and clients), CC: Tweaked, and `panelkit.lua` next to the app
- Advanced Peripherals with an RS Bridge or ME Bridge, to send items from storage (optional)

## Setting it up
- Put a **wired modem** on every Ars block you want in the app, join it to the computer's cable and right-click the modem so it turns red.
- One app per Menu Terminal. Give `ars` its own and start it with `ars menu_terminal_1` (it remembers).
- With one Menu Terminal on the cable the wall shows it by itself. With two, turn "Show on the wall" on in the last tab of the app you want there.
- `ars startup` starts it whenever the computer boots. If a `startup.lua` is already there, add `shell.run("bg ars")` to it.
- For tablets and items it uses an RS or ME Bridge, a Storage Lectern or a chest on the cable. "From" on the Items page switches between them.

## Tabs
1. **Overview**: all source together, what runs, alerts, turrets off, all off, back on.
2. **Source**: jars, relays, sourcelinks.
3. **Rituals**: put in a tablet and what it burns, start, stop, "When done: repeat". Rituals that can hurt need a second click.
4. **Turrets**: turrets, runes, item detectors, spell sensors. Cast now, cast every so many seconds, aim rotating turrets at saved places or at you (needs a Player Detector). Shift-click does it for all turrets.
5. **Helpers**: drygmies, whirlisprigs, wixies, imbuement, apparatus, scribe's table, potions. Shift-click an item on the Items page and it keeps making it.
6. **Storage Lectern**: its items with search, next to your inventory.
7. **Rules**: pause at low source and start again, alerts, chat, wall.

## Good to know
- Sourcelinks can't be stopped: Ars Nouveau's own switch only stops the animation. Turn off what feeds them.
- A redstone change next to a block switches it too. "Keep things off" on the last tab turns it off again.
- Repeats, timed casts and rules only work while `ars` runs and the area is loaded.
- Which spell a turret holds and what a relay links to are still set by hand (parchment, wand).

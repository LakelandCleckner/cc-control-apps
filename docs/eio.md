# eio: Ender IO from the computer

Run `eio` on the computer, then right-click the Menu Terminal. It reads and controls Ender IO machines, power, conduits and tanks. Without the CC Machines add-on it only shows power and contents and moves items.

![Four pages of the app](images/eio.png)

## Requirements
- Ender IO
- **CC Machines** on the server, for the controls
- **CC Menus** (Menu Terminal, server and clients), CC: Tweaked, and `panelkit.lua` next to the app
- Advanced Peripherals with an RS Bridge or ME Bridge, to send items from storage (optional)

## Setting it up
- Put a **wired modem** on every Ender IO block you want in the app, join it to the computer's cable and right-click the modem so it turns red.
- For conduits, obelisks and other blocks that aren't a full cube, use the **full-block Wired Modem** next to them.
- One modem on a capacitor bank is enough. Two on the same bank are counted once.
- One modem anywhere on a conduit block shows the conduits in **that block**, not the whole line. Put it where the machine or chest connects.
- One app per Menu Terminal: `eio menu_terminal_1` (it remembers). Turn "Show on the wall" on in Settings if another app has its own terminal on the cable.
- `eio startup` starts it whenever the computer boots. If a `startup.lua` is already there, add `shell.run("bg eio")` to it.

## Tabs
1. **Overview**: bank level, power in or out, time until full or empty, what is stuck and why, all machines off and on, all spawners off and on.
2. **Machines**: progress, contents, capacitor, on and off, alloy smelter mode, sides, naming, VAT tanks.
3. **Power**: capacitor banks, Stirling generators, Soul Engines, solar panels.
4. **Area**: spawners, vacuum chests, obelisks, drains, niards, wireless chargers. Range, and showing the range in the world.
5. **Conduits**: per conduit and side: puts in, takes out, colours, redstone, priority, round robin, self feed. **Pause** stops everything being taken out there, Resume puts it back.
6. **Travel anchors and tanks**: name, icon and visibility of an anchor; filling and emptying tanks.
7. **Settings**: battery rule, chat alerts (off by default), wall.

Shift-click **Turn off**, a setting or a side to do every block of that type (or all six sides). "Turn on" puts back the redstone mode the block had.
"Follow bank" on a generator turns it off when the bank is full and on again when it is low (levels in Settings). It works only while `eio` is running.

## Items and fluids
**Items** shows your RS or AE2 storage. Click an item to send 64, right-click for 1, shift-click for as many as fit. No hopper needed.
**Collect** puts results in storage; "by itself" does it every 10 seconds. Capacitors can be sent in, but Ender IO doesn't let them be taken out this way.
**Tanks**: pick the other end on the left, then **Fill** or **Empty**. Type an amount or name first if needed (`5000 water`). Shift-click keeps doing it every 5 seconds.
Fluids in and out of RS or AE2 need CC Menus 1.3.0 or newer.

## What it can't do
- Change conduit filters, craft or place blocks.
- Control solar panels and the Enchanter (Ender IO has nothing to switch there). Solar panels only show their stored power.
- Change the sides of vacuums, obelisks, drains, niards and anchors; Ender IO fixes those.

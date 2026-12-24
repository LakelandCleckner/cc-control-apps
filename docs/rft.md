# rft: RFTools and XNet from the computer

Run `rft` on the computer, then right-click the Menu Terminal. It controls teleporters, crafters, builders, shields, the storage scanner and XNet.

![Six pages of the app](images/rft.png)

## Requirements
- RFTools Base plus any of RFTools Builder, Utility, Power, Storage, and XNet
- **CC Machines** on the server
- **CC Menus** (Menu Terminal, server and clients), CC: Tweaked, and `panelkit.lua` next to the app
- Advanced Peripherals with an RS Bridge or ME Bridge, to send items from storage (optional)

## Setting it up
- Put a **wired modem** on every block, join it to the computer's cable and right-click it so it turns red. Transmitters and receivers don't need one, only the dialing device.
- The XNet controller has to touch an XNet connector (XNet's own rule).
- One app per Menu Terminal: `rft menu_terminal_1` picks one (remembered). `rft startup` starts it when the computer boots.

## Tabs
1. **Overview**: every block's state, all off (not shields), all on (never builders), wall.
2. **Teleporters**: pick a transmitter, click a receiver to dial. "Once" dials for one trip. Hang up.
3. **Crafters**: recipes. Click a recipe, then click items at the left to fill the grid, Save. On/off, fast mode, redstone.
4. **Builders and shields**: see below. Shields: build, take down, on/off, looks, damage, colour, filters.
5. **Storage scanner**: click an item for a stack, right-click for one, drop an item on the grid to store it. "Stores" picks which inventories may be filled.
6. **XNet**: make, name, switch and remove channels, add blocks, change every connector setting, item and fluid filters, logic sensors and signals.
7. **Everything else**: power cells (sides), generators, timers, environmental controllers (players), spawners, transmitter and receiver names.

Type in the box to rename a block. Item grids fill from an RS Bridge, else an ME Bridge, else a storage scanner on the cable.

## Builder safety
- Start only opens a page that names the card, the size and both corners. "Start now" sits in another place, and ignores a double click.
- All on, settings and renaming never start one. Mode, anchor, rotation and loop can't be changed while it has a job.
- Pause keeps its place. Cancel needs two clicks. A space chamber job can't be paused, only stopped.
- RFTools has no off switch: off is a redstone mode, so a lever that changes next to a paused builder can start it again.

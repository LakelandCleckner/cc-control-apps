# powah: Powah control app for the Menu Terminal

Watches and controls Powah reactors, generators, cells and the energizing orb. Runs alone (`powah`) or inside `home`. Settings are kept in `powah.sys`.

![The Reactors page](images/powah.png)

## Requirements
- Powah
- **CC Machines** 1.1.0 or newer on the server, for the controls
- **CC Menus** (Menu Terminal, server and clients), CC: Tweaked, and `panelkit.lua` next to the app
- Advanced Peripherals: reads the Powah blocks, and an RS Bridge or ME Bridge feeds them from storage

## What it does
- Tabs: Overview, Reactors, Generators, Storage, Orb and the rest, Settings.
- Without CC Machines 1.1.0: reading, feeding, items, tanks, ender cell channels.
- With it: on/off, redstone mode, Save fuel (Powah's Auto Mode), sides, exact output, Follow storage, orb recipes.
- **Feed**: Best picks the best uraninite, coal, redstone, ice and water from storage and tops them up every 10 seconds. Coldest ice wins. Ice only cools with water in the tank.
- **Follow storage**: reactor or generator stops when the cells are full (95%) and starts again at 50%.
- **Orb recipes**: Craft a number of times, or keep an amount in stock. Nothing goes in unless storage has every ingredient, because an orb never gives ingredients back.
- Several modems on one reactor show as "Same as"; ender blocks sharing a channel are counted once.

## Modems
A normal one fits any side of furnator, magmator, thermo generator, energy cell, ender cell, discharger and outer reactor blocks (not under the bottom middle, that is the core); hopper all but its front; solar panel and orb only underneath; player transmitter only on top. Rods, cables and ender gates need a full-block wired modem.

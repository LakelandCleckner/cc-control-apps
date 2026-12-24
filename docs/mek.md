# mek: Mekanism from the computer

Run `mek` on the computer, then right-click the Menu Terminal. It watches and controls reactors, turbines, machines, generators, tanks and the Digital Miner. Mekanism has its own computer support, so no extra add-on is needed.

![Three pages of the app](images/mek.png)

## Requirements
- Mekanism, optionally Mekanism Generators and Mekanism: More Machine
- **CC Menus** (Menu Terminal, server and clients), CC: Tweaked, and `panelkit.lua` next to the app
- Advanced Peripherals with an RS Bridge or ME Bridge, to send items from storage (optional)

## Setting it up
- Put a **wired modem** on every Mekanism block you want in the app, join it to the computer's cable and right-click the modem so it turns red.
- **Fission and fusion reactors:** put the modem on the reactor's **Logic Adapter**. The port can't start, stop or change the burn rate.
- **Turbine, boiler, induction matrix, SPS and so on:** any valve or port will do.
- Machines whose security is Private or Trusted can be watched but not changed. Set them to **Public**.
- One app per Menu Terminal. `storage` and `mek` both want one, so give `mek` its own and start it with `mek menu_terminal_1` (it remembers).
- With one Menu Terminal on the cable the wall shows it by itself. With two, turn "Show on the wall" on in the last tab of the app you want there.
- `mek startup` starts it whenever the computer boots. If a `startup.lua` is already there, add `shell.run("bg mek")` to it.

## Tabs
1. **Overview**: battery, power in and out, every multiblock, alerts, SCRAM all, all machines off and on.
2. **Multiblocks**: heat, coolant, fuel, waste, burn rate, SCRAM, start, injection rate, dumping, port modes.
3. **Machines**: progress, contents, on and off, redstone, sides, auto-eject, auto-sort, naming. Shift-click Turn off for every machine of that type.
4. **Power**: generators and energy cubes.
5. **Storage**: tanks, bins, QIO, teleporters, cables and the rest.
6. **Digital Miner**: start, stop, reset, radius, heights, filters. Type a name, `#tag` or `@mod` to add a filter.
7. **Safety**: auto-scram, battery rule, chat alerts, wall.

## Items in and out
**Items** on a machine shows your RS or AE2 storage. Click an item to send 64, right-click for 1, shift-click for as many as fit. **Collect** puts the results back in storage; set it to "by itself" to do that every 10 seconds.
- **Without CC Menus 1.3.0:** a hopper pointing into the machine, with a wired modem on the hopper. Under Sides, set the side with the hopper to Input (new machines have every side closed). Click "In" until it shows that hopper. For results, a hopper under the machine (that side on Output) or a chest it ejects into, picked with "Out".
- **With CC Menus 1.3.0 or newer:** nothing to build, both say "direct". The machine's sides don't matter. Speed and energy upgrades can be sent too.

## Fluids and chemicals (CC Menus 1.3.0 or newer)
**Tanks** on a reactor, multiblock, machine or tank: pick the other end on the left (AE2, RS, a tank, another machine), pick the tank on the right, then **Fill** or **Empty**. Type an amount first if you don't want all of it (`5000`, `10k`). For an empty tank with no fixed content add the name: `5000 hydrogen`.
Shift-click Fill or Empty to keep doing it every 5 seconds; `+` or `-` on the tank shows it, shift-click again to stop.
- Fuel goes in only after a second click if coolant is low, waste is high, or the reactor is hot or damaged. A kept-full fuel tank pauses then.
- Coolant can't be taken out of a running reactor.
- Nuclear waste only goes into a Radioactive Waste Barrel. Normal tanks, RS and AE2 refuse it.
- A fusion reactor's hohlraum goes in with Tanks, then Items.

## Safety
Auto-scram is on by default. It stops a fission reactor at 1000 K, below 15% coolant, above 90% waste, when hot coolant is 95% full or at 10% damage. It looks every half second even with the menu closed, **but only while `mek` is running and the computer and reactor are loaded.** Don't let it be the only thing protecting a reactor.
"Auto" on a reactor or generator turns it off at 95% battery and on again at 50%.
Chat alerts need an Advanced Peripherals Chat Box on the cable.

## What Mekanism doesn't let a computer do
Ignite a fusion reactor, unlock a bin, change the miner's area without a reset, craft or place multiblocks.

# mi: Modern Industrialization from the computer

Run `mi` on the computer, then right-click its Menu Terminal. It runs machines, multiblocks and the nuclear reactor. Without the CC Machines add-on it can only look inside machines and move items and tank fluids.

![Four pages of the app](images/mi.png)

## Requirements
- Modern Industrialization, optionally Extended Industrialization and Industrialization Overdrive
- **CC Machines** on the server, for the controls
- **CC Menus** (Menu Terminal, server and clients), CC: Tweaked, and `panelkit.lua` next to the app
- Advanced Peripherals with an RS Bridge or ME Bridge, to send items from storage (optional)

## Setting it up
- Put a **wired modem** on every MI block you want in the app, join it to the computer's cable and right-click it so it turns red.
- **Multiblocks:** a modem on the controller gives status and on/off. Items and fluids go through the hatches, so those need a modem too. The app gives a hatch to the nearest multiblock within 24 blocks; change it under the hatch's Settings ("Of").
- **Nuclear hatches** only open on top, so their modem goes on top.
- One app per Menu Terminal. Give `mi` its own and start it with `mi menu_terminal_1` (it remembers).
- `mi startup` starts it when the computer boots. If a `startup.lua` is already there, add `shell.run("bg mi")` to it.

## Tabs
1. **Overview**: stored EU, power in and out, multiblocks, problems, stop reactors, all machines off and on.
2. **Machines**: progress, contents, on and off, recipes, items, tanks, settings. Shift-click Turn off for every machine of that type.
3. **Multiblocks**: the same, plus size or coil choice. The nuclear reactor has heat, output, fuel rods, coolant and a coloured core map.
4. **Power**: storage units, generators, boilers, transformers.
5. **Hatches, tanks and chests**.
6. **Rules**: reactor auto-stop, battery rule, chat alerts, wall, and whether the add-on is working.

## Recipes and items
- **Recipes**: search, **Lock** the machine to one, **Send 1x** puts the ingredients in from RS or AE2 (shift-click for 16x).
- **Keep..**: type a number and the machine is fed until storage holds that many. Type 0 to stop.
- **Items**: click an item to send 64, right-click for 1, shift-click for as many as fit. **Collect** puts results back; it can also do that by itself.
- **Settings, Slots**: lock a slot to an item or set its limit. Settings also has the output side and auto push.
- **Tanks**: pick a tank on the left, then Fill or Empty. Shift-click to keep doing it. Fluids from RS or AE2 need CC Menus 1.3.0 or newer.

## Reactor auto-stop
On by default. It stops the reactor when any part reaches 90% of the heat it can take, because MI destroys parts that go over. Heat keeps moving after a stop, so leave some room. "Start again" is off by default.
**It only works while `mi` is running and the computer and reactor are loaded.** Don't let it be the only protection.
"Follow battery" on a generator or reactor turns it off at 95% and on again at 50%.

## No off switch
Small boilers, steam water pumps, hatches, tanks and chests can't be switched off. A storage unit that is "off" gives no power.

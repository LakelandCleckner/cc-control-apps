# mobfarm: Mob Grinding Utils from the computer

Run `mobfarm` on the computer, then right-click the Menu Terminal. It runs whole mob farms: spawners, mashers, fans, hoppers, XP. Without the CC Machines add-on it only shows fuel, loot and XP levels and feeds spawners.

![The Farms page](images/mobfarm.png)

## Requirements
- Mob Grinding Utils
- **CC Machines** on the server
- **CC Menus** (Menu Terminal, server and clients), CC: Tweaked, and `panelkit.lua` next to the app
- Advanced Peripherals with an RS Bridge or ME Bridge, to send items from storage (optional)

## Setting it up
- Put a **wired modem** on every spawner, masher, fan, hopper, tank, tap and solidifier, join it to the computer's cable and right-click it so it turns red.
- One app per Menu Terminal: `mobfarm menu_terminal_1` picks one (remembered). `mobfarm startup` starts it when the computer boots.
- Blocks within 24 blocks of each other start out as one farm. Settings on a block moves it to another farm or a new one.

## Tabs
1. **Farms**: Start and Stop for the whole farm, XP stored (points and level), loot, fuel left, taps, solidifiers, and the farm's Rules.
2. **Spawners**: on/off, mob, fuel, mobs per minute, area position.
3. **Mashers and fans**: on/off, upgrades, area.
4. **Hoppers**: loot and XP, what each side pushes out, area position.
5. **XP**: tanks, solidifiers, taps.
6. **Settings**: chat alerts, wall.

Start turns on mashers and fans before the spawners. Stop turns off the spawners first; mashers and fans run on for 15 seconds
to finish what is left (shift-click Stop: everything at once). Shift-click Turn on/off on a block: every block of that kind in the farm.

## Rules (per farm)
- **Fuel**: by hand, from the farm's solidifiers, from RS/AE2 storage through a bridge on the cable, or both. Storage tops a spawner up to 32 when it drops below 16.
- **Stop if full**: stops the farm when a hopper is full of loot or XP and starts it again when there is room. Off by default.
- **Redstone**: levers switch spawners, mashers and fans too, and placing a block beside a masher or fan resets it to its redstone signal. "Undone" (default) puts back what you set in the app within a few seconds. "Wins" leaves it. Blocks never switched from the app are left alone.
- **Run on**, **Taps shut** (taps opened from the app close by themselves), **Show areas**.

## What the mod doesn't let a computer do
Swap spawn eggs, moulds or upgrades, switch a hopper off (only a redstone signal does that), count kills.

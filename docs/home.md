# home: one Menu Terminal for every control app

Right-click the Menu Terminal, pick an app. The icons left of the menu switch between apps; the first one is the home page.

![The home page](images/home.png)

## Requirements
- **CC Menus** (Menu Terminal, server and clients) and CC: Tweaked
- `panelkit.lua` and at least one of the apps in the same folder

## Run it
1. Put the apps, `panelkit.lua`, `invcraft.lua` and `home.lua` in the same folder on one computer.
2. Stop whatever app runs there (hold Ctrl+T) and run `home`.
3. `home startup` also starts it whenever the computer boots. `home menu_terminal_1` picks a certain terminal.

Everything the apps control must be on the cable of this one computer and terminal.
Don't run an app twice, for example `mek` on another computer with the same machines while home runs it here: both would give orders.
Running an app alone on its own computer and terminal still works as before.

## What it does
- Every app runs all the time, also when nobody looks at it: reactor auto-stop, farm rules and the rest keep going. This stops only when home stops, the computer is off or its chunk isn't loaded.
- The home page shows each app's state and alerts. An app that crashes is started again after 5 seconds (60 if it keeps crashing), the others keep running.
- Shift-click an app to turn it off or on. Turning off asks for a second click, because its automatic rules stop too.
- "Opens" picks what a right-click shows: this page or the app you used last. "Wall idle" picks what the wall shows while nobody has the menu open.
- Two players: with CC Menus 1.4.0 or newer everybody has their own app open. With older versions everybody sees the same app, and switching while somebody else is in there needs a second click.
- Settings are in `home.sys`. The apps keep their own settings files.

## Add an app
Put its file next to home.lua and add a line to `homeapps.cfg` there (or to `APPS` in home.lua):

    { { id = "myapp", title = "My app", item = "minecraft:lever", tip = "What it does" } }

`id` is the file name without .lua (or give `file = "x.lua"`), `title` at most 16 characters. The app needs no changes when it is
built like the others: finds the terminal by type `menu_terminal`, calls `setLayout`/`update`, reads `menu_*` events, uses `menuwall` for the wall.
If the terminal has `setLayoutFor` (CC Menus 1.4.0), apps can call `setLayoutFor(player, layout)` to show one player something else. The layout is forgotten when that player leaves the app.

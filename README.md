# CC Control Apps

ComputerCraft programs that run a modded base from one screen: storage, reactors, machines, mob farms, enchanting and more. Right-click a Menu Terminal, pick an app, and use it like any other Minecraft menu.

![The home menu](docs/images/home.png)

## The apps

| Program | For | Also needs | Guide |
|---|---|---|---|
| `home` | one menu that runs all the others | | [home](docs/home.md) |
| `storage` | Refined Storage and AE2: search, craft, bags, chests | Advanced Peripherals | [storage](docs/storage.md) |
| `mek` | Mekanism: reactors, machines, power, tanks, miners | | [mek](docs/mek.md) |
| `mi` | Modern Industrialization, with its nuclear reactor | CC Machines | [mi](docs/mi.md) |
| `eio` | Ender IO: machines, capacitor banks, conduits | CC Machines | [eio](docs/eio.md) |
| `powah` | Powah: reactors, generators, cells, orb | CC Machines, Advanced Peripherals | [powah](docs/powah.md) |
| `ars` | Ars Nouveau: source, rituals, turrets, helpers | CC Machines | [ars](docs/ars.md) |
| `rft` | RFTools and XNet: teleporters, builders, crafters | CC Machines | [rft](docs/rft.md) |
| `mobfarm` | Mob Grinding Utils farms | CC Machines | [mobfarm](docs/mobfarm.md) |
| `apoth` | Apotheosis: enchant, reforge, augment, gems, salvage | CC Apotheosis Tables, Advanced Peripherals | [apoth](docs/apoth.md) |
| `ench` | look up what every enchantment does | | [ench](docs/ench.md) |
| `inv` | the older storage app, for monitor walls | Advanced Peripherals | [inv](docs/inv.md) |

![Mekanism](docs/images/mek.png)

## Requirements

- Minecraft 1.21.1 with NeoForge 21.1
- [CC: Tweaked](https://modrinth.com/mod/cc-tweaked) 1.113 or newer, and an Advanced Computer
- [CC Menus](https://github.com/LakelandCleckner/cc-menus) on the server and every client. Every app except `inv` uses its Menu Terminal. Version 1.4.0 or newer gives each player their own app; 1.6.0 joins Refined Storage and AE2.

Add these for the apps that list them:

- [CC Machines](https://github.com/LakelandCleckner/cc-machines) on the server
- [CC Apotheosis Tables](https://github.com/LakelandCleckner/cc-apotheosis-tables) on the server
- [CC Recipes](https://github.com/LakelandCleckner/cc-recipes) on the server, for turtle crafting in `storage` and `inv`
- [Advanced Peripherals](https://modrinth.com/mod/advancedperipherals) for the RS Bridge, ME Bridge, Inventory Manager and Chat Box
- [Tom's Peripherals](https://modrinth.com/mod/toms-peripherals) for a monitor wall that mirrors the menu (optional)

Each guide lists exactly what that app needs.

## Installing

1. Put a **Menu Terminal** next to an Advanced Computer, or on its cable.
2. Copy the files you want from `apps/` to the computer. All apps go in the same folder. You always need `panelkit.lua` for the control apps, and `invcraft.lua` for `storage`.
3. Run `home`, or one app by its name. `home startup` also starts it whenever the computer boots.
4. Put a wired modem on every block an app should control, connect it with networking cable, and right-click the modem so it turns red.

You can fetch files from inside the game when the server allows HTTP:

```
wget https://raw.githubusercontent.com/LakelandCleckner/cc-control-apps/main/apps/home.lua
wget https://raw.githubusercontent.com/LakelandCleckner/cc-control-apps/main/apps/panelkit.lua
wget https://raw.githubusercontent.com/LakelandCleckner/cc-control-apps/main/apps/mek.lua
```

## Before you rely on it

The apps can stop a reactor that gets too hot, pause farms and follow your battery, but only while the program runs and its chunk is loaded. Don't let that be the only thing protecting a reactor.

`storage` and `inv` have been used on a modded server. The other apps were tested mostly in a simulator or on a small test server, so expect a rough edge here and there.

## Making your own

`panelkit.lua` is the shared toolkit behind the control apps: lists, detail panels, buttons, background jobs. [docs/panelkit.md](docs/panelkit.md) explains it, and [docs/home.md](docs/home.md#add-an-app) shows how to add your program to the home menu.

| Folder | |
|---|---|
| `apps/` | the programs, all for one folder on the computer |
| `inv/` | the older monitor wall app |
| `docs/` | a guide per app |
| `tools/` | scripts that build tooltip texts from your own mod jars |

## Credits

Made by [LakelandCleckner](https://github.com/LakelandCleckner).

These programs control or build on:

- [CC: Tweaked](https://modrinth.com/mod/cc-tweaked) by SquidDev and contributors, based on ComputerCraft by dan200
- [Advanced Peripherals](https://modrinth.com/mod/advancedperipherals) by Srendi (seniorendi), SirEdvin, zyxkad and contributors
- [Tom's Peripherals](https://modrinth.com/mod/toms-peripherals) by tom5454
- [Refined Storage](https://modrinth.com/mod/refined-storage) by raoulvdberge and the Refined Mods team
- [Applied Energistics 2](https://modrinth.com/mod/ae2) by the Applied Energistics team
- [Mekanism](https://modrinth.com/mod/mekanism) by the Mekanism team (aidancbrady, pupnewfster, thiakil and others)
- [Modern Industrialization](https://modrinth.com/mod/modern-industrialization) by Azercoco and Technici4n
- [Extended Industrialization](https://modrinth.com/mod/extended-industrialization) by Swedz
- [Industrialization Overdrive](https://modrinth.com/mod/industrialization-overdrive) by WhitePhantom
- [Ender IO](https://modrinth.com/mod/enderio) by Team Ender IO
- [Powah!](https://modrinth.com/mod/powah) by owmii, now maintained by Technici4n
- [Ars Nouveau](https://modrinth.com/mod/ars-nouveau) by baileyholl
- [RFTools](https://modrinth.com/mod/rftools-base), [XNet](https://modrinth.com/mod/xnet) and [McJtyLib](https://modrinth.com/mod/mcjtylib) by McJty
- [Mob Grinding Utils](https://www.curseforge.com/minecraft/mc-mods/mob-grinding-utils) by vadis365
- [Apotheosis](https://modrinth.com/mod/apotheosis), [Apothic Enchanting](https://modrinth.com/mod/apothic-enchanting) and [Placebo](https://modrinth.com/mod/placebo) by Shadows_of_Fire
- [Curios API](https://modrinth.com/mod/curios) by TheIllusiveC4

All of them belong to their authors. None of their code is included here. The screenshots show item icons from those mods and Minecraft. This project is not affiliated with or endorsed by them.

## License

[MIT](LICENSE)

# storage: item storage on a Menu Terminal

One screen for a Refined Storage or Applied Energistics 2 system, or both as one: search, crafting, auto crafting, armor and curios, backpacks and chests.

![Filters and search](images/storage-filters.png)

## Requirements
- **CC Menus** (Menu Terminal, server and clients) and CC: Tweaked
- Advanced Peripherals with an **RS Bridge** (Refined Storage 2) and/or an **ME Bridge** (AE2)
- `storage.lua` and `invcraft.lua` in the same folder

Optional:
- An Advanced Peripherals **Inventory Manager** with a bound Memory Card for each player: armor and curios, bags, taking items out of your inventory
- **CC Recipes** on the server and a Crafting Turtle: crafts anything with a crafting table recipe, see [crafter.md](crafter.md)
- Tom's Peripherals: a wall of monitors that mirrors the menu
- CC Menus 1.6.0: Refined Storage and AE2 used as one storage

## Setting it up
Put the Menu Terminal, the bridges, the Inventory Managers and the turtle on one cable, each with a wired modem that is switched on (red). Then run `storage`. `storage startup` also starts it whenever the computer boots.

`storage.cfg` is optional: `{ rows = 5 }` sets the number of storage rows, 5 to 8.

## Tabs
1. **Storage**: every item, next to your inventory.
2. **Crafting grid**: a real 3x3 grid that JEI's + fills from your inventory, your backpacks and storage.
3. **Auto craft**: pick an item and an amount. It uses the turtle or a Refined Storage / AE2 pattern, and shows what is missing.
4. **Armor and curios**
5. **Bags and chests**: opens backpacks and shulker boxes you carry, and any chest on the cable. Empty asks twice.

## Searching
| type | finds |
|---|---|
| `iron` | name or id |
| `@mekanism` | mod |
| `#sharpness` | text in the tooltip |
| `$ingots` | item tag |
| `!epic` | Apotheosis rarity, or gem purity (`!perfect`) |
| `-word` | leaves it out |
| `gold\|iron` | either one |

The Filter button has Type, Rarity, Mod and More. Active filters show as chips above the grid; click one to remove it.

## Refined Storage and AE2 together
With both bridges on the cable and CC Menus 1.6.0, both systems show as one list. The button by the search box switches between All, RS and AE2. Shift-click it to choose which system gets items that neither has yet.

Middle-click an item, or press **Where**, to see how many are in each system and in which drive, slot or chest.

## Good to know
- A move that fails goes back to where it came from, else to you or to storage. If nothing has room, the items wait in the terminal's buffer and are tried again.
- Run only one storage program at a time on a computer.
- Stacked shulker boxes and the backpack of the Backpacked mod can't be opened.

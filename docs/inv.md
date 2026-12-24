# inv: storage on a monitor wall

The older storage app. It draws on a wall of Tom's Peripherals monitors, on the computer and on normal monitors, and doesn't need CC Menus. For new set-ups use [`storage`](storage.md), which is faster and works like a normal Minecraft menu.

## Requirements
- CC: Tweaked, and an Advanced Computer
- Advanced Peripherals: an **RS Bridge** (Refined Storage 2) and one **Inventory Manager** with a bound Memory Card per player
- The four files in `inv/` plus `apps/invcraft.lua`, in one folder

Optional:
- Tom's Peripherals: a GPU touching the computer, with a flat wall of its monitors touching the GPU (4 wide and 3 tall is a good size), and its keyboard
- **Tom's Wall Viewer**: opens the wall full screen with typing, scrolling and tooltips, and exports item icons with `/tmicons`
- **CC Recipes** and a Crafting Turtle, see [crafter.md](crafter.md)
- **CC Apotheosis Tables**: the Enchant tab
- `tips.lua`, see [tooltips.md](tooltips.md)

## Using it
Run `inv`. `inv startup` also starts it on boot. Settings are kept in `inv.cfg`.

- **Storage**: search and take items. `@mod`, `#tag`, `$rarity` and plain words can be combined.
- **Me**: your inventory, backpacks, curios and chests on the cable.
- **Craft**: turtle crafting and Refined Storage patterns.
- **Jobs**: running crafts, with cancel and retry.
- **Enchant**: the Apotheosis tables.

A tap selects an item. To move it, press **Pick up** and tap the slot where it should go.

For icons, run `/tmicons` in the game and copy the folder `tm_icons` to the computer's folder as `icons`. Raise `computer_space_limit` in CC: Tweaked's server config first; the icons of a large pack need up to 100 MB.

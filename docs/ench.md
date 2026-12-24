# ench: enchantment browser

Looks up every enchantment on a Menu Terminal: by gear, by what it does, by mod, or by typing. The panel shows what each level gives, the maximum level, conflicts, what it goes on and how to get it. It only shows things and changes nothing in the world.

## Requirements
- **CC Menus** (Menu Terminal, server and clients) and CC: Tweaked
- `panelkit.lua` and `enchdata.lua` next to the app

## Using it
Run `ench`, or `ench menu_terminal_1` to pick a terminal, or open it from `home`.

- Words match name, description, gear and mod. `@tombstone` searches the mod only.
- "5+" in a table means that higher levels add nothing.

## The data is for one pack
`enchdata.lua` lists 163 enchantments of a pack based on All the Mods 10 (Minecraft 1.21.1). The maximum levels follow that server's Apothic Enchanting config, so they can differ from yours. Protection is listed at 2.5% per point with an 85% cap, which is how Apothic Attributes works, not vanilla.

To fit another pack, edit the entries in `enchdata.lua`:

| field | meaning |
|---|---|
| `id`, `n`, `m`, `d` | id, name, mod, description |
| `on`, `g`, `k` | what it goes on in words, gear groups, kinds |
| `max`, `was`, `loot` | maximum level, the original maximum, highest level in loot |
| `c`, `r` | column titles, and one row per level |
| `no` | numbers of the entries it can't be combined with |
| `src`, `note` | how to get it, extra information |

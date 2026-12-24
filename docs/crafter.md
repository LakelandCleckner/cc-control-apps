# The turtle crafter

`storage` and the older `inv` can craft anything that has a crafting table recipe. The computer plans the whole chain, sub-parts included, and a Crafting Turtle does the crafting.

## Requirements
- **CC Recipes** on the server. It gives computers the recipe list and holds the turtle program `invcrafter`.
- A Crafting Turtle (a turtle with a crafting table)
- `invcraft.lua` next to the app
- An RS Bridge or ME Bridge that is on the same cable as the turtle

## Setting it up
1. Put a wired modem on the turtle, connect it to the computer's cable and right-click the modem so it turns red.
2. Put a wired modem on the bridge too. A bridge that only touches the computer can't reach a turtle on the cable.
3. Open the turtle, leave its slots empty, and run `invcrafter startup`. It starts now and on every boot. It needs no fuel.
4. Start the app again.

Only crafting table recipes work this way. Furnaces and other machines need patterns in your storage system.

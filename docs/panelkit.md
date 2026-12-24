# Building another app with panelkit
`panelkit.lua` holds everything in `mek.lua` that isn't about Mekanism. `local K = require("panelkit")`, then:
- `K.new{id=, title=, terminal=}` makes the app; `app:connect()` finds a free Menu Terminal.
- `app:add / label / button` build widgets, `app:set(id, {...})` changes them, `app:flush()` sends only what someone can see.
- `app:pane(prefix, page)` gives the list on the left and details on the right: `rows`, `head`, `lines`, `editor`, `value`, `acts`.
- `app:push(queue, key, fn)` with `app:worker(queue)` keeps slow calls off the event loop. `K.together(jobs)` runs calls in parallel.
- `app:events{tab=, button=, text=, net=}` and `app:wall()` go in one `parallel.waitForAny`; see the end of `mek.lua`.
- `K.fit, wrap, short, pretty, words, time, load, save, names` are the text and file helpers.

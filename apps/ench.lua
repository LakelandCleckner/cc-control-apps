-- ench: look up every enchantment on this server, on a Menu Terminal (cc_menus). By gear, by what it does, by mod, or by typing.
-- One entry per enchantment; the panel on the right shows what each level gives. Read only, it changes nothing in the world.
-- Needs next to it: enchdata.lua (the enchantments, edit it for your own pack), panelkit.lua, menuwall.lua for the wall.
-- Run:  ench [name of the menu terminal]        or from the home menu
local VERSION = "1.0.0"
local K = require("panelkit")
local DATA = require("enchdata")
local C, NIL = K.C, K.NIL
local LX, LW, RX, RW = 5, 118, 127, 126      -- left list, right panel (21 characters)
local CATS, ROWS, LINES = 9, 11, 13          -- groups per page, enchantments per page, detail lines per page
local app = K.new { id = "ench", title = "Enchantments", width = 256, height = 192, terminal = (...) }

---------------------------------------------------------------- the data, sorted by name
local LIST, MOD, KIND = DATA.list, {}, {}
for _, m in ipairs(DATA.mods) do MOD[m[1]] = m[2] end
for _, k in ipairs(DATA.kinds) do KIND[k[1]] = k[2] end
local GEAR = {}
for _, g in ipairs(DATA.gear) do GEAR[g[1]] = g[2]:lower() end
for _, e in ipairs(LIST) do
  local gear = {}
  for g in (e.g or ""):gmatch("%S+") do gear[#gear + 1] = GEAR[g] end
  e.fits = table.concat(gear, " ")
  e.g, e.k, e.d, e.no = " " .. (e.g or "") .. " ", " " .. e.k .. " ", e.d or "", e.no or {}
  local kinds = {}
  for k in e.k:gmatch("%S+") do kinds[#kinds + 1] = KIND[k] end
  e.find = (e.n .. " " .. e.d .. " " .. e.on .. " " .. table.concat(kinds, " ") .. " " .. (e.note or "") .. (e.curse and " curse" or "")):lower()
  e.mod = (MOD[e.m] .. " " .. e.m):lower()
end
local BYNAME = {}
for i, e in ipairs(LIST) do BYNAME[i] = e end
table.sort(BYNAME, function(a, b) if a.n ~= b.n then return a.n < b.n end return a.id < b.id end)

local function all(fits)
  local out = {}
  for _, e in ipairs(BYNAME) do if fits(e) then out[#out + 1] = e end end
  return out
end
-- groups: { title, item, list }
local function groups(defs, fits, short)
  local out = {}
  for _, d in ipairs(defs) do out[#out + 1] = { title = short and d[4] or d[2], full = d[2], item = d[3], list = all(function(e) return fits(e, d[1]) end) } end
  return out
end
local TABS = {
  { groups = groups(DATA.gear, function(e, k) return e.g:find(" " .. k .. " ", 1, true) ~= nil end) },
  { groups = groups(DATA.kinds, function(e, k) return e.k:find(" " .. k .. " ", 1, true) ~= nil end) },
  { groups = groups(DATA.mods, function(e, k) return e.m == k end, true) },
  { list = BYNAME, search = "" } }
for i, t in ipairs(TABS) do t.n, t.at, t.catAt, t.page = i, 1, 1, 1 end

-- every word has to be somewhere; @word looks at the mod only. Names that start with it come first, things that merely fit the gear last.
local function search(text)
  local words = {}
  for w in text:lower():gmatch("%S+") do words[#words + 1] = w end
  if #words == 0 then return BYNAME end
  local rank, out = {}, {}
  for _, e in ipairs(BYNAME) do
    local ok, name, r = true, e.n:lower(), 3
    for _, w in ipairs(words) do
      if w:sub(1, 1) == "@" then ok = ok and e.mod:find(w:sub(2), 1, true) ~= nil
      else
        local here = e.find:find(w, 1, true) or e.mod:find(w, 1, true)
        ok = ok and (here or e.fits:find(w, 1, true)) ~= nil
        if not here then r = math.max(r, 4)
        elseif name:sub(1, #w) == w then r = 1 elseif name:find(w, 1, true) then r = math.min(r, 2) end
      end
    end
    if ok then rank[e], out[#out + 1] = r, e end
  end
  table.sort(out, function(a, b) if rank[a] ~= rank[b] then return rank[a] < rank[b] end if a.n ~= b.n then return a.n < b.n end return a.id < b.id end)
  return out
end

---------------------------------------------------------------- the details, as lines: { text=, color= } or { cells = { {x, text}... }, color=, head= }
local function rowsOf(e)          -- levels that change nothing any more become one row, "5+"
  local out, last = {}, #e.r
  while last > 1 and table.concat(e.r[last], "|") == table.concat(e.r[last - 1], "|") do last = last - 1 end
  for l = 1, last do out[l] = { l == last and l < #e.r and l .. "+" or tostring(l), table.unpack(e.r[l]) } end
  return out
end
local function tableOf(e)
  local rows, head = rowsOf(e), { "Lv", table.unpack(e.c) }
  local w = {}
  for c = 1, #head do
    w[c] = #head[c]
    for _, r in ipairs(rows) do w[c] = math.max(w[c], #r[c]) end
  end
  local one = 0
  for c = 1, #head do one = one + w[c] + 1 end           -- characters, with a space after each column
  local sides = (#rows > 6 and one * 2 - 1 <= math.floor(RW / 6)) and 2 or 1
  local per = math.ceil(#rows / sides)
  local function line(at)
    local cells = {}
    for s = 0, sides - 1 do
      local r, x = at == 0 and head or rows[at + s * per], s * (math.floor(RW / 6) - one + 1)
      if at == 0 and s == 1 and not rows[per + 1] then r = nil end
      for c = 1, r and #head or 0 do cells[#cells + 1] = { x * 6, r[c], c == 1 }; x = x + w[c] + 1 end
    end
    return { cells = cells, head = at == 0 }
  end
  local out = {}
  for i = 0, per do out[#out + 1] = line(i) end
  return out
end
local function pagesOf(e)
  if e.pages then return e.pages end
  local function text(out, s, color) for _, l in ipairs(K.wrap(s, RW)) do out[#out + 1] = { text = l, color = color } end end
  local a, b = {}, {}
  text(a, e.d, C.text)
  if e.max == 1 and not e.r then text(a, "Only one level.", C.blue)
  else text(a, "Max level " .. e.max .. (e.was and ", was " .. e.was or ""), C.blue) end
  if e.r then for _, l in ipairs(tableOf(e)) do a[#a + 1] = l end end
  if e.note then text(a, e.note, C.dim) end
  local function part(title, list)
    b[#b + 1] = { text = title, color = C.gold, keep = true }
    for _, s in ipairs(list) do text(b, s, C.text) end
  end
  part("Goes on", { e.on .. "." .. (e.first and " The table only offers it on: " .. e.first:lower() .. ". Use an anvil for the rest." or "") })
  if #e.no > 0 then
    local names = {}
    for _, i in ipairs(e.no) do names[#names + 1] = LIST[i].n end
    table.sort(names)
    part("Not together with", { table.concat(names, ", ") })
  end
  local src = {}
  for i, s in ipairs(e.src) do src[i] = (#e.src > 1 and "- " or "") .. s end
  if e.loot then src[#src + 1] = "Loot and trades stop at level " .. e.loot .. "." end
  part("How to get it", src)
  -- on pages; a table that goes on gets its column titles again
  local pages, page, head = {}, {}, nil
  local function turn() pages[#pages + 1] = page; page = {} end
  local function put(list)
    for i, l in ipairs(list) do
      if #page >= LINES or l.keep and #page >= LINES - 1 then
        turn()
        if l.cells and not l.head and head then page[1] = head end
      end
      if l.head then head = l end
      page[#page + 1] = l
    end
  end
  put(a)
  if #page + #b > LINES then turn() end
  put(b)
  turn()
  e.pages = pages
  return pages
end

local INTRO = { #LIST .. " enchantments, as set up on this server.", "Pick a group on the left, or type in the last tab.", "Damage: 2 is one heart.", "Lv is the level. 5+ means higher levels add nothing." }

---------------------------------------------------------------- drawing
local function drawList(t)
  local p = "p" .. t.n
  local inCats = t.groups and not t.cat
  local list = inCats and t.groups or t.cat and t.cat.list or t.list
  local per = inCats and CATS or ROWS
  local pages = math.max(1, math.ceil(#list / per))
  local at = math.max(1, math.min(inCats and t.catAt or t.at, pages))
  if inCats then t.catAt = at else t.at = at end
  t.pages, t.shown = pages, {}
  for i = 1, t.groups and CATS or 0 do
    local g = inCats and list[(at - 1) * per + i]
    app:set(p .. "cat" .. i, { visible = g and true or false, text = g and g.title or "", item = g and g.item or NIL, tooltip = g and { g.full, #g.list .. (#g.list == 1 and " enchantment" or " enchantments") } or NIL })
    if g then t.shown[i] = g end
  end
  for i = 1, ROWS do
    local e = not inCats and list[(at - 1) * per + i]
    local on = e and e == t.sel
    app:set(p .. "led" .. i, { visible = e and true or false, color = on and C.gold or e and e.curse and C.bad or 0x555555 })
    app:set(p .. "row" .. i, { visible = e and true or false, text = e and K.fit((on and ">" or "") .. e.n, LW - 6) or "",
      tooltip = e and { e.n .. (e.curse and " (curse)" or ""), MOD[e.m], table.unpack(K.wrap(e.d, 240)) } or NIL })
    if e then t.shown[i] = e end
  end
  if t.groups then app:set(p .. "back", { visible = not inCats, text = t.cat and "< " .. t.cat.title .. (#t.cat.title < 15 and " " .. #t.cat.list or "") or "" }) end
  app:set(p .. "none", { text = #list == 0 and "Nothing found" or "" })
  app:set(p .. "prev", { visible = pages > 1, enabled = at > 1 })
  app:set(p .. "next", { visible = pages > 1, enabled = at < pages })
  app:set(p .. "page", { text = pages > 1 and at .. "/" .. pages or "" })
end
local function drawInfo(t)
  local p, e = "p" .. t.n, t.sel
  local lines, pages = {}, 1
  if e then
    local all = pagesOf(e)
    pages = #all
    t.page = math.max(1, math.min(t.page, pages))
    lines = all[t.page]
  else
    for _, s in ipairs(t.groups and INTRO or {}) do
      for _, l in ipairs(K.wrap(s, RW)) do lines[#lines + 1] = { text = l, color = C.dim } end
    end
  end
  app:set(p .. "name", { text = K.fit(e and e.n or t.groups and "Enchantments" or "", RW), color = e and e.curse and C.bad or C.gold, tooltip = e and #e.n > 21 and { e.n } or NIL })
  app:set(p .. "mod", { text = K.fit(e and MOD[e.m] .. (e.curse and #MOD[e.m] < 14 and ", curse" or "") or "", RW) })
  for i = 1, LINES do
    local l = lines[i] or {}
    app:set(p .. "l" .. i, { visible = l.text ~= nil, text = l.text or "", color = l.color or C.text })
    for c = 1, 6 do
      local x = l.cells and l.cells[c]
      app:set(p .. "l" .. i .. "c" .. c, { visible = x ~= nil, x = RX + (x and x[1] or 0), w = x and #x[2] * 6 or 6, text = x and x[2] or "", color = (l.head or x and x[3]) and C.dim or C.good })
    end
  end
  app:set(p .. "back2", { visible = pages > 1, enabled = t.page > 1 })
  app:set(p .. "more", { visible = pages > 1, enabled = t.page < pages })
  app:set(p .. "pages", { text = pages > 1 and t.page .. "/" .. pages or "" })
end
local function draw(t) drawList(t); drawInfo(t) end
local function select(t, e)
  t.sel, t.page = e, 1
  draw(t)
end

---------------------------------------------------------------- input
local function onButton(id, who, shift)
  local n, what, i = id:match("^p(%d)(%a+)(%d*)$")
  local t = TABS[tonumber(n)]
  if not t then return end
  i = tonumber(i)
  if what == "cat" and not t.cat and t.shown[i] then
    t.cat, t.at = t.shown[i], 1
    select(t, t.cat.list[1])
  elseif what == "row" and t.shown[i] and t.shown[i].id then select(t, t.shown[i])
  elseif what == "back" and i == nil then t.cat = nil; select(t, nil)
  elseif what == "back" then t.page = t.page - 1; drawInfo(t)
  elseif what == "more" then t.page = t.page + 1; drawInfo(t)
  elseif what == "prev" or what == "next" then
    local d = (what == "next" and 1 or -1) * (shift and 5 or 1)
    if t.groups and not t.cat then t.catAt = t.catAt + d else t.at = t.at + d end
    drawList(t)
  end
end
local function onSearch(text)
  local t = TABS[4]
  text = tostring(text or "")
  if text == t.search then return end
  t.search, t.at = text, 1
  t.list = search(text)
  local keep = false
  for _, e in ipairs(t.list) do keep = keep or e == t.sel end
  if not keep or text ~= "" then t.sel, t.page = t.list[1], 1 end
  draw(t)
end

---------------------------------------------------------------- start
print("ench " .. VERSION)
do
  local ok, why = app:connect()
  if not ok then error(why, 0) end
end
app:add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 26, color = 0x7A4FA3, tabs = {
  { item = "minecraft:diamond_chestplate", tooltip = "By gear" },
  { item = "minecraft:blaze_powder", tooltip = "By what they do" },
  { item = "minecraft:bookshelf", tooltip = "By mod" },
  { item = "minecraft:spyglass", tooltip = "All of them, with search" } } }
for n, title in ipairs { "By gear", "By what they do", "By mod", "Search all" } do
  local p = "p" .. n
  app:label(p .. "title", n, 127, 7, 126, title, C.dim)
  if n < 4 then
    for i = 1, CATS do app:button(p .. "cat" .. i, n, LX, 22 + (i - 1) * 17, LW, 16).visible = false end
    app:button(p .. "back", n, LX, 22, LW, 13, "<", { "Back to the groups" })
  else
    app:add { type = "textbox", id = "q", page = n, x = LX, y = 22, w = LW, h = 13, text = "", maxLength = 60, placeholder = "Search",
      tooltip = { "Name, what it does or gear: smite, fire, boots", "@ for a mod: @tombstone", "More words narrow it down: @spartan damage" } }
  end
  for i = 1, ROWS do
    local y = 37 + (i - 1) * 12
    app:add { type = "rect", id = p .. "led" .. i, page = n, x = LX, y = y, w = 3, h = 11, color = C.dim, visible = false }
    app:button(p .. "row" .. i, n, LX + 4, y, LW - 4, 12).visible = false
  end
  app:label(p .. "none", n, LX, 40, LW, "", C.dim)
  local tip = { "Shift: 5 pages" }
  app:button(p .. "prev", n, LX, 176, 20, 13, "<", tip)
  app:add { type = "label", id = p .. "page", page = n, x = 27, y = 179, w = 74, h = 10, align = "center", text = "", color = C.dim }
  app:button(p .. "next", n, 103, 176, 20, 13, ">", tip)
  app:label(p .. "name", n, RX, 22, RW, "", C.gold)
  app:label(p .. "mod", n, RX, 32, RW, "", C.dim)
  for i = 1, LINES do
    local y = 44 + (i - 1) * 10
    app:label(p .. "l" .. i, n, RX, y, RW, "")
    for c = 1, 6 do app:label(p .. "l" .. i .. "c" .. c, n, RX, y, 6, "").visible = false end
  end
  app:button(p .. "back2", n, RX, 176, 20, 13, "<")
  app:add { type = "label", id = p .. "pages", page = n, x = 149, y = 179, w = 38, h = 10, align = "center", text = "", color = C.dim }
  app:button(p .. "more", n, 189, 176, 64, 13, "More >", { "The rest: more levels, what it goes on,", "what it clashes with, how to get it" })
end
TABS[4].sel = BYNAME[1]
for _, t in ipairs(TABS) do draw(t) end
-- one app per wall: only take it unasked when this is the only Menu Terminal around
app.wallOn = #K.names("menu_terminal") == 1 and peripheral.find("tm_gpu") ~= nil
app:push("main", "start", function() app.dirty = true end)
print("Ready on " .. app.TN .. ". Right-click it.")
print(#LIST .. " enchantments")

parallel.waitForAny(
  function() app:worker("main") end,
  function() app:events {
    tab = function() end,
    button = onButton,
    text = function(id, who, text) if id == "q" then onSearch(text) end end,
    net = function() app:connect() end } end,
  function()                      -- while typing
    while true do
      local _, term, id, _, text = os.pullEvent("menu_text")
      if term == app.TN and id == "q" then app:push("main", "search", function() onSearch(text) end) end
    end
  end,
  function() app:wall() end)

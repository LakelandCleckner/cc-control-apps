-- apoth: the Apotheosis tables on a Menu Terminal: enchant, reforge, augment, cut gems, salvage.
--   apoth                    run it (or from the home menu)
--   apoth menu_terminal_1    run it on that Menu Terminal
--   apoth startup            run it, and start it whenever this computer boots
-- Needs on one cable: Menu Terminal (cc_menus 1.3.0 or newer), RS Bridge and/or ME Bridge, and the tables, each with a wired modem.
-- Files next to it: panelkit.lua, menuwall.lua, tips.lua (affix, gem and enchantment texts, optional). Settings: apoth.sys
--
-- Rules that keep gear safe (see docs/apoth.md):
--   * gear and materials go straight between storage and a table, never through the terminal's buffer
--   * a button only does what was on the screen when it was clicked: choices are read again first
--   * Salvage needs two clicks and only breaks down exactly what the first click listed
local VERSION = "1.0.1"
local DIR = fs.getDir(shell.getRunningProgram())
local K = require("panelkit")
local C, NIL = K.C, K.NIL

local arg1 = ...
if arg1 == "startup" then
  arg1 = nil
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "apoth") .. '")\n'); f.close()
    print("apoth will start on boot")
  end
end

local SAVE = fs.combine(DIR, "apoth.sys")
local cfg = K.load(SAVE, {})

---------------------------------------------------------------- what there is
-- One page per table. m = what is known about it: d data, err, sig, by = whose level and choices are shown.
local MODES = {
  { id = "ench",  what = "enchanting table",  ptype = "apoth_enchanting_table",  slots = 2, fill = { "minecraft:lapis_lazuli", 64, 2 } },
  { id = "forge", what = "reforging table",   ptype = "apoth_reforging_table",   slots = 3, fill = { "apotheosis:sigil_of_rebirth", 16, 3 } },
  { id = "aug",   what = "augmenting table",  ptype = "apoth_augmenting_table",  slots = 2, fill = { "apotheosis:sigil_of_enhancement", 16, 2 } },
  { id = "gem",   what = "gem cutting table", ptype = "apoth_gem_cutting_table", slots = 4 },
  { id = "salv",  what = "salvaging table",   match = "salvaging_table" },
}
local M = {}
for i, m in ipairs(MODES) do m.page = i; M[m.id] = m end
local STORE = 6                    -- page number of the storage grid
local ROW = 12                     -- buffer slots 1-12 = the Salvage row. 13-27 belong to the storage app
local LAPIS, DUST, GEM = "minecraft:lapis_lazuli", "apotheosis:gem_dust", "apotheosis:gem"
-- rarity materials, cheapest first. gem = only gem cutting takes it
local MATS = {
  { r = "Common",   n = "Scrap metal",       id = "apotheosis:mysterious_scrap_metal" },
  { r = "Uncommon", n = "Timeworn fabric",   id = "apotheosis:timeworn_fabric" },
  { r = "Rare",     n = "Crystal shard",     id = "apotheosis:luminous_crystal_shard" },
  { r = "Epic",     n = "Arcane sands",      id = "apotheosis:arcane_sands" },
  { r = "Mythic",   n = "Godforged pearl",   id = "apotheosis:godforged_pearl" },
  { r = "Ancient",  n = "Ancient material",  id = "ao_apotheotic_port:ancient_material" },
  { r = "Artifact", n = "Artifact material", id = "ao_apotheotic_port:artifact_material" },
  { r = "Heirloom", n = "Heirloom material", id = "ao_apotheotic_port:heirloom_material", gem = true },
  { r = "Esoteric", n = "Esoteric material", id = "ao_apotheotic_port:esoteric_material", gem = true },
}
local RCOLOR = { common = 0xC8C8C8, uncommon = 0x3EE85B, rare = 0x6F93FF, epic = 0xD05FF0, mythic = 0xF08A1E,
  ancient = 0xB8E4FF, artifact = 0xFF6A60, heirloom = 0xF4F0E4, esoteric = 0xB07AF0 }
local RANK = { common = 1, uncommon = 2, rare = 3, epic = 4, mythic = 5, ancient = 6, artifact = 7, heirloom = 8, esoteric = 9 }
-- what cutting a gem of this purity costs (Apotheosis 8.9.0 recipes; only shown, the table itself decides)
local COST = {
  cracked  = { 1, "3 scrap metal or 1 timeworn fabric" },
  chipped  = { 3, "9 scrap metal, 3 timeworn fabric or 1 crystal shard" },
  flawed   = { 5, "27 scrap metal, 9 timeworn fabric, 3 crystal shard or 1 arcane sands" },
  normal   = { 7, "27 timeworn fabric, 9 crystal shard, 3 arcane sands or 1 godforged pearl" },
  flawless = { 9, "27 crystal shard, 9 arcane sands or 3 godforged pearl" },
}
local SYSNAME = { rs = "RS", me = "AE2" }

local app = K.new { id = "apoth", title = "Apotheosis", terminal = arg1, msgPx = 81, msgLines = 2 }
local P = {}                       -- P.rs / P.me = bridge names
local S = { sys = "rs", stock = {}, stockAt = {}, row = {}, last = nil }
local function set(id, p) app:set(id, p) end
local function say(t, c) app:say(t, c) end

-- things on a cable only reach things on that cable, things touching the computer only each other
local function near(n) return K.isSide(n) == K.isSide(app.TN) end
local function findType(ptype, match)
  local far
  for _, n in ipairs(peripheral.getNames()) do
    local hit = ptype and peripheral.hasType(n, ptype)
    if match and not hit then hit = n:find(match, 1, true) ~= nil end
    if hit then if near(n) then return n end far = far or n end
  end
  return nil, far
end
local function scan()              -- true if something came or went
  local old = { P.rs, P.me, P.far }
  local farRs, farMe
  P.rs, farRs = findType("rs_bridge")
  P.me, farMe = findType("me_bridge")
  P.far = farRs or farMe
  if cfg.sys and P[cfg.sys] then S.sys = cfg.sys else S.sys = (P.me and not P.rs) and "me" or "rs" end
  local changed = P.rs ~= old[1] or P.me ~= old[2] or P.far ~= old[3]
  for _, m in ipairs(MODES) do
    local n = findType(m.ptype, m.match)
    if n ~= m.name then m.name, m.d, m.sig, m.err, m.has = n, nil, nil, nil, nil; changed = true end
  end
  return changed
end
local function both() return P.rs ~= nil and P.me ~= nil end
local function noBridge() return P.far and "The bridge needs a wired modem on this cable" or "No RS or ME Bridge found" end

---------------------------------------------------------------- texts
local TIPS
do
  local path = fs.combine(DIR, "tips.lua")
  if fs.exists(path) then
    local ok, t = pcall(dofile, path)
    if ok and type(t) == "table" then TIPS = t else printError("tips.lua: " .. tostring(t)) end
  end
end
local function strip(s) return (tostring(s or ""):gsub("^[^:]*:", "")) end
local function clean(s)            -- the client's font symbols arrive here as "?"
  s = K.clean(s):gsub("%[%? *(%d+:%d+)%]", "(every %1)"):gsub("[\128-\255]+", "?")
  return s
end
local function nameOf(it) return it and clean(it.displayName or K.pretty(it.name)) or "?" end
local function fmt(x)
  if math.abs(x - math.floor(x + 0.5)) < 0.05 then return tostring(math.floor(x + 0.5)) end
  return string.format("%.1f", x)
end
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X" }
local function value(v, roll)      -- one number of a text in tips.lua: { from, to, times, kind, step }
  local x = v[1] + (v[2] - v[1]) * math.max(0, tonumber(roll) or 0)
  local st = math.abs(v[5] or 0)
  if st > 0 and v[2] ~= v[1] then x = v[1] + (v[2] > v[1] and 1 or -1) * st * math.floor(math.abs(x - v[1]) / st + 1e-6) end
  if v[4] == "r" then local n = math.floor(x + 1e-6) + 1; return ROMAN[n] or tostring(n) end
  if v[4] == "i" then return tostring(math.floor(x + 1e-6)) end
  if v[4] == "s" then return (x >= 0 and "+" or "-") .. fmt(math.abs(x * v[3])) end
  return fmt(x * v[3])
end
local function template(d, fn)
  local i = 0
  return (tostring(d):gsub("%%s", function() i = i + 1; return fn(i) end):gsub("%%%%", "%%"))
end
-- What an affix does. The server leaves the text of plain stat affixes empty, tips.lua knows those.
local function affixText(a, rarity, roll)
  local t = TIPS and TIPS.A and TIPS.A[a.id]
  local v = t and t.v and t.v[strip(rarity)]
  if t and t.d and (v or not t.v) then return template(t.d, function(i) return v and v[i] and value(v[i], roll or a.roll) or "?" end) end
  local s = not roll and clean(a.description) or ""
  return s ~= "" and s or nil
end
local function affixName(a) return clean(a.name and a.name ~= "" and a.name or K.pretty(strip(a.id):gsub("^.*/", ""))) end
local function affixLine(a, rarity) return affixText(a, rarity) or affixName(a) end
local function rarityName(r) return K.pretty(strip(r)) end
local function itemTip(it, first)  -- everything about a piece of gear
  local tip = { nameOf(it) }
  if first then tip[#tip + 1] = first end
  if it.rarity then tip[#tip + 1] = rarityName(it.rarity) .. (it.sockets and it.sockets > 0 and (", " .. it.sockets .. (it.sockets == 1 and " socket" or " sockets")) or "") end
  for _, a in ipairs(it.affixes or {}) do
    for i, l in ipairs(K.wrap(affixName(a) .. ": " .. (affixText(a, it.rarity) or "") .. string.format(" (%d%%)", math.floor((a.roll or 0) * 100 + 0.5)), 240)) do tip[#tip + 1] = (i > 1 and "  " or "") .. l end
  end
  return tip
end

---------------------------------------------------------------- moving things: storage <-> table, one step, nothing in between
local function bridge(fn, ...)     -- how many moved, and why not
  local n = P[S.sys]
  if not n then return 0, noBridge() end
  local ok, r, err = pcall(peripheral.call, n, fn, ...)
  if not ok then return 0, K.err(r) end
  if type(r) == "table" then return r end
  if err == nil and (r == nil or r == 0) then
    local ok2, on = pcall(peripheral.call, n, S.sys == "me" and "isOnline" or "isConnected")
    if ok2 and on == false then err = SYSNAME[S.sys] .. " has no power or connection" end
  end
  return tonumber(r) or 0, err and tostring(err) or nil
end
local function supply(m, item, n, slot) return bridge("exportItem", m.name, { name = item.name, nbtHash = item.nbt, count = n, toSlot = slot }) end
local function store(m, slot, n) return bridge("importItem", m.name, { fromSlot = slot, count = n }) end
local function listOf(m)
  local ok, l = pcall(peripheral.call, m.name, "list")
  if not ok then return nil, K.err(l) end
  return type(l) == "table" and l or {}
end
local function count(ids)          -- how much of each is in storage (plain items)
  local jobs = {}
  for _, id in ipairs(ids) do jobs[#jobs + 1] = function()
    local r = bridge("getItem", { name = id })
    S.stock[id] = type(r) == "table" and (tonumber(r.count) or 0) or 0
  end end
  K.together(jobs)
end
local WATCH = { ench = { LAPIS }, forge = { M.forge.fill[1] }, aug = { M.aug.fill[1] }, gem = { DUST } }
for _, x in ipairs(MATS) do if not x.gem then table.insert(WATCH.forge, x.id) end table.insert(WATCH.gem, x.id) end
local function stock(id) return S.stock[id] or 0 end

---------------------------------------------------------------- layout: 256x192, 6 px a character
local RX, RW, IY = 171, 81, 113    -- the column right of the inventory
local function build()
  local function btn(id, page, x, y, w, h, text, tip) local b = app:button(id, page, x, y, w, h, text, tip); return b end
  local function hidden(b) b.visible = false; return b end
  app:add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 23, color = 0x4A6FA5, tabs = {
    { item = "minecraft:enchanting_table", tooltip = "Enchant" },
    { item = "apotheosis:reforging_table", tooltip = "Reforge: a new rarity and new affixes" },
    { item = "apotheosis:augmenting_table", tooltip = "Augment: upgrade or swap one affix" },
    { item = "apotheosis:gem_cutting_table", tooltip = "Gem cutting: two gems into a purer one" },
    { item = "apotheosis:salvaging_table", tooltip = "Salvage: gear and gems into materials" },
    { item = "minecraft:chest", tooltip = "Storage: get gear and gems here" } } }
  app:add { type = "slots", id = "inv", source = "player", x = 4, y = IY }
  app:label("msg", nil, RX, 171, RW, "").h = 20
  for _, m in ipairs(MODES) do
    local p, id = m.page, m.id
    app:add { type = "label", id = "who_" .. id, page = p, x = 150, y = 7, w = 102, h = 10, align = "right", text = "", color = C.dim }
    app:add { type = "slots", id = "s_" .. id, page = p, x = 4, y = 21, cols = m.slots or ROW, rows = 1, skip = true }
    for i = 1, 4 do app:label("no" .. i .. "_" .. id, p, 8, 34 + i * 11, 240, "", i == 1 and C.warn or C.dim).visible = false end
    if m.slots then
      local tx = 4 + m.slots * 18 + 5
      app:label("n_" .. id, p, tx, 21, 252 - tx, "", C.gold)
      app:label("i_" .. id, p, tx, 31, 252 - tx, "", C.dim)
    end
  end
  -- 1 enchant: three offers, two lines each
  for i = 1, 3 do
    local y = 42 + (i - 1) * 23
    hidden(btn("eb" .. i, 1, 4, y, 62, 21, ""))
    app:label("ea" .. i, 1, 70, y + 1, 182, "")
    app:label("ec" .. i, 1, 70, y + 11, 182, "", C.dim)
  end
  -- 2 reforge: pick a choice on the left, see it on the right, then Reforge
  for i = 0, 3 do hidden(btn("fb" .. i, 2, 4, 42 + i * 14, 62, 13, i == 0 and "Now" or "")) end
  hidden(btn("fgo", 2, 4, 98, 62, 14, "Reforge"))
  for i = 1, 7 do app:label("fl" .. i, 2, 70, 32 + i * 10, 182, "") end
  local k = 0
  for i, x in ipairs(MATS) do if not x.gem then
    hidden(app:add { type = "button", id = "mat" .. i, page = 2, x = RX + (k % 4) * 20, y = IY + math.floor(k / 4) * 17, w = 19, h = 16, text = "", item = x.id })
    k = k + 1
  end end
  -- 3 augment: affixes on the left, the picked one on the right
  for i = 1, 5 do hidden(btn("al" .. i, 3, 4, 42 + (i - 1) * 14, 128, 13, "")) end
  app:label("an", 3, 137, 42, 115, "", C.gold)
  for i = 1, 3 do app:label("ad" .. i, 3, 137, 42 + i * 10, 115, "") end
  hidden(app:add { type = "bar", id = "aroll", page = 3, x = 137, y = 83, w = 115, h = 10, value = 0, color = 0x3E7BD6, text = "" })
  app:label("am", 3, 137, 94, 115, "", C.dim)
  app:label("ax", 3, 137, 103, 115, "", C.dim)
  hidden(btn("aup", 3, RX, IY, RW, 13, "Upgrade"))
  hidden(btn("are", 3, RX, IY + 14, RW, 13, "Reroll"))
  -- 4 gems
  app:label("gh", 4, 4, 43, 248, "")
  for i = 1, 6 do app:label("gl" .. i, 4, 4, 43 + i * 10, 248, "") end
  hidden(app:add { type = "icon", id = "gicon", page = 4, x = 234, y = 22, item = GEM, frame = true })
  hidden(btn("gfill", 4, RX, IY, RW, 14, "Fill", { "Gets the second gem, dust and", "a material out of storage" }))
  hidden(btn("gcut", 4, RX, IY + 16, RW, 14, "Cut"))
  -- 5 salvage
  for i = 1, 3 do app:label("sl" .. i, 5, 4, 32 + i * 10, 248, "") end
  app:label("st", 5, 4, 76, 248, "", C.gold)
  for i = 1, 12 do hidden(app:add { type = "icon", id = "si" .. i, page = 5, x = 5 + (i - 1) * 20, y = 88, item = "minecraft:air", frame = true }) end
  hidden(btn("sgo", 5, RX, IY, RW, 20, "Salvage"))
  hidden(btn("sback", 5, RX, IY + 22, RW, 14, "Give back", "The row goes back into your inventory"))
  -- the same on every table: more of what it uses up, and everything back into storage
  for _, m in ipairs(MODES) do if m.slots then
    if m.fill then hidden(btn("more_" .. m.id, m.page, RX, IY + (m.id == "ench" and 0 or m.id == "forge" and 34 or 28), RW, m.id == "forge" and 11 or 13, m.id == "ench" and "+ Lapis" or "+ Sigils")) end
    hidden(btn("out_" .. m.id, m.page, RX, IY + (m.id == "ench" and 14 or m.id == "forge" and 46 or m.id == "aug" and 42 or 32), RW, m.id == "forge" and 11 or 13, "To storage", { "Everything in the table goes into storage,", "gear too. Or shift-click it out." }))
  end end
  -- 6 storage
  app:add { type = "textbox", id = "search", page = STORE, x = 150, y = 4, w = 102, h = 14, placeholder = "Search...", jei = true,
    tooltip = { "Words look in the name", "#sharpness  in the tooltip: affixes, enchants", "-iron  without" } }
  hidden(btn("sys", STORE, 225, 4, 27, 14, ""))
  app:add { type = "itemgrid", id = "store", page = STORE, x = 4, y = 21, cols = 13, rows = 5, search = "search", sort = "name", interval = 10 }
  for i, f in ipairs { "All", "Gear", "Gems", "Mats" } do btn("flt" .. i, STORE, RX + (i - 1) % 2 * 41, IY + math.floor((i - 1) / 2) * 16, 40, 14, f) end
  for i, t in ipairs { "Shift-click", "takes it" } do app:label("sh" .. i, STORE, RX, IY + 26 + i * 10, RW, t, C.dim) end
end
local FILTERS = { "", "$minecraft:enchantable/durability|$c:tools|$c:armors", "apotheosis:gem -dust -case -cutting", "$apotheosis:rarity_materials|gem_dust|sigil_of|lapis_lazuli" }
local FTIP = { "Everything", "Weapons, tools and armor", "Apotheosis gems", "Rarity materials, dust, sigils, lapis" }

-- Like panelkit's, but real slots and grids always stay in the layout: adding slots closes and reopens the screen.
function app.flush(self)
  if not (self.dirty and self.T) then return end
  self.dirty = false
  local pages = { [1] = true }
  for _, t in pairs(self.tab) do pages[t] = true end
  local l = { title = self.title, showTitle = false, theme = "dark", width = self.width, height = self.height }
  for _, w in ipairs(self.all) do
    local solid = w.type == "slots" or w.type == "itemgrid" or w.type == "textbox"
    if not w.skip and (solid or (not w.page or pages[w.page]) and w.visible ~= false) then l[#l + 1] = w end
  end
  local ok, err = pcall(self.T.setLayout, l)
  if not ok then self.dirty = true; error(err, 0) end
end

local function place()             -- after scan(): what is there gets its slots, what isn't says what to do
  for _, m in ipairs(MODES) do
    local w, src = app.W["s_" .. m.id], m.name and (m.slots and m.name or "buffer") or nil
    local skip = src == nil or nil
    if w.source ~= src or w.skip ~= skip then w.source, w.skip = src, skip; app.dirty = true end
    local t = m.name and {} or { "No " .. m.what .. " found", "Put a wired modem on it, on the same", "cable as the Menu Terminal, and", "right-click the modem so it turns red." }
    for i = 1, 4 do set("no" .. i .. "_" .. m.id, { visible = t[i] ~= nil, text = t[i] or "" }) end
    if m.slots then
      set("out_" .. m.id, { visible = m.name ~= nil })
      if m.fill then set("more_" .. m.id, { visible = m.name ~= nil }) end
      if not m.name then set("n_" .. m.id, { text = "" }); set("i_" .. m.id, { text = "" }); set("who_" .. m.id, { text = "" }) end
    end
  end
  -- the mod reads AE2 by itself since cc_menus 1.2.0
  local src = P[S.sys]
  set("store", { source = src or NIL, readonly = src == nil or NIL, emptyText = src and NIL or "No storage bridge" })
  set("sys", { visible = both(), text = SYSNAME[S.sys], tooltip = { "Showing " .. SYSNAME[S.sys] .. ".", "Click for " .. SYSNAME[S.sys == "me" and "rs" or "me"] .. ".", "The tables use the same one." } })
  set("search", { w = both() and 73 or 102 })
  for i = 1, 4 do set("flt" .. i, { enabled = (S.flt or 1) ~= i, tooltip = FTIP[i] }) end
  set("store", { filter = FILTERS[S.flt or 1] })
end

---------------------------------------------------------------- drawing
local draw = {}
local function head(m, name, info, color, tip)
  set("n_" .. m.id, { text = K.fit(name, app.W["n_" .. m.id].w), tooltip = tip or NIL })
  set("i_" .. m.id, { text = K.fit(info or "", app.W["i_" .. m.id].w), color = color or C.dim, tooltip = info and #info * 6 > app.W["i_" .. m.id].w and K.wrap(info, 240) or NIL })
  local lvl = m.d and m.d.playerLevel
  set("who_" .. m.id, { text = lvl and K.fit("Lv " .. lvl .. " " .. (m.by or ""), 102) or "", tooltip = lvl and "Whose levels are used, and whose choices are shown" or NIL })
end
local function moreTip(m, what) set("more_" .. m.id, { enabled = P[S.sys] ~= nil, tooltip = { what .. " from storage", K.short(stock(m.fill[1])) .. " in storage" } }) end
local function gearInfo(it)        -- "Epic, 5 affixes, 1 socket"
  if not it.rarity then return "No rarity yet", C.dim end
  local n = #(it.affixes or {})
  return rarityName(it.rarity) .. ", " .. n .. (n == 1 and " affix" or " affixes") .. (it.sockets and it.sockets > 0 and (", " .. it.sockets .. (it.sockets == 1 and " socket" or " sockets")) or ""), RCOLOR[strip(it.rarity)] or C.text
end

function draw.ench()
  local m = M.ench
  local d = m.d or {}
  local st = d.stats
  head(m, d.item and nameOf(d.item) or "Put an item in the first slot",
    st and string.format("Eterna %d Quanta %d%% Arcana %d%%", math.floor(st.eterna or 0), math.floor(st.quanta or 0), math.floor(st.arcana or 0)) or m.err)
  moreTip(m, "Up to 64 lapis")
  local why = d.item and m.err or nil
  for i = 1, 3 do
    local o = m.name and not why and d.options and d.options[i]
    if o then
      local names = {}
      local lapis = o.lapisCost or i
      local tip = { "Needs level " .. (o.level or "?") .. ". Costs " .. lapis .. " lapis and " .. K.short(o.xpCost or 0) .. " XP." }
      for _, e in ipairs(o.enchantments or {}) do
        names[#names + 1] = clean(e.displayName or e.name)
        tip[#tip + 1] = names[#names]
        local t = TIPS and TIPS.E and TIPS.E[e.name]
        if e.name == "apothic_enchanting:infusion" then t = "Turns this item into another one (an infusion recipe)." end
        for _, l in ipairs(t and K.wrap(t, 228) or {}) do tip[#tip + 1] = "  " .. l end
      end
      if not o.allShown then tip[#tip + 1] = "...and more that the table doesn't tell" end
      local w = K.wrap(table.concat(names, ", ") .. (o.allShown and "" or " + more"), 182, 2)
      set("eb" .. i, { visible = true, text = i .. ": Lv " .. (o.level or "?"), enabled = o.canAfford == true, tooltip = tip })
      set("ea" .. i, { text = w[1] or "", color = o.canAfford and C.blue or C.dim, tooltip = tip })
      local second, col = w[2], o.canAfford and C.blue or C.dim
      if not second then
        second, col = "Costs " .. lapis .. " lapis", C.dim
        if not o.canAfford then
          local lv = (d.playerLevel or 0) < math.max(o.level or 0, i)
          second, col = lv and ("Needs level " .. (o.level or "?")) or ("Needs " .. lapis .. " lapis"), C.warn
        end
      end
      set("ec" .. i, { text = second, color = col, tooltip = tip })
    else
      set("eb" .. i, { visible = false })
      set("ea" .. i, { text = i == 1 and why and K.fit(why, 182) or "", color = C.warn, tooltip = NIL })
      set("ec" .. i, { text = "", tooltip = NIL })
    end
  end
end

function draw.forge()
  local m = M.forge
  local d = m.d or {}
  local it = d.item
  if it then local info, col = gearInfo(it); head(m, nameOf(it), info, col, itemTip(it)) else head(m, "Put gear in the first slot", m.name and not m.d and m.err or "Any weapon, tool or armor") end
  moreTip(m, "Sigils of Rebirth")
  local cur
  for i, x in ipairs(MATS) do if not x.gem then
    local inTable = m.list and m.list[2] and m.list[2].name == x.id
    if inTable then cur = x end
    set("mat" .. i, { visible = m.name ~= nil, enabled = not inTable and stock(x.id) > 0, tooltip = { x.r .. ": " .. x.n, inTable and ("In the table: " .. m.list[2].count) or nil, K.short(stock(x.id)) .. " in storage", not inTable and stock(x.id) > 0 and "Click to make " .. x.r .. " gear" or nil } })
  end end
  local opts = it and not m.err and d.options or {}
  local any = opts[1] ~= nil
  if not any then m.sel = 0 elseif m.sel == nil or m.sel > 0 and not opts[m.sel] then m.sel = 1 end
  for i = 0, 3 do
    local o = opts[i]
    local on = m.name and it and (i == 0 or o)
    set("fb" .. i, { visible = on and true or false, enabled = true, text = (m.sel == i and ">" or "") .. (i == 0 and "Now" or o and (i .. ": " .. (o.levelCost or 0) .. "lv") or ""),
      tooltip = i == 0 and { "The gear as it is" } or o and itemTip(o.result or {}) or NIL })
  end
  local o = opts[m.sel or 0]
  set("fgo", { visible = o ~= nil, enabled = o ~= nil and o.canAfford == true, tooltip = o and { "Replaces rarity and affixes with choice " .. m.sel, (o.levelCost or 0) .. " levels, " .. (o.materialCost or 0) .. " material, " .. (o.sigilCost or 0) .. " sigils" } or NIL })
  local lines, rest = {}, nil
  if it and not any then lines[1] = { m.err and (m.err:find("material") and "Pick a material on the right" or m.err) or "Reading the table...", C.warn } end
  if o then
    local lack
    if not o.canAfford then
      lack = (d.playerLevel or 0) < (o.levelCost or 0) and ("Needs level " .. o.levelCost) or (d.sigils or 0) < (o.sigilCost or 0) and ("Needs " .. o.sigilCost .. " sigils") or ("Needs " .. (o.materialCost or 0) .. " " .. (cur and cur.n:lower() or "material"))
    end
    lines[1] = { lack or ((o.materialCost or 0) .. " material, " .. (o.sigilCost or 0) .. " sigils"), lack and C.warn or C.dim }
  end
  local show = o and o.result or it
  if show and (o or any or show.rarity) then
    if not o and #lines == 0 then lines[1] = { "What it has now:", C.dim } end
    local a = show.affixes or {}
    local col = RCOLOR[strip(show.rarity)] or C.text
    local spare = 7 - #lines - #a            -- long texts get a second line while there is room
    for i, x in ipairs(a) do
      if #lines == 6 and i < #a then lines[7] = { (#a - i + 1) .. " more, point here", C.dim, itemTip(show) }; break end
      local text = affixLine(x, show.rarity)
      local w = K.wrap(text, 182, spare > 0 and 2 or 1)
      spare = spare - #w + 1
      local tip = K.wrap(affixName(x) .. ": " .. (affixText(x, show.rarity) or "?") .. string.format(" (roll %d%%)", math.floor((x.roll or 0) * 100 + 0.5)), 240)
      for _, l in ipairs(w) do lines[#lines + 1] = { l, col, tip } end
    end
  end
  for i = 1, 7 do local l = lines[i]; set("fl" .. i, { text = l and K.fit(l[1], 182) or "", color = l and l[2] or C.text, tooltip = l and l[3] or NIL }) end
end

function draw.aug()
  local m = M.aug
  local d = m.d or {}
  local it, list, c = d.item, d.affixes or {}, d.costs or {}
  if it then local info, col = gearInfo(it); head(m, nameOf(it), info, col, itemTip(it)) else head(m, "Put gear in the first slot", m.name and not m.d and m.err or "It needs a rarity") end
  moreTip(m, "Sigils of Enhancement")
  local a, at
  for i, x in ipairs(list) do if x.id == m.sel then a, at = x, i end end
  if not a then a, at = list[1], 1; m.sel = a and a.id end
  local n = #list
  local per = n > 5 and 4 or 5
  local pages = math.max(1, math.ceil(n / per))
  m.pg = math.max(1, math.min(m.pg or 1, pages))
  m.rows = {}
  for i = 1, 5 do
    local x = list[(m.pg - 1) * per + i]
    if i > per then x = nil end
    m.rows[i] = x and x.id
    if x then set("al" .. i, { visible = true, enabled = true, text = (x == a and ">" or "") .. K.fit(affixName(x), x == a and 84 or 90) .. string.format(" %d%%", math.floor((x.roll or 0) * 100 + 0.5)), tooltip = affixText(x, it.rarity) and K.wrap(affixText(x, it.rarity), 240) or NIL })
    elseif i == 5 and pages > 1 then set("al5", { visible = true, enabled = true, text = "More (" .. m.pg .. "/" .. pages .. ")", tooltip = NIL })
    else set("al" .. i, { visible = false }) end
  end
  local w = a and K.wrap(affixText(a, it.rarity) or "No description", 115, 3) or {}
  set("an", { text = a and K.fit(affixName(a), 115) or "" })
  for i = 1, 3 do set("ad" .. i, { text = w[i] or "", tooltip = a and K.wrap(affixText(a, it.rarity) or "", 240) or NIL }) end
  local roll = a and a.roll or 0
  local pct = math.floor(roll * 100 + 0.5)
  set("aroll", { visible = a ~= nil, value = math.max(0, math.min(1, roll)), text = "Roll " .. pct .. "%", color = pct >= 100 and 0x57A64E or 0x3E7BD6 })
  local best = a and roll < 1 and affixText(a, it.rarity, 1) or nil
  local now = a and affixText(a, it.rarity)
  set("am", { text = a and K.fit(roll >= 1 and "Can't get better" or best and best ~= now and ("Best " .. best) or "", 115) or "", tooltip = best and K.wrap("At 100%: " .. best, 240) or NIL })
  set("ax", { text = a and K.fit((a.alternatives or 0) .. " others possible", 115) or "" })
  local lvl, sig = d.playerLevel or 0, d.sigils or 0
  local function price(s, l) return (s or "?") .. " sigils, " .. (l or "?") .. " levels" end
  local function lack(s, l) return lvl < (l or 0) and "You need more levels" or sig < (s or 0) and "Not enough sigils in the table" or nil end
  set("aup", { visible = a ~= nil, enabled = a ~= nil and d.canAffordUpgrade == true and a.canUpgrade == true,
    tooltip = a and { "Raises this roll by 25%", price(c.upgradeSigils, c.upgradeLevels), not a.canUpgrade and "This one can't go higher" or not d.canAffordUpgrade and lack(c.upgradeSigils, c.upgradeLevels) or nil } or NIL })
  set("are", { visible = a ~= nil, enabled = a ~= nil and d.canAffordReroll == true and (a.alternatives or 0) > 0,
    tooltip = a and { "Swaps this affix for a random other one", price(c.rerollSigils, c.rerollLevels), (a.alternatives or 0) == 0 and "Nothing else fits here" or not d.canAffordReroll and lack(c.rerollSigils, c.rerollLevels) or nil } or NIL })
  if it and n == 0 then set("an", { text = "No affixes" }) end
end

function draw.gem()
  local m = M.gem
  local d = m.d or {}
  local s = d.slots or {}
  local base, res = s.base, d.canCut and d.result or nil
  local isGem = base and base.gem
  local pur = isGem and base.purity
  if res then head(m, nameOf(res), "is what you get", C.good, itemTip(res)) elseif base then head(m, nameOf(base), nil)
  else head(m, "Put a gem in the first slot", m.name and not m.d and m.err or "Then press Fill") end
  local need = {}
  if isGem and not res then
    if not s.top then need[#need + 1] = "gem" end        -- slots: 1 base, 2 top = second gem, 3 left = dust, 4 right = material
    if not s.left or s.left.name ~= DUST or COST[pur] and s.left.count < COST[pur][1] then need[#need + 1] = "dust" end
    if not s.right then need[#need + 1] = "material" end
    local lone = not s.top and m.twins == 0
    set("i_gem", { text = lone and "No second gem in storage" or #need > 0 and "Needs " .. table.concat(need, ", ") or "These don't fit together", color = C.warn,
      tooltip = { "Needs a second gem of the same kind and purity,", "gem dust and a rarity material.", K.short(m.twins or 0) .. " such gems in storage" } })
  end
  set("gicon", { visible = res ~= nil, item = res and res.name or GEM, tooltip = res and itemTip(res, res.purity and K.pretty(res.purity)) or NIL })
  local lines = {}
  local after = res and res.purity or nil
  local g = isGem and TIPS and TIPS.G and TIPS.G[base.gem]
  local changes = after and after ~= pur
  local title = not m.name and "" or isGem and (changes and K.pretty(pur) .. " > " .. K.pretty(after) .. ":" or "What this " .. tostring(pur) .. " gem does:") or base and "This is not a gem" or ""
  set("gh", { text = K.fit(title, 248), color = isGem and C.gold or C.dim })
  if m.name and not base then
    lines = { { "Two gems of the same kind and purity make", C.dim }, { "one of the next purity. It also costs gem", C.dim }, { "dust and a rarity material.", C.dim } }
  end
  local long = {}
  for _, b in ipairs(g and g.b or {}) do
    local v, v2 = b.v and b.v[pur], b.v and changes and b.v[after] or nil
    if v or v2 or not b.v then
      long[#long + 1] = { b.c .. ": " .. template(b.d, function(i)
        local x, y = v and v[i] and value(v[i], 0), v2 and v2[i] and value(v2[i], 0)
        if x and y and x ~= y then return x .. ">" .. y end
        return y or x or "?"
      end), C.text }
    end
  end
  if isGem and not g then long[1] = { "Point at the gem to see its bonuses", C.dim } end
  if isGem and COST[pur] and not res then long[#long + 1] = { "Cutting costs " .. COST[pur][1] .. " dust, a second gem and " .. COST[pur][2], C.dim } end
  local spare = 6 - #long
  for i, l in ipairs(long) do
    if #lines == 5 and i < #long then
      local tip = {}
      for j = i, #long do for _, t in ipairs(K.wrap(long[j][1], 240)) do tip[#tip + 1] = t end end
      lines[6] = { (#long - i + 1) .. " more, point here", C.dim, tip }
      break
    end
    local w = K.wrap(l[1], 248, spare > 0 and 2 or 1)
    spare = spare - #w + 1
    for _, t in ipairs(w) do lines[#lines + 1] = { t, l[2], K.wrap(l[1], 240) } end
  end
  for i = 1, 6 do local l = lines[i]; set("gl" .. i, { text = l and l[1] or "", color = l and l[2] or C.text, tooltip = l and l[3] or NIL }) end
  set("gfill", { visible = m.name ~= nil, enabled = isGem ~= nil and not d.canCut })
  set("gcut", { visible = m.name ~= nil, enabled = res ~= nil })
end

local function rowText(row)
  local n, names = 0, {}
  for s = 1, ROW do local it = row[s]; if it then n = n + it.count; names[#names + 1] = (it.count > 1 and it.count .. " " or "") .. nameOf(it) end end
  return n, names
end
function draw.salv()
  local m = M.salv
  local n, names = rowText(S.row)
  local asked = S.ask and os.clock() - S.ask.at < 8 and S.ask or nil
  local lines = {}
  if m.name then
    if n == 0 then lines = { { "Shift-click gear or gems into the row,", C.dim }, { "then press Salvage. Until you do, nothing", C.dim }, { "happens to them.", C.dim } }
    else
      local w = K.wrap((asked and "Click again to break down: " or "In the row: ") .. table.concat(names, ", "), 248, 3)
      for i, l in ipairs(w) do lines[i] = { l, asked and C.warn or C.text, K.wrap(table.concat(names, ", "), 240) } end
    end
  end
  for i = 1, 3 do local l = lines[i]; set("sl" .. i, { text = l and l[1] or "", color = l and l[2] or C.text, tooltip = l and l[3] or NIL }) end
  set("sgo", { visible = m.name ~= nil, enabled = n > 0 and not S.busy, text = asked and "Sure?" or "Salvage", tooltip = asked and { "This can't be undone.", "Click again to break down", n .. (n == 1 and " item" or " items") } or { "Breaks the row down into materials.", "Asks once more first." } })
  set("sback", { visible = m.name ~= nil, enabled = n > 0 and not S.busy })
  local got = m.name and S.last or {}
  set("st", { text = S.last and m.name and (#got > 0 and "You got, now in storage:" or "That gave nothing") or "" })
  if S.last and S.last.left then set("st", { text = "You got (some still in the table, storage is full):" }) end
  for i = 1, 12 do local g = got[i]; set("si" .. i, { visible = g ~= nil, item = g and g.id or "minecraft:air", count = 1, countText = g and K.short(g.n) or NIL, tooltip = g and { K.short(g.n) .. " " .. K.pretty(g.id) } or NIL }) end
end

---------------------------------------------------------------- reading a table
local function twins(m, base)      -- the same gem in storage: same kind, purity and name (some mods add tiers above perfect)
  local l = bridge("getItems", { name = base.name })
  local best, n = nil, 0
  for _, it in pairs(type(l) == "table" and l or {}) do
    local c = it.components or {}
    if it.nbt == base.nbt or strip(c["apotheosis:gem"]) == strip(base.gem) and strip(c["apotheosis:purity"]) == strip(base.purity) and nameOf(it) == nameOf(base) then
      n = n + (it.count or 0)
      if not best or it.nbt == base.nbt then best = it end
    end
  end
  return best, n
end

local READ = { ench = "getOptions", forge = "getOptions", aug = "getAffixes", gem = "getRecipe" }
local function refresh(m, now)
  if not m.name then return draw[m.id]() end
  local l, bad = listOf(m)
  if not l then m.d, m.err, m.sig = nil, bad, nil; return draw[m.id]() end
  local s = { tostring(m.by) }
  for i = 1, m.slots do local it = l[i]; s[#s + 1] = it and (it.name .. it.count .. tostring(it.nbt)) or "-" end
  s = table.concat(s, "|")
  local clock = os.clock()
  if not now and s == m.sig and clock - (m.at or -99) < 3 then return end
  -- gear just went in: bring the lapis or sigils along
  if m.fill and l[1] and m.has == false and not l[m.fill[3]] then
    if supply(m, { name = m.fill[1] }, m.fill[2], m.fill[3]) > 0 then l = listOf(m) or l end
  end
  m.has, m.sig, m.at, m.list, m.err = l[1] ~= nil, s, clock, l, nil
  if clock - (S.stockAt[m.id] or -99) > 5 and P[S.sys] then S.stockAt[m.id] = clock; count(WATCH[m.id]) end
  local ok, d
  if m.id == "gem" then ok, d = pcall(peripheral.call, m.name, READ.gem) else ok, d = pcall(peripheral.call, m.name, READ[m.id], m.by) end
  if not ok then m.d, m.err = nil, K.err(d)
  else m.d = type(d) == "table" and d or {}; m.err = m.d.error end
  if m.id == "ench" and not (m.d and m.d.stats) then
    local ok2, st = pcall(peripheral.call, m.name, "getStats")
    if ok2 then m.d = m.d or {}; m.d.stats = st end
  elseif m.id == "gem" then
    local b = m.d and m.d.slots and m.d.slots.base
    m.twins = nil
    if b and b.gem and not m.d.canCut then local _, n = twins(m, b); m.twins = n end
  end
  draw[m.id]()
end

-- Is what the player clicked still what the table offers? Reads it again and compares.
local function shownSig(m, i)
  local d = m.d or {}
  local it = d.item or d.slots and d.slots.base or {}
  local s = { tostring(it.name), tostring(it.nbt), tostring(i) }
  if m.id == "ench" then
    local o = d.options and d.options[i] or {}
    s[#s + 1] = tostring(o.level)
    for _, e in ipairs(o.enchantments or {}) do s[#s + 1] = tostring(e.name) .. tostring(e.level) end
  elseif m.id == "forge" then
    local o = d.options and d.options[i] or {}
    s[#s + 1] = tostring(o.result and o.result.nbt) .. tostring(o.levelCost) .. tostring(o.materialCost)
  elseif m.id == "gem" then s[#s + 1] = tostring(d.canCut) .. tostring(d.result and d.result.nbt) end
  return table.concat(s, "|")
end
local function still(m, i)
  local was = shownSig(m, i)
  refresh(m, true)
  if shownSig(m, i) == was then return true end
  say("It changed, look again", C.warn)
  return false
end

---------------------------------------------------------------- doing things
local quiet = 0                    -- clicks that were already waiting when something finished don't count
local function sure(key, text)     -- true on the second click
  local a = S.sure
  if a and a.key == key and os.clock() - a.at < 8 then S.sure = nil; return true end
  S.sure = { key = key, at = os.clock() }
  say(text, C.warn)
  return false
end
local function act(m, fn, arg, label)
  local ok, r = pcall(peripheral.call, m.name, fn, m.by, arg)
  quiet = os.clock() + 0.4
  if not ok then say(K.err(r), C.bad)
  elseif type(r) ~= "table" then say(label .. ": no answer", C.bad)
  elseif not r.ok then say(r.error or "Can't do that", C.warn)
  else say(label, C.good); app:set("msg", { tooltip = r.item and itemTip(r.item) or NIL }) end
  S.stockAt[m.id] = nil
  return ok and type(r) == "table" and r.ok and r or nil
end

local function addMore(m)
  local n, err = supply(m, { name = m.fill[1] }, m.fill[2], m.fill[3])
  S.stockAt[m.id] = nil
  refresh(m, true)
  say(n > 0 and ("Added " .. n) or err or (stock(m.fill[1]) > 0 and "The table is full" or "None in storage"), n > 0 and C.good or C.warn)
end
local function putAway(m)
  local l, bad = listOf(m)
  if not l then return say(bad, C.bad) end
  local moved, left, err = 0, 0, nil
  for s = 1, m.slots do if l[s] then
    local n, e = store(m, s, l[s].count)
    moved, left, err = moved + n, left + l[s].count - n, err or e
  end end
  S.stockAt[m.id] = nil
  refresh(m, true)
  if left > 0 then say(err or "Storage is full, rest stays", C.bad)
  else say(moved > 0 and "Stored " .. moved .. (moved == 1 and " item" or " items") or "The table is empty", moved > 0 and C.good or C.warn) end
end

local function setMaterial(m, x)
  local l = listOf(m) or {}
  if l[2] and l[2].name == x.id then return refresh(m, true) end
  if not P[S.sys] then return say(noBridge(), C.warn) end
  if l[2] then
    local n, err = store(m, 2, l[2].count)
    if n < l[2].count then refresh(m, true); return say(err or "Storage is full", C.bad) end
  end
  local n, err = supply(m, { name = x.id }, 64, 2)
  if n > 0 and l[1] and (l[3] and l[3].count or 0) < 15 then supply(m, { name = m.fill[1] }, m.fill[2], 3) end      -- 15 = the dearest choice
  S.stockAt[m.id] = nil
  m.sel = 1
  refresh(m, true)
  say(n > 0 and x.r .. ": " .. n .. " in" or err or "No " .. x.n:lower(), n > 0 and C.good or C.warn)
end

local function fillGem(m)
  if not P[S.sys] then return say(noBridge(), C.warn) end
  local ok, r = pcall(peripheral.call, m.name, "getRecipe")
  local s = ok and type(r) == "table" and r.slots or {}
  local base = s.base
  if not base or not base.gem then return say("Put a gem in the first slot", C.warn) end
  local short, err
  if s.top and not r.canCut and not (s.top.gem == base.gem and s.top.purity == base.purity) then
    if store(m, 2, s.top.count) < s.top.count then refresh(m, true); return say("Storage is full", C.bad) end
    s.top = nil
  end
  if not s.top then
    local it = twins(m, base)
    if it then local n, e = supply(m, it, 1, 2); if n == 0 then short, err = "No second gem", e end
    else short = "No second gem in storage" end
  end
  if not s.left or s.left.name == DUST and s.left.count < 64 then supply(m, { name = DUST }, 64 - (s.left and s.left.count or 0), 3) end
  local function can() local ok2, x = pcall(peripheral.call, m.name, "getRecipe"); return ok2 and type(x) == "table" and x.canCut end
  local yes = can()
  if not yes and not short then
    -- cheapest material the table accepts. One that doesn't do goes back before the next is tried.
    local l = listOf(m) or {}
    local stuck = false
    if l[4] then stuck = store(m, 4, l[4].count) < l[4].count end
    for _, x in ipairs(stuck and {} or MATS) do
      local n = supply(m, { name = x.id }, 64, 4)
      if n > 0 then
        yes = can()
        if yes then break end
        if store(m, 4, n) < n then break end
      end
    end
    if not yes then short = stuck and "Storage is full" or "Not enough dust or materials" end
  end
  S.stockAt[m.id] = nil
  refresh(m, true)
  say(yes and "Ready to cut" or err or short or "These don't fit", yes and C.good or C.warn)
end

---------------------------------------------------------------- salvage
-- The row is the terminal's buffer, slots 1-12, as the players see it. Other apps move things through the buffer too, so
-- only what lay there at both clicks, in the same slot, is ever pushed into the table.
local function readRow()
  local who
  for p, t in pairs(app.tab) do if t == M.salv.page then who = p end end
  if not who or not M.salv.name then return nil end
  local ok, l = pcall(app.T.getSlots, "s_salv", who)
  if not ok or type(l) ~= "table" then return nil end
  local row, jobs = {}, {}
  for s = 1, ROW do if l[s] then jobs[#jobs + 1] = function()
    local ok2, it = pcall(app.T.getItemDetail, s)
    if ok2 and type(it) == "table" then row[s] = { name = it.name, count = it.count, nbt = it.nbt, displayName = it.displayName } end
  end end end
  K.together(jobs)
  return row
end
local function sameItem(a, b) return a ~= nil and b ~= nil and a.name == b.name and a.nbt == b.nbt and a.displayName == b.displayName end
local function sameRow(a, b)
  for s = 1, ROW do
    if (a[s] == nil) ~= (b[s] == nil) then return false end
    if a[s] and not (sameItem(a[s], b[s]) and a[s].count == b[s].count) then return false end
  end
  return true
end
local function refreshSalv()
  local row = readRow()
  if row then
    if S.ask and not sameRow(S.ask.row, row) then S.ask = nil end
    S.row = row
  end
  if S.ask and os.clock() - S.ask.at >= 8 then S.ask = nil end
  draw.salv()
end
local function collect(got)        -- what the table made goes into storage; true if all of it did
  local m, all = M.salv, true
  for s, it in pairs(listOf(m) or {}) do
    local n = store(m, s, it.count)
    if n > 0 and got then got[it.name] = (got[it.name] or 0) + n end
    if n < it.count then all = false end
  end
  return all
end
local function salvage(who)
  local m = M.salv
  local row = readRow()
  if not row then return end
  S.row = row
  local n, names = rowText(row)
  if n == 0 then S.ask = nil; draw.salv(); return say("The row is empty", C.warn) end
  local a = S.ask
  if not (a and a.who == who and os.clock() - a.at < 8 and sameRow(a.row, row)) then
    S.ask = { who = who, at = os.clock(), row = row }
    draw.salv()
    return say("Click again: " .. n .. (n == 1 and " item" or " items") .. " gone", C.warn)
  end
  S.ask = nil
  if not P[S.sys] then draw.salv(); return say(noBridge(), C.warn) end
  if not collect() then draw.salv(); return say("Storage is full", C.bad) end      -- left from before, not ours to count
  S.busy = true
  local got, done, failed, why = {}, 0, 0, nil
  local ok, err = pcall(function()
    for s = 1, ROW do
      for i = 1, row[s] and row[s].count or 0 do
        local now = app.T.getItemDetail(s)
        if not sameItem(now, row[s]) then why = "The row changed"; break end
        if app.T.pushItems(m.name, s, 1, 1) == 0 then failed = failed + row[s].count - i + 1; break end
        done = done + 1
        if not collect(got) then why = "Storage is full"; break end
        if done % 8 == 0 then say("Salvaged " .. done .. " of " .. n, C.blue); app:flush() end
      end
      if why then break end
    end
  end)
  S.busy = false
  quiet = os.clock() + 0.4
  S.last = { left = why == "Storage is full" or nil }
  for id, c in pairs(got) do S.last[#S.last + 1] = { id = id, n = c } end
  table.sort(S.last, function(x, y) return x.n > y.n end)
  S.row = readRow() or {}
  draw.salv()
  if not ok then say(K.err(err), C.bad)
  elseif why then say(why .. ", did " .. done, C.warn)
  elseif done == 0 then say("Can't be salvaged", C.warn)
  else say("Salvaged " .. done .. (failed > 0 and ", not " .. failed or ""), failed > 0 and C.warn or C.good) end
end
local function giveBack(who)
  local row = readRow() or {}
  local n, left = 0, 0
  for s = 1, ROW do if row[s] then
    local ok, g = pcall(app.T.givePlayer, who, s, row[s].count)
    g = ok and tonumber(g) or 0
    n, left = n + g, left + row[s].count - g
  end end
  S.ask = nil
  refreshSalv()
  say(left > 0 and "No room for " .. left or "Gave you " .. n, left > 0 and C.warn or C.good)
end

---------------------------------------------------------------- clicks
-- Levels, choices and costs belong to one player. Somebody else's first click only shows theirs.
local function mine(m, who)
  if m.by == who then return true end
  m.by, S.sure = who, nil
  refresh(m, true)
  say("Now showing " .. who .. "'s choices", C.blue)
  return false
end

local function onButton(id, who)
  local m = MODES[app.tab[who] or 0]
  local mode = id:match("^more_(%a+)$") or id:match("^out_(%a+)$")
  if mode then
    m = M[mode]
    if not m.name then return end
    if id:sub(1, 4) == "more" then return addMore(m) end
    return putAway(m)
  end
  local flt = tonumber(id:match("^flt(%d)$"))
  if flt then S.flt = flt; return place() end
  if id == "sys" then
    if not both() then return end
    cfg.sys = S.sys == "me" and "rs" or "me"
    S.sys, S.stockAt = cfg.sys, {}
    K.save(SAVE, cfg)
    return place()
  end
  if os.clock() < quiet then return end      -- a double click must not do it twice
  if not m or not m.name then return end
  if m.id == "salv" then
    if id == "sgo" then salvage(who) elseif id == "sback" then giveBack(who) end
    return
  end
  if m.id == "gem" then
    if id == "gfill" then return fillGem(m) end
    if id == "gcut" then
      m.by = who
      if still(m, 1) and m.d.canCut then
        local r = act(m, "cut", nil, "Cut")
        refresh(m, true)
        if r then say("Made " .. nameOf(r.item)) end
      end
    end
    return
  end
  if not mine(m, who) then return end
  local n = tonumber(id:match("(%d)$"))
  local key = id:sub(1, 2)
  if m.id == "ench" and key == "eb" then
    if not still(m, n) then return end
    local o = m.d.options and m.d.options[n]
    if not o then return end
    for _, e in ipairs(o.enchantments or {}) do
      if e.name == "apothic_enchanting:infusion" and not sure("inf" .. shownSig(m, n), "Makes a new item! Click again") then return end
    end
    act(m, "enchant", n, "Enchanted")
    refresh(m, true)
  elseif m.id == "forge" then
    if key == "fb" then m.sel = n; return draw.forge() end
    if id:sub(1, 3) == "mat" then return setMaterial(m, MATS[n]) end
    if id ~= "fgo" or (m.sel or 0) == 0 then return end
    local sel = m.sel
    if not still(m, sel) then return end
    local d = m.d
    local o = d.options and d.options[sel]
    if not o then return end
    local old, new = RANK[strip(d.item and d.item.rarity)], RANK[strip(o.result and o.result.rarity)]
    if old and new and new < old and not sure("low" .. shownSig(m, sel), "Lower rarity! Click again") then return end
    if act(m, "reforge", sel, "Reforged") then m.sel = 0 end        -- show what it became
    refresh(m, true)
  elseif m.id == "aug" then
    if key == "al" then
      if n == 5 and #(m.d and m.d.affixes or {}) > 5 then m.pg = (m.pg or 1) % math.ceil(#m.d.affixes / 4) + 1
      elseif m.rows and m.rows[n] then m.sel = m.rows[n] end
      return draw.aug()
    end
    if id ~= "aup" and id ~= "are" then return end
    -- the table numbers affixes by name order, so the number is looked up right before it is used
    local want = m.sel
    if not still(m, want) then return end
    local at
    for i, a in ipairs(m.d.affixes or {}) do if a.id == want then at = i end end
    if not at then return say("That affix is gone, look again", C.warn) end
    local r = act(m, id == "aup" and "upgrade" or "reroll", at, id == "aup" and "Upgraded" or "Rerolled")
    if r and r.newAffix then m.sel = r.newAffix end
    refresh(m, true)
    if r and r.newAffix then
      for i, a in ipairs(m.d and m.d.affixes or {}) do if a.id == r.newAffix then
        if #m.d.affixes > 5 then m.pg = math.ceil(i / 4); draw.aug() end
        say("Now " .. affixName(a))
      end end
    end
  end
end

local function onTab(who, tab, opened)
  if opened and app:viewers() == 1 then set("msg", { text = "", tooltip = NIL }) end
  local m = MODES[tab]
  if not m then return end
  if m.id == "salv" then app:flush(); return refreshSalv() end
  local there = m.by and app.tab[m.by] == tab      -- don't take the table from somebody who is using it
  if not there then m.by = who end
  refresh(m, true)
end

local function live()
  local seen = {}
  for _, t in pairs(app.tab) do seen[t] = true end
  for t in pairs(seen) do
    local m = MODES[t]
    if m and m.id == "salv" then refreshSalv() elseif m then refresh(m) end
  end
end
local function ticks()
  while true do
    sleep(0.5)
    if app.T then
      if next(app.tab) then app:push("main", "live", live) end
      if app.msgAt and os.clock() - app.msgAt > 10 then app.msgAt = nil; app:push("main", "msg", function() if not app.msgAt then set("msg", { text = "", tooltip = NIL }) end end) end
    end
  end
end

---------------------------------------------------------------- start
print("apoth " .. VERSION)
do
  local ok, why = app:connect()
  if not ok then error(why, 0) end
end
if not cfg.sys then                -- start with the storage that was picked in the storage app
  local path = fs.combine(DIR, "storage.sys")
  if fs.exists(path) then
    local f = fs.open(path, "r"); local v = (f.readAll() or ""):match("%a+"); f.close()
    if v and SYSNAME[v] then cfg.sys = v end
  end
end
build()
scan(); place()
for _, m in ipairs(MODES) do draw[m.id]() end
app.wallOn = #K.names("menu_terminal") == 1 and peripheral.find("tm_gpu") ~= nil
app:push("main", "start", function() app.dirty = true; for who, t in pairs(app.tab) do onTab(who, t) end end)

print("Ready on " .. app.TN .. ". Right-click it.")
for _, m in ipairs(MODES) do print(K.pretty(m.what) .. ": " .. (m.name or "none")) end
if not P[S.sys] then print(noBridge()) end

parallel.waitForAny(
  function() app:worker("main") end,
  function() app:events {
    tab = onTab,
    button = function(id, who) onButton(id, who) end,
    text = function() end,
    net = function()
      local had = app.TN
      if not app:connect() then return end
      if scan() or app.TN ~= had then place(); for _, m in ipairs(MODES) do draw[m.id]() end; live() end
    end } end,
  ticks, function() app:wall() end)

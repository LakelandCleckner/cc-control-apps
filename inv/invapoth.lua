-- invapoth.lua  -  "Enchant" tab for inv: drives the Apotheosis tables through the cc_apoth_tables mod.
-- Enchanting, reforging, augmenting, gem cutting (cc_apoth_tables peripherals) and salvaging
-- (Apotheosis' own salvaging table inventory). Items come from / go back to RS via the RS Bridge.
-- Loaded by inv.lua (keep next to it). Peripheral calls only run on inv's worker; drawing only reads A.st.
local M = { VERSION = "1.0.0" }

local ctx = {}   -- set by init: rs, isSide, enqueue, setStatus, dirty, player, refreshItems, exactFilter, S
local A = { tables = {}, st = {}, mode = nil, sel = nil, opt = 1, matIdx = nil, confirm = nil, last = nil, showAll = false, scroll = 0 }
M.A = A

M.MODES = {
  { id = "ench",  label = "Enchant", short = "Ench",  ptype = "apoth_enchanting_table" },
  { id = "forge", label = "Reforge", short = "Forge", ptype = "apoth_reforging_table" },
  { id = "aug",   label = "Augment", short = "Aug",   ptype = "apoth_augmenting_table" },
  { id = "gem",   label = "Gem cutting", short = "Gems", ptype = "apoth_gem_cutting_table" },
  { id = "salv",  label = "Salvage", short = "Salv",  match = "salvaging_table" },
}
local MODE = {}
for _, m in ipairs(M.MODES) do MODE[m.id] = m end

-- reforging materials, cheapest first
M.MATS = {
  { r = "common",   id = "apotheosis:mysterious_scrap_metal", n = "Scrap metal" },
  { r = "uncommon", id = "apotheosis:timeworn_fabric",        n = "Timeworn fabric" },
  { r = "rare",     id = "apotheosis:luminous_crystal_shard", n = "Crystal shard" },
  { r = "epic",     id = "apotheosis:arcane_sands",           n = "Arcane sands" },
  { r = "mythic",   id = "apotheosis:godforged_pearl",        n = "Godforged pearl" },
  { r = "ancient",  id = "apotheosis:ancient_material",       n = "Infinity" },
}
local LAPIS = "minecraft:lapis_lazuli"
local REBIRTH = "apotheosis:sigil_of_rebirth"
local ENHANCE = "apotheosis:sigil_of_enhancement"
local DUST = "apotheosis:gem_dust"

function M.init(c) ctx = c end

---------------------------------------------------------------- discovery (worker)
local function scan()
  local found = {}
  for _, n in ipairs(peripheral.getNames()) do
    for _, m in ipairs(M.MODES) do
      if not found[m.id] then
        if (m.ptype and peripheral.hasType(n, m.ptype)) or (m.match and n:find(m.match, 1, true)) then found[m.id] = n end
      end
    end
  end
  A.tables = found
  if not A.mode then
    for _, m in ipairs(M.MODES) do if found[m.id] then A.mode = m.id; break end end
  end
  A.mode = A.mode or "ench"
end
-- cheap check used by inv to decide whether to show the tab (no main-thread calls)
function M.any()
  if next(A.tables) then return true end
  for _, n in ipairs(peripheral.getNames()) do
    for _, m in ipairs(M.MODES) do
      if (m.ptype and peripheral.hasType(n, m.ptype)) or (m.match and n:find(m.match, 1, true)) then return true end
    end
  end
  return false
end

-- the RS Bridge that can reach a table: same side/network rule as invchest.lua
local function bridgeFor(per)
  local side = ctx.isSide(per)
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "rs_bridge") and ctx.isSide(n) == side then return peripheral.wrap(n) end
  end
  return nil, side and "No RS Bridge touching the computer" or "RS Bridge needs a wired modem on the tables' cable"
end

local function call(p, fn, ...)
  if not p or not p[fn] then return nil, "no " .. fn end
  local ok, r = pcall(p[fn], ...)
  if ok then return r end
  return nil, tostring(r):gsub("^.-:%d+: ", "")
end

-- make a table item look like an RS item to inv's drawing helpers (rarity frame, enchant glint)
local function adapt(d)
  if type(d) ~= "table" then return d end
  d.components = d.components or {}
  if d.rarity then d.components["apotheosis:rarity"] = d.rarity end
  if type(d.enchantments) == "table" and #d.enchantments > 0 then
    local lv = {}
    for _, e in ipairs(d.enchantments) do if e.name then lv[e.name] = e.level or 1 end end
    d.components["minecraft:enchantments"] = { levels = lv }
  end
  if d.maxDamage and d.maxDamage > 0 then
    d.components["minecraft:max_damage"] = d.maxDamage
    d.components["minecraft:damage"] = d.damage or 0
  end
  return d
end
M.adapt = adapt

local function player()
  local p = ctx.player()
  if not p or p:sub(1, 1) == "(" then return nil end
  return p
end

---------------------------------------------------------------- refresh (worker)
function M.refresh()
  scan()
  local id = A.mode
  local name = A.tables[id]
  if not name then A.st[id] = nil; ctx.dirty(); return end
  local p = peripheral.wrap(name)
  local st = { name = name, slots = {}, at = os.epoch("utc") }
  local l = call(p, "list") or {}
  st.list = l
  if id == "salv" then
    for s, it in pairs(l) do st.slots[s] = it end
  else
    st.slotNames = call(p, "getSlotNames") or {}
    for s, it in pairs(l) do st.slots[s] = adapt(call(p, "getItemDetail", s) or it) end
  end
  local who = player()
  local function need(fn, ...)
    if not who then st.err = "No player: put a memory card in the Inventory Manager"; return nil end
    local r, e = call(p, fn, ...)
    if not r then st.err = e end
    return r
  end
  if id == "ench" then
    st.stats = call(p, "getStats")
    st.data = need("getOptions", who)
  elseif id == "forge" then
    st.data = need("getOptions", who)
    if st.data and st.data.options then for _, o in pairs(st.data.options) do adapt(o.result) end end
  elseif id == "aug" then
    st.data = need("getAffixes", who)
  elseif id == "gem" then
    st.data = call(p, "getRecipe")
    if st.data then adapt(st.data.result) end
  end
  if st.data then
    adapt(st.data.item)
    if st.data.error then st.err = st.data.error end
  end
  A.st[id] = st
  ctx.dirty()
end

---------------------------------------------------------------- actions (worker)
local function say(msg, col) ctx.setStatus(msg, col or colors.lime) end
local function tableAndBridge()
  local name = A.tables[A.mode]
  if not name then return nil, nil, "No " .. MODE[A.mode].label:lower() .. " table found" end
  local br, e = bridgeFor(name)
  if not br then return nil, nil, e end
  return name, br
end

-- RS -> table. it = RS item (AP hash) or {name=...}; returns moved count
local function toTable(br, name, it, n)
  local f = it.nbt ~= nil and ctx.exactFilter(it, n) or { name = it.name, count = n }
  local ok, m = pcall(br.exportItem, f, name)
  if not ok then return 0, tostring(m) end
  return m or 0
end
-- everything in the table (or one slot) back into RS
local function clearTable(br, name, onlySlot)
  local p = peripheral.wrap(name)
  local total = 0
  for s, it in pairs(call(p, "list") or {}) do
    if not onlySlot or s == onlySlot then
      local ok, m = pcall(br.importItem, { name = it.name, count = it.count }, name)
      total = total + ((ok and m) or 0)
    end
  end
  return total
end
local function stockOf(id)
  local n = 0
  for _, it in ipairs(ctx.S.items) do if it.name == id then n = n + (it.count or 0) end end
  return n
end

local function done() ctx.refreshItems(); M.refresh() end
local function job(label, fn)
  ctx.enqueue("apoth", function()
    local ok, err = pcall(fn)
    if not ok then say(label .. ": " .. tostring(err), colors.red) end
    done()
  end)
end

function M.put(it)
  job("Put", function()
    local name, br, e = tableAndBridge(); if not name then return say(e, colors.red) end
    local m, err = toTable(br, name, it, 1)
    if m == 0 then return say("The table won't take that" .. (err and (" (" .. err .. ")") or ""), colors.orange) end
    say("Put " .. (it.displayName or it.name) .. " in the table")
    -- fill the extras the table needs if the slots are empty
    local l = call(peripheral.wrap(name), "list") or {}
    if A.mode == "ench" and not l[2] then toTable(br, name, { name = LAPIS }, 64)
    elseif A.mode == "forge" and not l[3] then toTable(br, name, { name = REBIRTH }, 16)
    elseif A.mode == "aug" and not l[2] then toTable(br, name, { name = ENHANCE }, 16) end
  end)
end

function M.clear(slot)
  job("Clear", function()
    local name, br, e = tableAndBridge(); if not name then return say(e, colors.red) end
    local m = clearTable(br, name, slot)
    say(m > 0 and ("Moved " .. m .. " items back to storage") or "Nothing to take out", m > 0 and colors.lime or colors.orange)
  end)
end

function M.add(id, n, label)
  job("Add", function()
    local name, br, e = tableAndBridge(); if not name then return say(e, colors.red) end
    if stockOf(id) == 0 then return say("No " .. label .. " in storage", colors.orange) end
    local m = toTable(br, name, { name = id }, n)
    say(m > 0 and ("Added " .. m .. " " .. label) or ("The table won't take more " .. label), m > 0 and colors.lime or colors.orange)
  end)
end

-- reforging: swap the material in slot 2 for another rarity's material
function M.setMat(mat)
  job("Material", function()
    local name, br, e = tableAndBridge(); if not name then return say(e, colors.red) end
    clearTable(br, name, 2)
    local m = toTable(br, name, { name = mat.id }, 64)
    say(m > 0 and ("Material: " .. m .. " " .. mat.n) or ("No " .. mat.n .. " in storage"), m > 0 and colors.lime or colors.orange)
  end)
end

local function act(label, fn, ...)
  local args = { ... }
  job(label, function()
    local name = A.tables[A.mode]
    if not name then return say("Table gone", colors.red) end
    local who = player()
    if not who then return say("No player: put a memory card in the Inventory Manager", colors.red) end
    local r = fn(peripheral.wrap(name), who, table.unpack(args))
    if type(r) ~= "table" then return say(label .. ": no answer", colors.red) end
    if not r.ok then return say(tostring(r.error or "Can't do that"), colors.orange) end
    A.last = { mode = A.mode, item = adapt(r.item), extra = r }
    say(label .. " done: " .. tostring(r.item and r.item.displayName or ""))
  end)
end
function M.enchant(opt) act("Enchant", function(p, who, o) return p.enchant(who, o) end, opt) end
function M.reforge(opt) act("Reforge", function(p, who, o) return p.reforge(who, o) end, opt) end
function M.upgrade(i) act("Upgrade", function(p, who, o) return p.upgrade(who, o) end, i) end
function M.reroll(i) act("Reroll", function(p, who, o) return p.reroll(who, o) end, i) end
function M.cut() act("Cut", function(p, who) return p.cut(who) end) end

-- gem cutting: base gem, a second identical gem, gem dust and the purity material
function M.loadGem(it)
  job("Load gem", function()
    local name, br, e = tableAndBridge(); if not name then return say(e, colors.red) end
    if (it.count or 0) < 2 then return say("Needs 2 of the same gem (same purity)", colors.orange) end
    clearTable(br, name)
    local a = toTable(br, name, it, 1)
    local b = toTable(br, name, it, 1)
    if a == 0 then return say("The table won't take that gem", colors.orange) end
    if b == 0 then say("Couldn't add the second gem", colors.orange) end
    toTable(br, name, { name = DUST }, 64)
    for _, mat in ipairs(M.MATS) do
      if stockOf(mat.id) > 0 and toTable(br, name, { name = mat.id }, 64) > 0 then break end
    end
    say("Loaded " .. (it.displayName or it.name) .. ": check the recipe, then Cut")
  end)
end

-- salvaging: the table salvages whatever goes into its input slot; outputs come back to RS
local function pullOutputs(br, name)
  local got = {}
  for _, it in pairs(call(peripheral.wrap(name), "list") or {}) do
    local ok, m = pcall(br.importItem, { name = it.name, count = it.count }, name)
    if ok and m and m > 0 then got[it.name] = (got[it.name] or 0) + m end
  end
  return got
end
function M.salvage(items)
  job("Salvage", function()
    local name, br, e = tableAndBridge(); if not name then return say(e, colors.red) end
    pullOutputs(br, name)
    local total, n, failed = {}, 0, 0
    for _, it in ipairs(items) do
      local c = math.min(it.count or 1, 64)
      local m = toTable(br, name, it, c)
      if m > 0 then
        n = n + m
        for id, k in pairs(pullOutputs(br, name)) do total[id] = (total[id] or 0) + k end
      else failed = failed + 1 end
    end
    local out = {}
    for id, k in pairs(total) do out[#out + 1] = { id = id, n = k } end
    table.sort(out, function(x, y) return x.n > y.n end)
    A.last = { mode = "salv", got = out, n = n, failed = failed }
    if n == 0 then say("Nothing salvaged (not salvageable?)", colors.orange)
    else say("Salvaged " .. n .. " item" .. (n > 1 and "s" or "") .. (failed > 0 and (", " .. failed .. " skipped") or "")) end
  end)
end

---------------------------------------------------------------- what the grid offers per table
local function fits(it, U)
  local c = it.components or {}
  if A.mode == "ench" then
    if it.name == "minecraft:book" then return true end
    if U.enchantsOf(it) then return false end
    return (c["minecraft:max_damage"] or (type(it.prototype) == "table" and it.prototype["minecraft:max_damage"])) ~= nil
  elseif A.mode == "forge" or A.mode == "aug" then return U.rarityOf(it) ~= nil
  elseif A.mode == "gem" then return c["apotheosis:gem"] ~= nil
  elseif A.mode == "salv" then return U.rarityOf(it) ~= nil or c["apotheosis:gem"] ~= nil end
  return true
end

---------------------------------------------------------------- drawing (render; no peripheral calls)
function M.setMode(id)
  if A.mode == id then return end
  A.mode = id; A.opt = 1; A.confirm = nil; A.last = nil; A.scroll = 0
  ctx.enqueue("~apoth", M.refresh)
end

function M.scrollBy(d) A.scroll = math.max(0, A.scroll + d) end

local function cap(s) s = tostring(s or ""); return s:sub(1, 1):upper() .. s:sub(2) end
local function rarName(r) return r and cap(tostring(r):gsub("^.*:", "")) or nil end

-- U = inv's drawing helpers (see inv.lua)
function M.body(L, U)
  local G, PX = U.G(), U.PX
  local k, s = G.k, L.s
  local R, bevel, txt, tw, fit, pbtn, phit = U.R, U.bevel, U.txt, U.tw, U.fit, U.pbtn, U.phit
  if not A.mode then A.mode = "ench" end
  local md = MODE[A.mode]
  local st = A.st[A.mode]
  -- layout: narrow grid on the left, wide table panel on the right
  local gx = L.ox - 4 * k
  local total = L.dx + L.dw - gx
  local cols = math.max(3, math.min(L.cols, math.floor((total * 0.42 - 15 * k) / s)))
  local gw = cols * s + 15 * k
  bevel(gx, L.by, gw, L.bh, PX.panel, PX.hi, PX.lo)
  -- grid of storage items that fit this table
  local src, gems = {}, {}
  for _, it in ipairs(ctx.S.items) do
    if A.showAll or fits(it, U) then
      if type(it.components) == "table" and it.components["apotheosis:gem"] ~= nil then gems[#gems + 1] = it else src[#src + 1] = it end
    end
  end
  local list = U.gridView(src, true)
  -- every gem is "apotheosis:gem": keep each gem type and purity as its own slot
  for _, it in ipairs(gems) do
    local one = U.gridView({ it }, true)[1]
    if one then one.key = it.name .. "|" .. tostring(it.nbt or ""); list[#list + 1] = one end
  end
  ctx.S.grid = list
  local rows = math.max(1, math.floor((L.bh - 8 * k - 13 * k) / s))
  local maxRow = math.max(0, math.ceil(#list / cols) - rows)
  A.scroll = math.max(0, math.min(A.scroll, maxRow))
  local selGp
  for _, gp in ipairs(list) do if gp.key == A.sel then selGp = gp end end
  U.slotGrid(L.ox, L.oy, cols, rows, s, list, A.scroll * cols, A.sel, function(gp) A.sel = gp.key; A.confirm = nil end)
  if #list == 0 then
    for i, l in ipairs(U.wrapText(A.showAll and "No items" or ("Nothing for the " .. md.label:lower() .. " table in storage"), cols * s - 4 * k, 4)) do
      txt(L.ox + 2 * k, L.oy + 4 * k + (i - 1) * 10 * k, l, PX.dim, true)
    end
  end
  U.scrollbar(L.ox + cols * s + 2 * k, L.oy, rows * s, A.scroll, maxRow, rows, function(v) A.scroll = v end)
  ctx.S.gridRows = rows
  pbtn(L.ox, L.by + L.bh - 16 * k, A.showAll and "Show: all" or "Show: fits", A.showAll, function() A.showAll = not A.showAll; A.scroll = 0 end, nil, cols * s)

  -- right panel
  local x, y, w, h = gx + gw + k, L.by, total - gw - k, L.bh
  bevel(x, y, w, h, PX.panel, PX.hi, PX.lo)
  local ix, iy, iw = x + 4 * k, y + 4 * k, w - 8 * k
  local bottom = y + h - 3 * k
  -- mode buttons
  local bw = math.floor((iw - 4 * k) / 5)
  for i, m in ipairs(M.MODES) do
    local have = A.tables[m.id] ~= nil
    local id = m.id
    pbtn(ix + (i - 1) * (bw + k), iy, fit(m.short, bw - 4 * k), A.mode == id, function() M.setMode(id) end, (not have and A.mode ~= id) and U.px(0x24252A) or nil, bw)
  end
  iy = iy + 14 * k
  if not A.tables[A.mode] then
    U.panelLines(ix, iy, iw, bottom, {
      { "No " .. md.label:lower() .. " table", PX.red, true }, { "" },
      { "Put a wired modem on it, on", PX.dim }, { "the inv computer's cable,", PX.dim }, { "and right-click the modem.", PX.dim } })
    return
  end
  if not st then txt(ix, iy, "Reading the table...", PX.dim); return end

  -- the table's slots as a row of small slots; tap one to take it out
  local names = st.slotNames or {}
  local nSlots = A.mode == "salv" and 0 or math.max(#names, (A.mode == "gem" and 4) or (A.mode == "forge" and 3) or 2)
  if nSlots > 0 then
    local cx = ix
    for i = 1, nSlots do
      local it = st.slots[i]
      U.drawSlot(cx, iy, s, it and { item = it, stock = it.count or 1 } or nil, false)
      local slotN = i
      if it then phit(cx, iy, s, s, function() M.clear(slotN) end) end
      cx = cx + s + k
    end
    local info
    if A.mode == "ench" and st.stats then
      info = string.format("E%d Q%d A%d", math.floor(st.stats.eterna or 0), math.floor(st.stats.quanta or 0), math.floor(st.stats.arcana or 0))
    elseif A.mode == "forge" and st.data and st.data.rarity then info = "-> " .. rarName(st.data.rarity)
    elseif A.mode == "gem" and st.data then info = st.data.canCut and "Ready" or "Not a recipe" end
    if info then txt(cx + 2 * k, iy + 2 * k, fit(info, ix + iw - cx - 2 * k), PX.gold, true) end
    txt(cx + 2 * k, iy + 10 * k, fit("tap = take out", ix + iw - cx - 2 * k), PX.dim)
    iy = iy + s + 3 * k
  end

  local lines, btns = {}, {}
  local function L1(t, c, b, ind) lines[#lines + 1] = { t, c, b, ind } end
  local function wrapAdd(t, c, ind) for _, l in ipairs(U.wrapText(t, iw - (ind and 4 * k or 0))) do L1(l, c, nil, ind) end end
  local function optTabs(n, labelFn)
    local ow = math.floor((iw - (n - 1) * k) / n)
    for i = 1, n do
      local o = i
      pbtn(ix + (i - 1) * (ow + k), iy, fit(labelFn(i), ow - 4 * k), A.opt == i, function() A.opt = o end, nil, ow)
    end
    iy = iy + 14 * k
  end
  local function affixLines(it)
    for _, a in ipairs((it and it.affixes) or {}) do
      wrapAdd(tostring(a.description or a.name or a.id), U.RAR_PX[(rarName(it.rarity) or ""):lower()] or PX.text)
    end
  end
  local held = st.slots[1]
  local selIt = selGp and selGp.item
  if A.mode ~= "salv" and A.mode ~= "gem" and not held then
    if selIt then btns[#btns + 1] = { "Put in table", PX.green, function() M.put(selIt) end } end
  end

  if A.mode == "ench" then
    local d = st.data
    if held and d and d.options and #d.options > 0 then
      A.opt = math.max(1, math.min(A.opt, #d.options))
      optTabs(#d.options, function(i) return "Lv " .. (d.options[i].level or "?") end)
      local o = d.options[A.opt]
      L1("Costs " .. (o.lapisCost or 0) .. " lapis, " .. (o.level or 0) .. " levels", o.canAfford and PX.dim or PX.red)
      for _, e in ipairs(o.enchantments or {}) do wrapAdd(e.displayName or e.name, PX.glint) end
      if not o.allShown then L1("+ more hidden", PX.dim) end
      if d.lapis then L1("Lapis in table: " .. d.lapis, PX.dim) end
      if d.playerLevel then L1("You: level " .. d.playerLevel, PX.dim) end
      btns[#btns + 1] = { "Enchant", U.px(0x6A3D8F), o.canAfford and function() M.enchant(A.opt) end or nil }
      btns[#btns + 1] = { "+ Lapis", U.px(0x2F4F8F), function() M.add(LAPIS, 64, "lapis") end }
    elseif held then
      L1(st.err or "Can't enchant this", PX.orange or PX.red)
      L1("You: level " .. tostring(d and d.playerLevel or "?"), PX.dim)
      btns[#btns + 1] = { "+ Lapis", U.px(0x2F4F8F), function() M.add(LAPIS, 64, "lapis") end }
    else
      L1(selIt and (selIt.displayName or selIt.name) or "Pick an item on the left", selIt and PX.text or PX.dim, true)
      if st.stats then
        L1("Eterna " .. (st.stats.eterna or 0) .. "  Quanta " .. (st.stats.quanta or 0) .. "%", PX.dim)
        L1("Arcana " .. (st.stats.arcana or 0) .. "%  Clues " .. (st.stats.clues or 0), PX.dim)
      end
    end
  elseif A.mode == "forge" then
    local d = st.data
    if held and d and d.options and #d.options > 0 and not d.error then
      A.opt = math.max(1, math.min(A.opt, #d.options))
      optTabs(#d.options, function(i) return "Option " .. i end)
      local o = d.options[A.opt]
      L1((o.sigilCost or 0) .. " sigil, " .. (o.materialCost or 0) .. " mat, " .. (o.levelCost or 0) .. " lv", o.canAfford and PX.dim or PX.red)
      if o.result then
        L1((rarName(o.result.rarity) or "") .. " " .. (o.result.displayName or ""), U.RAR_PX[(rarName(o.result.rarity) or ""):lower()] or PX.text, true)
        affixLines(o.result)
      end
      btns[#btns + 1] = { "Reforge", U.px(0x6A3D8F), o.canAfford and function() M.reforge(A.opt) end or nil }
    elseif held then
      L1(st.err or "Can't reforge yet", PX.red)
    else
      L1(selIt and (selIt.displayName or selIt.name) or "Pick affixed gear", selIt and PX.text or PX.dim, true)
    end
    if held then
      -- material: tap to cycle through the rarities you have
      local have = {}
      for _, m in ipairs(M.MATS) do local n = 0; for _, it in ipairs(ctx.S.items) do if it.name == m.id then n = n + (it.count or 0) end end; if n > 0 then have[#have + 1] = { m = m, n = n } end end
      if #have > 0 then
        local cur = st.slots[2] and st.slots[2].name
        local nxt = have[1]
        for i, hv in ipairs(have) do if hv.m.id == cur then nxt = have[i % #have + 1] end end
        btns[#btns + 1] = { "Mat: " .. rarName(nxt.m.r), PX.btn, function() M.setMat(nxt.m) end }
      end
      btns[#btns + 1] = { "+ Sigils", U.px(0x2F4F8F), function() M.add(REBIRTH, 16, "sigils of rebirth") end }
    end
  elseif A.mode == "aug" then
    local d = st.data
    if held and d and d.affixes and #d.affixes > 0 then
      local n = #d.affixes
      A.opt = math.max(1, math.min(A.opt, n))
      optTabs(n, function(i) return tostring(i) end)
      local a = d.affixes[A.opt]
      L1(tostring(a.name or a.id), PX.gold, true)
      wrapAdd(tostring(a.description or ""), PX.text)
      L1(string.format("Roll %d%%", math.floor((a.roll or 0) * 100 + 0.5)), PX.dim)
      L1((a.alternatives or 0) .. " other affixes possible", PX.dim)
      local c = d.costs or {}
      L1("Upgrade: " .. (c.upgradeSigils or "?") .. " sigils, " .. (c.upgradeLevels or "?") .. " lv", d.canAffordUpgrade and PX.dim or PX.red)
      L1("Reroll: " .. (c.rerollSigils or "?") .. " sigils, " .. (c.rerollLevels or "?") .. " lv", d.canAffordReroll and PX.dim or PX.red)
      local idx = A.opt
      btns[#btns + 1] = { "Upgrade", U.px(0x6A3D8F), (d.canAffordUpgrade and a.canUpgrade) and function() M.upgrade(idx) end or nil }
      btns[#btns + 1] = { "Reroll", U.px(0x6A3D8F), d.canAffordReroll and function() M.reroll(idx) end or nil }
      btns[#btns + 1] = { "+ Sigils", U.px(0x2F4F8F), function() M.add(ENHANCE, 16, "sigils of enhancement") end }
    elseif held then
      L1(st.err or "No affixes to change", PX.red)
      btns[#btns + 1] = { "+ Sigils", U.px(0x2F4F8F), function() M.add(ENHANCE, 16, "sigils of enhancement") end }
    else
      L1(selIt and (selIt.displayName or selIt.name) or "Pick affixed gear", selIt and PX.text or PX.dim, true)
    end
  elseif A.mode == "gem" then
    local d = st.data or {}
    if d.canCut and d.result then
      L1("Result:", PX.dim)
      L1(d.result.displayName or d.result.name, PX.gold, true)
      if d.result.purity then L1(cap(d.result.purity) .. " purity", PX.text) end
      btns[#btns + 1] = { "Cut", U.px(0x6A3D8F), function() M.cut() end }
    elseif held then
      L1("These items don't make a cut", PX.red)
      wrapAdd("Needs: the gem, a 2nd identical gem, gem dust and the purity material.", PX.dim)
    end
    if selIt then
      L1(selIt.displayName or selIt.name, PX.text, true)
      L1("In storage: " .. U.commas(selIt.count or 0), (selIt.count or 0) >= 2 and PX.dim or PX.red)
      btns[#btns + 1] = { "Load gem", PX.green, function() M.loadGem(selIt) end }
    elseif not held then
      L1("Pick a gem you have 2+ of", PX.dim)
    end
  elseif A.mode == "salv" then
    if selIt then
      L1(selIt.displayName or selIt.name, U.RAR_PX[U.rarityOf(selIt) or ""] or PX.text, true)
      btns[#btns + 1] = { "Salvage it", U.px(0xA8403B), function() A.sel = nil; M.salvage({ selIt }) end }
    else
      L1("Pick gear or gems to salvage", PX.dim)
    end
    local shown = {}
    for _, gp in ipairs(list) do for _, m in ipairs(gp.members) do shown[#shown + 1] = m end end
    if #shown > 0 then
      if A.confirm == "all" then
        btns[#btns + 1] = { "Sure? " .. #shown, U.px(0xA8403B), function() A.confirm = nil; A.sel = nil; M.salvage(shown) end }
      else
        btns[#btns + 1] = { "All shown (" .. #shown .. ")", PX.btn, function() A.confirm = "all" end }
      end
      if A.confirm == "all" then wrapAdd("Tap again to salvage all " .. #shown .. " shown items. Use search/filters to narrow it.", PX.red) end
    end
  end

  -- result of the last action
  local last = A.last
  if last and last.mode == A.mode then
    L1("")
    if last.mode == "salv" then
      L1("Last salvage got:", PX.gold)
      for i, g in ipairs(last.got or {}) do
        if i > 8 then break end
        L1(U.commas(g.n) .. " " .. U.pretty(g.id), PX.text, nil, true)
      end
    elseif last.item then
      L1("Got: " .. (last.item.displayName or last.item.name or "?"), PX.green)
      if last.extra and last.extra.enchantments then
        for _, e in ipairs(last.extra.enchantments) do L1(e.displayName or e.name, PX.glint, nil, true) end
      end
      if last.extra and last.extra.newAffix then L1("New affix: " .. U.pretty(last.extra.newAffix), PX.glint, nil, true) end
    end
  end
  if held then btns[#btns + 1] = { "Take out", PX.green, function() A.last = nil; M.clear(A.mode ~= "gem" and 1 or nil) end } end

  local by = U.panelButtons(ix, iw, bottom, btns)
  U.panelLines(ix, iy, iw, by - 2 * k, lines, "apoth:" .. A.mode .. ":" .. A.opt)
end

return M

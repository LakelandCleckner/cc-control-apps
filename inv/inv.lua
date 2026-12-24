-- inv.lua  -  Storage + inventory manager for Refined Storage (AP RS Bridge + Inventory Manager)
-- CC: Tweaked 1.120.x, Advanced Peripherals 0.8.2a, Refined Storage 2.0.x
-- Run: inv          (first run writes inv.cfg; "inv startup" makes it start on boot)

local VERSION = "4.7.0"
local CFG_FILE = "inv.cfg"

---------------------------------------------------------------- config
local cfg = {
  protectHotbar = true,   -- dump / auto-feed never touch hotbar slots 1-9
  feedFromMe    = true,   -- crafting: pull missing ingredients from you + backpacks
  monitorScale  = 0.5,
  sortBy        = "count", -- count | name | mod | rarity | new
  zebra         = true,    -- striped list rows
  gpuText       = 1,       -- Tom's Peripherals GPU: text size (1 or 2)
  uiScale       = 1,       -- wall pixel UI size (nil = auto)
}
local HX = {}   -- helpers grouped in one table (CC allows ~200 locals per chunk)
local function loadCfg()
  if fs.exists(CFG_FILE) then
    local f = fs.open(CFG_FILE, "r"); local t = textutils.unserialize(f.readAll()); f.close()
    if type(t) == "table" then for k, v in pairs(t) do cfg[k] = v end end
  end
end
local function saveCfg()
  local f = fs.open(CFG_FILE, "w"); f.write(textutils.serialize(cfg)); f.close()
end
loadCfg(); saveCfg()

local args = { ... }
if args[1] == "startup" then
  local f = fs.open("startup.lua", "w")
  f.write('shell.run("' .. shell.getRunningProgram() .. '")\n'); f.close()
  print("startup.lua written. inv will start on boot.")
  return
end

---------------------------------------------------------------- peripherals
local rs = peripheral.find("rs_bridge")
if not rs then error("No RS Bridge found next to this computer", 0) end

-- Inventory Managers: one per player. Each needs an RS Bridge name it can reach:
-- a manager touching the computer reaches the bridge by its side name; a manager on a
-- wired modem only reaches peripherals on that same modem network.
local MGRS = {}          -- {p, name, rsName, owner}
local CUR = 1
local im, RS             -- current manager + the RS name it uses
local function isSide(n) for _, s in ipairs(rs and redstone.getSides() or {}) do if s == n then return true end end return false end
local function scanManagers()
  local bridgesSide, bridgesNet = nil, nil
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "rs_bridge") then
      if isSide(n) then bridgesSide = bridgesSide or n else bridgesNet = bridgesNet or n end
    end
  end
  local old = MGRS[CUR] and MGRS[CUR].name
  MGRS = {}
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "inventory_manager") then
      local m = { p = peripheral.wrap(n), name = n }
      m.rsName = isSide(n) and bridgesSide or bridgesNet
      local ok, _, owner = pcall(m.p.getOwner)
      m.owner = (ok and owner) or ("(" .. n .. ": no card)")
      MGRS[#MGRS + 1] = m
    end
  end
  table.sort(MGRS, function(a, b) return a.owner < b.owner end)
  CUR = 1
  for i, m in ipairs(MGRS) do
    if (old and m.name == old) or (not old and m.owner == cfg.lastPlayer) then CUR = i end
  end
  if MGRS[CUR] then im, RS = MGRS[CUR].p, MGRS[CUR].rsName end
end
scanManagers()
if not im then error("No Inventory Manager found next to this computer", 0) end
local ME = "@"                      -- AP magic name for the player inventory

-- turtle crafter (invcraft.lua next to inv.lua): craft anything with a crafting-table recipe
do
  local path = fs.combine(fs.getDir(shell.getRunningProgram()), "invcraft.lua")
  if fs.exists(path) then
    local ok, m = pcall(dofile, path)
    if ok and type(m) == "table" then HX.CR = m; m.init({ rs = rs, isSide = isSide })
    else printError("invcraft.lua: " .. tostring(m)) end
  end
end
-- hover tooltips (invtip.lua; needs the wall viewer's mouse-move events)
do
  local path = fs.combine(fs.getDir(shell.getRunningProgram()), "invtip.lua")
  if fs.exists(path) then
    local ok, m = pcall(dofile, path)
    if ok and type(m) == "table" then HX.TT = m; m.init(HX)
    else printError("invtip.lua: " .. tostring(m)) end
  end
end
-- networked chests (invchest.lua): shown in the Me tab like backpacks
do
  local dir = fs.getDir(shell.getRunningProgram())
  local path = fs.combine(dir, "invchest.lua")
  if fs.exists(path) then
    local ok, m = pcall(dofile, path)
    if ok and type(m) == "table" then HX.CH = m; m.init({ isSide = isSide, dir = dir, mgr = function() return im, RS end })
    else printError("invchest.lua: " .. tostring(m)) end
  end
end

---------------------------------------------------------------- state
local S = {
  tab = "storage",       -- storage | me | craft | jobs
  search = "",
  scroll = 0,
  items = {},            -- RS items
  craftable = {},        -- RS craftable items
  view = {},             -- filtered rows for current tab
  meRows = {},           -- rows for "me" tab
  backpacks = {},        -- detected backpacks {label, kind, slot, curio, name}
  tasks = {},            -- rs.getCraftingTasks()
  jobs = {},             -- jobs this program started
  popup = nil,           -- {kind=..., ...}
  cat = "all",           -- category chip
  rar = {},              -- selected rarities (set)
  mod = nil,             -- mod id filter
  minCount = 0,
  chipOff = 0,
  keyboard = false,      -- on-screen keyboard (monitors)
  status = "Ready", statusCol = colors.lightGray,
  busy = nil,
  freeSlots = nil, used = nil, max = nil,
  online = true,
  running = true,
  gscroll = 0, selKey = nil, grid = {}, hasKbd = false,   -- v4 grid
}

local queue = {}
local function dirty() os.queueEvent("inv_redraw") end
local function setStatus(msg, col) S.status = msg; S.statusCol = col or colors.lightGray; dirty() end
local function enqueue(label, fn)
  for _, q in ipairs(queue) do if q.label == label and label:sub(1, 1) == "~" then return end end
  queue[#queue + 1] = { label = label, fn = fn }
  os.queueEvent("inv_work")
end

---------------------------------------------------------------- helpers
local function short(n)
  n = tonumber(n) or 0
  if n >= 1e9 then return string.format("%.1fG", n / 1e9) end
  if n >= 1e6 then return string.format("%.1fM", n / 1e6) end
  if n >= 1e4 then return string.format("%.1fk", n / 1e3) end
  return tostring(math.floor(n))
end
local function clip(s, w) s = tostring(s or ""); if #s > w then return s:sub(1, math.max(0, w - 1)) .. "~" end return s end
local function keyOf(it) return it.name .. "|" .. (it.nbt or "") end
-- "recently added": remember when each stored item last went up in count (saved in inv_new.dat)
HX.NEW_FILE = "inv_new.dat"
HX.HOUR = 3600000
function HX.now() return os.epoch("utc") end
function HX.newAt(it) return HX.new and HX.new.t[keyOf(it)] or 0 end
function HX.gNew(g)
  if g._new then return g._new end
  local t = 0
  for _, m in ipairs(g.members or { g.item }) do t = math.max(t, HX.newAt(m)) end
  g._new = t
  return t
end
function HX.trackNew(list)
  if not HX.new then
    HX.new = { t = {}, c = {}, saved = 0 }
    if fs.exists(HX.NEW_FILE) then
      local f = fs.open(HX.NEW_FILE, "r"); local d = textutils.unserialize(f.readAll()); f.close()
      if type(d) == "table" and type(d.t) == "table" then HX.new.t, HX.new.c, HX.new.loaded = d.t, d.c or {}, true end
    end
  end
  local N, now = HX.new, HX.now()
  local first = not N.loaded
  local seen, changed = {}, first
  for _, it in ipairs(list) do
    local k, c = keyOf(it), it.count or 0
    seen[k] = true
    local old = N.c[k]
    if old == nil or c > old then N.t[k] = first and 0 or now; changed = true end
    if old ~= c then N.c[k] = c; changed = true end
  end
  for k in pairs(N.c) do if not seen[k] then N.c[k] = nil; N.t[k] = nil; changed = true end end
  N.loaded = true
  if changed then N.dirty = true end
  HX.stockChanged = changed
  if N.dirty and (first or now - N.saved > 60000) then
    local f = fs.open(HX.NEW_FILE, "w"); f.write(textutils.serialize({ t = N.t, c = N.c }, { compact = true })); f.close()
    N.saved, N.dirty = now, false
  end
end

local RARITY_COL = {
  common = colors.white, uncommon = colors.lime, rare = colors.lightBlue,
  epic = colors.purple, mythic = colors.orange, ancient = colors.red,
}
local function rarityOf(it)
  local c = it.components
  if type(c) ~= "table" then return nil end
  local r = c["apotheosis:rarity"]
  if r == nil then return nil end
  if type(r) == "table" then r = r.id or r.name or r[1] end
  r = tostring(r):gsub("^.*:", "")
  return r
end
local function itemColor(it)
  local r = rarityOf(it)
  return (r and RARITY_COL[r]) or colors.white
end

local RARITY_ORDER = { common = 1, uncommon = 2, rare = 3, epic = 4, mythic = 5, ancient = 6 }
local RARITIES = { "common", "uncommon", "rare", "epic", "mythic", "ancient" }
local function modOf(it) return it.name:match("^([^:]+)") or "?" end
local function comp(it, key) local c = it.components; return type(c) == "table" and c[key] or nil end
local function proto(it, key) local p = it.prototype; return type(p) == "table" and p[key] or nil end
local function hasTag(it, prefix)
  local t = it.tags
  if type(t) ~= "table" then return false end
  for k, v in pairs(t) do
    local tag = type(k) == "string" and k or v
    if type(tag) == "string" then
      tag = tag:gsub("^#", "")
      if tag:sub(1, #prefix) == prefix then return true end
    end
  end
  return false
end
local function pretty(id) return (tostring(id):gsub("^.*:", ""):gsub("^.*/", ""):gsub("_", " ")) end
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X" }
local function enchantsOf(it)
  local e = comp(it, "minecraft:enchantments") or comp(it, "minecraft:stored_enchantments")
  if type(e) ~= "table" then return nil end
  local lv = type(e.levels) == "table" and e.levels or e
  local out = {}
  for k, v in pairs(lv) do
    if type(k) == "string" and type(v) == "number" then out[#out + 1] = pretty(k) .. " " .. (ROMAN[v] or tostring(v)) end
  end
  table.sort(out)
  return #out > 0 and out or nil
end
local function affixesOf(it)
  local a = comp(it, "apotheosis:affixes")
  if type(a) ~= "table" then return nil end
  local out = {}
  for k in pairs(a) do if type(k) == "string" then out[#out + 1] = pretty(k) end end
  table.sort(out)
  return #out > 0 and out or nil
end

-- detailed tooltips: tips.lua holds enchant descriptions and affix templates pulled from the mods' lang + data files
HX.TIPS = nil
function HX.tips()
  if HX.TIPS == nil then
    HX.TIPS = false
    if fs.exists("tips.lua") then
      local ok, t = pcall(dofile, "tips.lua")
      if ok and type(t) == "table" then HX.TIPS = t end
    end
  end
  return HX.TIPS or nil
end
function HX.fmtV(x)
  if math.abs(x - math.floor(x + 0.5)) < 0.05 then return tostring(math.floor(x + 0.5)) end
  return string.format("%.1f", x)
end
-- {id, level, name} sorted by name
function HX.enchList(it)
  local e = comp(it, "minecraft:enchantments") or comp(it, "minecraft:stored_enchantments")
  if type(e) ~= "table" then return {} end
  local lv = type(e.levels) == "table" and e.levels or e
  local T, out = HX.tips(), {}
  for k, v in pairs(lv) do
    if type(k) == "string" and type(v) == "number" then out[#out + 1] = { k, v, (T and T.EN[k]) or (pretty(k):gsub("^%l", string.upper)) } end
  end
  table.sort(out, function(a, b) return a[3] < b[3] end)
  return out
end
function HX.enchDesc(id) local T = HX.tips(); return T and T.E[id] or nil end
-- affix id + stored roll (0..1) -> name, filled-in description
function HX.fillTpl(tpl, vals, lvl)
  local i = 0
  local d = tpl:gsub("%%s", function()
    i = i + 1
    local v = vals and vals[i]
    if not v then return "?" end
    local x = v[1] + (v[2] - v[1]) * math.max(0, tonumber(lvl) or 0)
    local st = math.abs(v[5] or 0)
    if st > 0 and v[2] ~= v[1] then
      local sg = v[2] > v[1] and 1 or -1
      x = v[1] + sg * st * math.floor(math.abs(x - v[1]) / st + 1e-6)
    end
    if v[4] == "r" then local n = math.floor(x + 1e-6) + 1; return ROMAN[n] or tostring(n) end
    if v[4] == "i" then return tostring(math.floor(x + 1e-6)) end
    if v[4] == "s" then return (x >= 0 and "+" or "-") .. HX.fmtV(math.abs(x * v[3])) end
    return HX.fmtV(x * v[3])
  end)
  d = d:gsub("%%%%", "%%")
  return d
end
function HX.affixDesc(id, lvl, rar)
  local T = HX.tips()
  local a = T and T.A[id]
  if not a then return pretty(id), nil end
  local vals = a.v and (a.v[rar or ""] or select(2, next(a.v)))
  return a.n, HX.fillTpl(a.d, vals, lvl)
end

-- gems: which gear slots an item counts as (for picking the gem bonus that applies)
function HX.gearCats(it)
  local c = {}
  local function has(...) for _, t in ipairs({ ... }) do if hasTag(it, t) then return true end end return false end
  if has("minecraft:head_armor", "c:armors/helmets", "minecraft:enchantable/head_armor") then c.helmet = true end
  if has("minecraft:chest_armor", "c:armors/chestplates", "minecraft:enchantable/chest_armor") then c.chestplate = true end
  if has("minecraft:leg_armor", "c:armors/leggings", "minecraft:enchantable/leg_armor") then c.leggings = true end
  if has("minecraft:foot_armor", "c:armors/boots", "minecraft:enchantable/foot_armor") then c.boots = true end
  if has("c:tools/shield") or it.name:find("shield") then c.shield = true end
  if has("c:tools/bow", "c:tools/crossbow", "minecraft:enchantable/bow", "minecraft:enchantable/crossbow") then c.bow = true end
  if has("c:tools/trident", "minecraft:enchantable/trident") then c.trident = true end
  if has("minecraft:pickaxes", "minecraft:axes", "minecraft:shovels", "minecraft:hoes", "c:tools/mining_tool", "minecraft:enchantable/mining") then c.breaker = true end
  if has("c:tools/shear", "c:tools/shears") then c.shears = true end
  if has("minecraft:swords", "c:tools/melee_weapon", "minecraft:enchantable/sword", "minecraft:enchantable/weapon") then c.melee_weapon = true end
  if next(c) == nil then
    local am = comp(it, "minecraft:attribute_modifiers") or proto(it, "minecraft:attribute_modifiers")
    if type(am) == "table" and textutils.serialize(am):find("attack_damage") then c.melee_weapon = true end
  end
  return c
end
HX.PURITY = { cracked = 1, chipped = 2, flawed = 3, normal = 4, flawless = 5, perfect = 6 }
function HX.stripNs(v) if type(v) == "table" then v = v.id or v.name or v[1] end return v and tostring(v):gsub("^.*:", "") or nil end
-- gem id + purity -> name, { {class label, text, applies}, ... }; cats = HX.gearCats of the item it sits in (nil = loose gem)
function HX.gemBonuses(gid, purity, cats)
  local T = HX.tips()
  local g = T and T.G and T.G[gid]
  if not g then return pretty(gid), {} end
  local out = {}
  for _, b in ipairs(g.b) do
    local vals = b.v and b.v[purity]
    local ok = (not b.v or vals) and not (b.m and (HX.PURITY[purity] or 0) < (HX.PURITY[b.m] or 0))
    if ok then
      local applies = b.t == "any"
      if cats and type(b.t) == "table" then for _, t in ipairs(b.t) do if cats[t] then applies = true end end end
      out[#out + 1] = { b.c, HX.fillTpl(b.d, vals, 0), applies }
    end
  end
  return g.n, out
end
-- socketed gems of an item: { {id, purity}, ... }
function HX.socketedGems(it)
  local gems, out = comp(it, "apotheosis:socketed_gems"), {}
  if type(gems) ~= "table" then return out end
  for _, g in pairs(gems) do
    local gi = type(g) == "table" and (g.item or g) or nil
    if type(gi) == "table" then
      local gc = gi.components or {}
      local gid = gc["apotheosis:gem"]
      if type(gid) == "table" then gid = gid.id or gid.name or gid[1] end
      if gid then out[#out + 1] = { tostring(gid), HX.stripNs(gc["apotheosis:purity"]) or "normal" } end
    end
  end
  return out
end
-- {id, roll, name, desc} sorted by name
function HX.affixList(it)
  local a = comp(it, "apotheosis:affixes")
  if type(a) ~= "table" then return {} end
  local r, out = rarityOf(it), {}
  for k, v in pairs(a) do
    if type(k) == "string" then
      local n, d = HX.affixDesc(k, v, r)
      out[#out + 1] = { k, tonumber(v) or 0, n, d }
    end
  end
  table.sort(out, function(x, y) return x[3] < y[3] end)
  return out
end

-- attribute modifiers -> readable lines
local ATTR_NAMES = {
  ["generic.attack_damage"] = "Attack damage", ["generic.attack_speed"] = "Attack speed",
  ["generic.armor"] = "Armor", ["generic.armor_toughness"] = "Toughness",
  ["generic.knockback_resistance"] = "Knockback res", ["generic.max_health"] = "Max health",
  ["generic.movement_speed"] = "Move speed", ["generic.luck"] = "Luck",
  ["player.block_interaction_range"] = "Reach", ["player.entity_interaction_range"] = "Attack range",
  ["generic.attack_knockback"] = "Knockback",
}
local function modifiersOf(it)
  local am = comp(it, "minecraft:attribute_modifiers") or proto(it, "minecraft:attribute_modifiers")
  if type(am) ~= "table" then return {} end
  local list = am.modifiers or am
  local out = {}
  for _, m in pairs(list) do if type(m) == "table" and m.type then out[#out + 1] = m end end
  return out
end
local function fmtNum(n) n = tonumber(n) or 0; if n == math.floor(n) then return tostring(math.floor(n)) end return string.format("%.2f", n):gsub("0+$", "") end

-- builds {text, colour} lines describing an item
local function itemInfo(it)
  local L = {}
  local function add(t, c) L[#L + 1] = { t, c or colors.black } end
  local function head(t) L[#L + 1] = { t, colors.blue, true } end
  local r = rarityOf(it)
  add(it.name, colors.gray)
  add("Count: " .. short(it.count) .. "   Stack: " .. tostring(it.maxStackSize or "?"), colors.gray)
  if r then add("Rarity: " .. r:sub(1, 1):upper() .. r:sub(2), (r == "common" or r == "uncommon") and colors.black or ((RARITY_COL[r] == colors.lightBlue) and colors.blue or RARITY_COL[r])) end
  local cn = comp(it, "minecraft:custom_name")
  if type(cn) == "string" and #cn < 60 and not cn:find("{") then add("Named: " .. cn) end

  -- combat / armour stats
  local mods = modifiersOf(it)
  if #mods > 0 then
    head("Stats")
    local dmg, spd, other = nil, nil, {}
    for _, m in ipairs(mods) do
      local key = tostring(m.type):gsub("^.*:", "")
      local amt = tonumber(m.amount) or 0
      if key == "generic.attack_damage" and (m.operation == nil or m.operation == "add_value") then dmg = (dmg or 1) + amt
      elseif key == "generic.attack_speed" and (m.operation == nil or m.operation == "add_value") then spd = (spd or 4) + amt
      else
        local label = ATTR_NAMES[key] or pretty(key)
        local txt
        if m.operation == "add_multiplied_base" or m.operation == "add_multiplied_total" then txt = string.format("%+d%% %s", math.floor(amt * 100 + 0.5), label)
        else txt = (amt >= 0 and "+" or "") .. fmtNum(amt) .. " " .. label end
        if m.slot and m.slot ~= "any" then txt = txt .. " (" .. m.slot .. ")" end
        other[#other + 1] = txt
      end
    end
    if dmg then add("Attack damage: " .. fmtNum(dmg), colors.red) end
    if spd then add("Attack speed: " .. fmtNum(spd), colors.orange) end
    for _, t in ipairs(other) do add(t, colors.green) end
  end

  -- durability
  local maxD = comp(it, "minecraft:max_damage") or proto(it, "minecraft:max_damage")
  if maxD then
    local d = tonumber(comp(it, "minecraft:damage") or 0) or 0
    local left = maxD - d
    local pct = math.floor(left / maxD * 100)
    add("Durability: " .. left .. " / " .. maxD .. " (" .. pct .. "%)", pct > 50 and colors.green or (pct > 20 and colors.orange or colors.red))
  end
  if comp(it, "minecraft:unbreakable") then add("Unbreakable", colors.purple) end
  local db = comp(it, "apotheosis:durability_bonus")
  if db then add(string.format("Durability bonus: +%d%%", math.floor(db * 100 + 0.5)), colors.green) end

  -- affixes (Apotheosis): stat values are computed in game, the roll is stored
  local a = comp(it, "apotheosis:affixes")
  if type(a) == "table" then
    local list = {}
    for k, v in pairs(a) do if type(k) == "string" then list[#list + 1] = { pretty(k), tonumber(v) or 0, (tostring(k):match(":([^/]+)/") or "") } end end
    table.sort(list, function(x, y) return x[1] < y[1] end)
    if #list > 0 then
      head("Affixes (" .. #list .. ")")
      for _, af in ipairs(HX.affixList(it)) do
        add(af[3] .. "  - roll " .. math.floor(math.min(af[2], 1) * 100 + 0.5) .. "%", colors.purple)
        if af[4] then add("  " .. af[4], colors.gray) end
      end
    end
  end

  -- enchantments
  local e = comp(it, "minecraft:enchantments") or comp(it, "minecraft:stored_enchantments")
  if type(e) == "table" then
    local lv = type(e.levels) == "table" and e.levels or e
    local list = {}
    for k, v in pairs(lv) do if type(k) == "string" and type(v) == "number" then list[#list + 1] = { pretty(k), v } end end
    table.sort(list, function(x, y) return x[1] < y[1] end)
    if #list > 0 then
      head((comp(it, "minecraft:stored_enchantments") and "Stored enchants" or "Enchantments") .. " (" .. #list .. ")")
      for _, en in ipairs(HX.enchList(it)) do
        add(en[3] .. " " .. (ROMAN[en[2]] or tostring(en[2])) .. "  (lvl " .. en[2] .. ")", colors.magenta)
        local d = HX.enchDesc(en[1])
        if d then add("  " .. d, colors.gray) end
      end
    end
  end

  -- sockets + gems
  local sockets = comp(it, "apotheosis:sockets")
  local gems = comp(it, "apotheosis:socketed_gems")
  if sockets or gems then
    local glist = {}
    if type(gems) == "table" then
      for _, g in pairs(gems) do
        local gi = type(g) == "table" and (g.item or g) or nil
        if type(gi) == "table" then
          local gc = gi.components or {}
          local gid = gc["apotheosis:gem"]
          if gid then glist[#glist + 1] = pretty(gid) .. (gc["apotheosis:purity"] and (" (" .. pretty(gc["apotheosis:purity"]) .. ")") or "") end
        end
      end
    end
    head("Sockets: " .. #glist .. " / " .. tostring(sockets or #glist))
    local cats = HX.gearCats(it)
    for _, sg in ipairs(HX.socketedGems(it)) do
      local n, bl = HX.gemBonuses(sg[1], sg[2], cats)
      add(n .. " (" .. sg[2]:sub(1, 1):upper() .. sg[2]:sub(2) .. ")", colors.cyan)
      local any = false
      for _, b in ipairs(bl) do if b[3] then add("  " .. b[2], colors.gray); any = true end end
      if not any then for _, b in ipairs(bl) do add("  " .. b[1] .. ": " .. b[2], colors.gray) end end
    end
  end
  local gem = comp(it, "apotheosis:gem")
  if gem then
    head("Gem")
    local pu = HX.stripNs(comp(it, "apotheosis:purity")) or "normal"
    local n, bl = HX.gemBonuses(type(gem) == "table" and (gem.id or gem[1]) or tostring(gem), pu, nil)
    add(n .. "  - " .. pu:sub(1, 1):upper() .. pu:sub(2), colors.cyan)
    for _, b in ipairs(bl) do add(b[1] .. ": " .. b[2], colors.gray) end
  end

  -- food / potion
  local food = proto(it, "minecraft:food") or comp(it, "minecraft:food")
  if type(food) == "table" then add("Food: " .. fmtNum(food.nutrition or 0) .. " hunger, " .. fmtNum(food.saturation or 0) .. " saturation", colors.brown == nil and colors.black or colors.orange) end
  local pot = comp(it, "minecraft:potion_contents")
  if type(pot) == "table" and pot.potion then add("Potion: " .. pretty(pot.potion), colors.magenta) end

  for _, f in ipairs({ { "apotheosis:from_boss", "Dropped by a boss" }, { "apotheosis:from_chest", "From a chest" }, { "apotheosis:from_trader", "From a trader" }, { "apotheosis:from_mob", "Dropped by a mob" } }) do
    if comp(it, f[1]) then add(f[2], colors.gray) end
  end

  -- anything else stored on the item
  local known = { ["minecraft:attribute_modifiers"] = 1, ["minecraft:max_damage"] = 1, ["minecraft:damage"] = 1, ["minecraft:enchantments"] = 1,
    ["minecraft:stored_enchantments"] = 1, ["minecraft:custom_name"] = 1, ["minecraft:unbreakable"] = 1, ["minecraft:potion_contents"] = 1, ["minecraft:food"] = 1 }
  local extra = {}
  if type(it.components) == "table" then
    for k in pairs(it.components) do
      if type(k) == "string" and not known[k] and not k:find("^apotheosis:") then extra[#extra + 1] = pretty(k) end
    end
  end
  if #extra > 0 then table.sort(extra); add("Other data: " .. table.concat(extra, ", "), colors.gray) end
  return L
end

local CATS = {
  { id = "all",   label = "All",       test = function() return true end },
  { id = "gear",  label = "Gear",      test = function(it) return rarityOf(it) ~= nil or proto(it, "minecraft:max_damage") ~= nil or comp(it, "minecraft:max_damage") ~= nil end },
  { id = "affix", label = "Affixed",   test = function(it) return rarityOf(it) ~= nil end },
  { id = "ench",  label = "Enchanted", test = function(it) return enchantsOf(it) ~= nil end },
  { id = "mat",   label = "Materials", test = function(it)
      return hasTag(it, "c:ingots") or hasTag(it, "c:ores") or hasTag(it, "c:raw_materials") or hasTag(it, "c:gems")
        or hasTag(it, "c:dusts") or hasTag(it, "c:nuggets") or hasTag(it, "c:storage_blocks") end },
  { id = "gems",  label = "Gems",      test = function(it) return comp(it, "apotheosis:gem") ~= nil or it.name == "apotheosis:gem" end },
  { id = "food",  label = "Food",      test = function(it) return proto(it, "minecraft:food") ~= nil or hasTag(it, "c:foods") end },
  { id = "tools", label = "Tools",     test = function(it) return hasTag(it, "c:tools") or hasTag(it, "minecraft:pickaxes") or hasTag(it, "minecraft:axes") or hasTag(it, "minecraft:shovels") end },
  { id = "armor", label = "Armor",     test = function(it) return hasTag(it, "c:armors") or proto(it, "minecraft:equippable") ~= nil or hasTag(it, "minecraft:head_armor") or hasTag(it, "minecraft:chest_armor") end },
  { id = "craft", label = "Craftable", test = function(it) return it.isCraftable == true end },
  { id = "new",   label = "New (1h)",  test = function(it) return HX.newAt(it) > HX.now() - HX.HOUR end },
}
local CAT_BY_ID = {}
for _, c in ipairs(CATS) do CAT_BY_ID[c.id] = c end
local MINCOUNTS = { 0, 64, 1000, 10000 }

local function isBackpack(name)
  return name and (name:find("backpack") ~= nil)
end
-- anything with an item inventory the Inventory Manager can open (backpacks, shulker boxes)
function HX.isContainer(name)
  return name and (isBackpack(name) or name:find("shulker_box") ~= nil)
end
local function bpLabel(name)
  if name:find("shulker_box") then return "Shulker" end
  if name:find("infinity_backpack") then return "Infinity" end
  if name:find("sophisticatedbackpacks") then return "Backpack" end
  return (name:gsub("^.*:", ""):gsub("_", " "))
end

-- run a peripheral call, turn errors into (nil, msg)
local function try(fn, ...)
  if RS == nil then return nil, "This manager can't reach the RS Bridge (put both on the same modem network)" end
  local ok, a, b = pcall(fn, ...)
  if not ok then
    local msg = tostring(a)
    if msg:find("memory card") or msg:find("bound to a player") then S.online = false; msg = "Player offline / no memory card" end
    return nil, msg
  end
  return a, b
end

-- filter that matches exactly this item (same components), count n
local function exactFilter(it, n)
  return { name = it.name, nbtHash = (it.nbt ~= "*") and (it.nbt or "") or nil, count = math.floor(n) }  -- "*" = chest item, match by name
end

local function useManager(i)
  if MGRS[i] then CUR = i; im, RS = MGRS[i].p, MGRS[i].rsName end
end

---------------------------------------------------------------- data refresh (worker only)
local function refreshItems()
  local list, err = try(rs.getItems)
  if not list then setStatus("RS: " .. tostring(err), colors.red); return end
  S.items = list
  HX.stockChanged = true
  HX.trackNew(list)
  if HX.stockChanged then HX.stockVer = (HX.stockVer or 0) + 1 end
  local cr = try(rs.getCraftableItems)
  -- the craftable list is ~10k long with the turtle: only replace it when the RS pattern list changed
  local sig = {}
  for _, it in ipairs(cr or {}) do sig[#sig + 1] = it.name end
  sig = table.concat(sig, ",")
  if sig ~= HX.craftSig or not HX.craftMerged then
    S.craftable = cr or {}
    if HX.CR then S.craftable = HX.CR.merge(S.craftable) end
    HX.craftSig = sig; HX.craftMerged = not HX.CR or HX.CR.count() > 0
    HX.craftVer = (HX.craftVer or 0) + 1
  end
  S.used = try(rs.getUsedItemStorage); S.max = try(rs.getMaxItemStorage)
end

local function findBackpacks(invList)
  local found = {}
  for slot, it in pairs(invList or {}) do
    if HX.isContainer(it.name) then
      found[#found + 1] = { label = bpLabel(it.name), kind = "inv", slot = slot, name = it.name }
    end
  end
  if im.listCurios then
    local cur = try(im.listCurios)
    for id, slots in pairs(cur or {}) do
      for slot, it in pairs(slots) do
        if type(it) == "table" and HX.isContainer(it.name) then
          found[#found + 1] = { label = bpLabel(it.name), kind = "curio", curio = id, slot = slot, name = it.name }
        end
      end
    end
  end
  table.sort(found, function(a, b) return a.label < b.label end)
  -- make labels unique
  local seen = {}
  for _, bp in ipairs(found) do
    seen[bp.label] = (seen[bp.label] or 0) + 1
    if seen[bp.label] > 1 then bp.label = bp.label .. " " .. seen[bp.label] end
  end
  if HX.CH then HX.CH.add(found) end
  return found
end

local function wrapBp(bp)
  if bp.kind == "chest" then return HX.CH.wrap(bp) end
  local w, err
  if bp.kind == "inv" then w, err = try(im.wrapStorageItem, bp.slot)
  else w, err = try(im.wrapCuriosStorageItem, bp.curio, bp.slot) end
  if not w then return nil, err or "Backpack not reachable" end
  if not w.isItemStorage() then return nil, "Not an item storage" end
  return w
end

local function slotLabel(slot)
  if slot <= 9 then return "H" .. slot end
  if slot <= 36 then return tostring(slot) end
  if slot <= 40 then return ({ "Ft", "Lg", "Ch", "Hd" })[slot - 36] end
  return "Off"
end

local function refreshMe()
  local inv, err = try(im.list)
  if not inv then setStatus(err, colors.red); S.meRows = {}; S.backpacks = {}; return end
  S.online = true
  S.freeSlots = try(im.getEmptySlots)
  S.backpacks = findBackpacks(inv)
  local rows = {}
  -- curios slots (rings, belts, charms...): shown as their own section
  local curRows = {}
  S.curioTypes = {}
  if im.listCurios then
    local cur = try(im.listCurios) or {}
    local sizes = (im.getCuriosSizes and try(im.getCuriosSizes)) or {}
    local base = 1
    for _, slots in pairs(cur) do for sl in pairs(slots) do if sl == 0 then base = 0 end end end
    local ids, seen = {}, {}
    for id in pairs(sizes) do ids[#ids + 1] = id; seen[id] = true end
    for id in pairs(cur) do if not seen[id] then ids[#ids + 1] = id end end
    table.sort(ids)
    for _, id in ipairs(ids) do
      local slots = cur[id] or {}
      local n = tonumber(sizes[id]) or 0
      for sl in pairs(slots) do n = math.max(n, sl - base + 1) end
      if n > 0 then
        local ct = { id = id, slots = {} }
        for i = 0, n - 1 do
          local sl = i + base
          local it = slots[sl]
          if type(it) ~= "table" or not it.name then it = nil end
          ct.slots[#ct.slots + 1] = { slot = sl, item = it }
          if it then curRows[#curRows + 1] = { item = it, src = "curio", curio = id, slot = sl, tag = id } end
        end
        S.curioTypes[#S.curioTypes + 1] = ct
      end
    end
  end
  rows[#rows + 1] = { header = (MGRS[CUR] and MGRS[CUR].owner or "You") .. " (" .. tostring(S.freeSlots or "?") .. " free)" }
  local slots = {}
  for slot in pairs(inv) do slots[#slots + 1] = slot end
  table.sort(slots)
  for _, slot in ipairs(slots) do
    local it = inv[slot]
    rows[#rows + 1] = { item = it, src = "me", slot = slot, tag = slotLabel(slot) }
  end
  for bi, bp in ipairs(S.backpacks) do
    local w, e = wrapBp(bp)
    local contents = w and try(w.list) or nil
    local n = 0
    local bslots = {}
    for s in pairs(contents or {}) do bslots[#bslots + 1] = s; n = n + 1 end
    table.sort(bslots)
    rows[#rows + 1] = { header = bp.label .. (w and (" (" .. n .. " stacks)") or (" - " .. tostring(e))) }
    for _, s in ipairs(bslots) do
      rows[#rows + 1] = { item = contents[s], src = "bp", bp = bi, slot = s, tag = tostring(s) }
    end
  end
  if #curRows > 0 then
    rows[#rows + 1] = { header = "Curios (" .. #curRows .. ")" }
    for _, r in ipairs(curRows) do rows[#rows + 1] = r end
  end
  S.meRows = rows
end

local function refreshTasks()
  S.tasks = try(rs.getCraftingTasks) or {}
end

---------------------------------------------------------------- views
-- searchable text: display name, id, enchant names, affix names, socketed gem names (cached on the item)
function HX.searchText(it)
  if it._st then return it._st end
  local parts = { (it.displayName or ""):lower(), it.name:lower(), rarityOf(it) or "" }
  local pu = comp(it, "apotheosis:purity")
  if pu then parts[#parts + 1] = tostring(HX.stripNs(pu)) end
  for _, e in ipairs(HX.enchList(it)) do parts[#parts + 1] = e[3]:lower() end
  for _, a in ipairs(HX.affixList(it)) do parts[#parts + 1] = tostring(a[3]):lower() end
  for _, g in ipairs(HX.socketedGems(it)) do parts[#parts + 1] = (HX.gemBonuses(g[1], g[2])):lower() end
  local gem = comp(it, "apotheosis:gem")
  if gem then parts[#parts + 1] = (HX.gemBonuses(type(gem) == "table" and (gem.id or gem[1]) or tostring(gem), "normal")):lower() end
  it._st = table.concat(parts, "|")
  return it._st
end
-- words separated by spaces must all match; commas give alternatives ("sword sharp, axe")
function HX.matchGroup(it, q)
  -- "quoted phrases" must match exactly, spaces included
  for ph in q:gmatch('"([^"]+)"') do
    if not HX.searchText(it):find(ph, 1, true) then return false end
  end
  q = q:gsub('"[^"]*"?', " ")
  for word in q:gmatch("%S+") do
    local c, rest = word:sub(1, 1), word:sub(2)
    if c == "@" then
      if modOf(it):sub(1, #rest) ~= rest then return false end
    elseif c == "#" then
      if not hasTag(it, rest) then return false end
    elseif c == "$" then
      local r = rarityOf(it)
      if not r or r:sub(1, #rest) ~= rest then return false end
    else
      if not HX.searchText(it):find(word, 1, true) then return false end
    end
  end
  return true
end
local function matches(it, q)
  if q == "" then return true end
  q = q:lower()
  if not q:find(",", 1, true) then return HX.matchGroup(it, q) end
  for grp in q:gmatch("[^,]+") do
    if grp:find("%S") and HX.matchGroup(it, grp) then return true end
  end
  return false
end

local function anyRarity() return next(S.rar) ~= nil end
local function passFilters(it, count)
  if not matches(it, S.search) then return false end
  if S.cat ~= "all" and not CAT_BY_ID[S.cat].test(it) then return false end
  if anyRarity() then local r = rarityOf(it); if not r or not S.rar[r] then return false end end
  if S.mod and modOf(it) ~= S.mod then return false end
  if S.minCount > 0 and (count or it.count or 0) < S.minCount then return false end
  return true
end
local function activeFilters()
  local n = 0
  if S.cat ~= "all" then n = n + 1 end
  if anyRarity() then n = n + 1 end
  if S.mod then n = n + 1 end
  if S.minCount > 0 then n = n + 1 end
  return n
end

local function nameOf(r)
  local n = r._nm
  if not n then n = (r.item.displayName or r.item.name):lower(); r._nm = n end
  return n
end
local SORTS = {
  count = function(a, b)
    local ca = a.stock or a.item.count or 0; local cb = b.stock or b.item.count or 0
    if ca == cb then return nameOf(a) < nameOf(b) end
    return ca > cb
  end,
  name = function(a, b) return nameOf(a) < nameOf(b) end,
  mod = function(a, b)
    local ma, mb = modOf(a.item), modOf(b.item)
    if ma == mb then return nameOf(a) < nameOf(b) end
    return ma < mb
  end,
  rarity = function(a, b)
    local ra, rb = RARITY_ORDER[rarityOf(a.item) or ""] or 0, RARITY_ORDER[rarityOf(b.item) or ""] or 0
    if ra == rb then return nameOf(a) < nameOf(b) end
    return ra > rb
  end,
  new = function(a, b)
    local ta, tb = HX.gNew(a), HX.gNew(b)
    if ta == tb then return nameOf(a) < nameOf(b) end
    return ta > tb
  end,
}

local function buildView()
  local v = {}
  if S.tab == "storage" then
    for _, it in ipairs(S.items) do if passFilters(it) then v[#v + 1] = { item = it } end end
  elseif S.tab == "craft" then
    local stock = {}
    for _, it in ipairs(S.items) do stock[keyOf(it)] = it.count end
    for _, it in ipairs(S.craftable) do
      local st = stock[keyOf(it)] or 0
      if passFilters(it, st) then v[#v + 1] = { item = it, stock = st } end
    end
  elseif S.tab == "me" then
    for _, r in ipairs(S.meRows) do
      if r.header or passFilters(r.item) then v[#v + 1] = r end
    end
  elseif S.tab == "jobs" then
    for _, j in ipairs(S.jobs) do v[#v + 1] = { job = j } end
    for _, t in ipairs(S.tasks) do
      local mine = false
      for _, j in ipairs(S.jobs) do if j.id == t.bridgeId then mine = true end end
      if not mine then v[#v + 1] = { task = t } end
    end
  end
  if S.tab == "storage" or S.tab == "craft" then
    table.sort(v, SORTS[cfg.sortBy] or SORTS.count)
  end
  S.view = v
end

---------------------------------------------------------------- actions (worker)
local function destHandler(dest)
  -- returns an object with importItem(from, filter) for "me" or a backpack index
  if dest == "me" then
    return { importItem = function(from, f) return im.importItem(from, f) end }
  end
  local bp = S.backpacks[dest]
  if not bp then return nil, "Backpack gone" end
  return wrapBp(bp)
end

local function destName(dest) return dest == "me" and "you" or (S.backpacks[dest] and S.backpacks[dest].label or "?") end

local function pullItem(it, n, dest)
  local h, err = destHandler(dest)
  if not h then return setStatus(err, colors.red) end
  local moved, e = try(h.importItem, RS, exactFilter(it, n))
  if not moved then return setStatus("Pull failed: " .. tostring(e), colors.red) end
  if moved == 0 then setStatus("Nothing moved (full?)", colors.orange)
  else setStatus("Sent " .. moved .. "x " .. (it.displayName or it.name) .. " to " .. destName(dest), colors.lime) end
  return moved
end

local function dumpPlayer()
  local inv, err = try(im.list)
  if not inv then return setStatus(err, colors.red) end
  local total = 0
  for slot, it in pairs(inv) do
    local skip = slot > 36 or isBackpack(it.name) or (cfg.protectHotbar and slot <= 9)
    if not skip then
      local m = try(im.exportItem, RS, { fromSlot = slot })
      total = total + (m or 0)
    end
  end
  setStatus("Dumped " .. total .. " items into storage", colors.lime)
end

local function emptyBackpack(bi)
  local w, err = wrapBp(S.backpacks[bi])
  if not w then return setStatus(err, colors.red) end
  local m, e = try(w.exportItem, RS)
  if not m then return setStatus("Failed: " .. tostring(e), colors.red) end
  setStatus("Moved " .. m .. " items from " .. S.backpacks[bi].label .. " to storage", colors.lime)
end

local function moveFromRow(row, to)  -- to: "rs" | "me" | backpack index
  local filter = { fromSlot = row.slot }
  local m, e
  if row.src == "curio" then
    if to == "rs" then m, e = try(im.exportCuriosItem, row.curio, RS, filter)
    elseif to == "me" then m, e = try(im.exportCuriosItem, row.curio, ME, filter)
    else return setStatus("Move curios to storage or to you first", colors.orange) end
  elseif row.src == "me" then
    if to == "rs" then m, e = try(im.exportItem, RS, filter)
    else
      local w, err = wrapBp(S.backpacks[to]); if not w then return setStatus(err, colors.red) end
      m, e = try(w.importItem, ME, filter)
    end
  else
    local w, err = wrapBp(S.backpacks[row.bp]); if not w then return setStatus(err, colors.red) end
    if to == "rs" then m, e = try(w.exportItem, RS, filter)
    elseif to == "me" then m, e = try(w.exportItem, ME, filter)
    else
      local w2, err2 = wrapBp(S.backpacks[to]); if not w2 then return setStatus(err2, colors.red) end
      -- backpack -> backpack: hop through the player inventory
      m, e = try(w.exportItem, ME, filter)
      if m and m > 0 then try(w2.importItem, ME, exactFilter(row.item, m)) end
    end
  end
  if not m then return setStatus("Move failed: " .. tostring(e), colors.red) end
  setStatus("Moved " .. m .. "x " .. (row.item.displayName or row.item.name), m > 0 and colors.lime or colors.orange)
end

-- cursor moves, Minecraft style. A location is {kind="rs"} | {kind="me", slot} | {kind="bp", bp, slot} | {kind="curio", curio, slot}.
-- Everything goes through the RS network as the hub, so any pair of places works.
function HX.toRS(loc, n)
  local f = { fromSlot = loc.slot, count = n }
  if loc.kind == "me" then return try(im.exportItem, RS, f)
  elseif loc.kind == "bp" then
    local w, err = wrapBp(S.backpacks[loc.bp]); if not w then return nil, err end
    return try(w.exportItem, RS, f)
  elseif loc.kind == "curio" then return try(im.exportCuriosItem, loc.curio, RS, f) end
  return nil, "?"
end
function HX.fromRS(loc, it, n)
  local f = exactFilter(it, n)
  f.toSlot = loc.slot
  if loc.kind == "me" then return try(im.importItem, RS, f)
  elseif loc.kind == "bp" then
    local w, err = wrapBp(S.backpacks[loc.bp]); if not w then return nil, err end
    return try(w.importItem, RS, f)
  elseif loc.kind == "curio" then return try(im.importCuriosItem, loc.curio, RS, f) end
  return nil, "?"
end
function HX.sameItem(a, b) return a and b and a.name == b.name and (a.nbt or "") == (b.nbt or "") end
-- Minecraft rules: empty slot = place; same item = merge (overflow stays on the cursor);
-- different item = swap (the old item lands on your cursor). Returns the new cursor (or nil).
function HX.moveHeld(h, dest, occ)
  local src, it, n = h.loc, h.item, h.n
  local label = it.displayName or it.name
  if dest.kind == "rs" then
    local m, e = HX.toRS(src, n)
    if not m then setStatus("Store failed: " .. tostring(e), colors.red); return h end
    setStatus("Stored " .. m .. "x " .. label, colors.lime)
    return nil
  end
  local swap = occ and not HX.sameItem(occ, it)
  local oc = occ and (occ.count or 1) or 0
  if swap then
    local mo = HX.toRS(dest, oc)
    if not mo or mo == 0 then setStatus("Couldn't pick up what's in that slot", colors.orange); return h end
    oc = mo
  end
  local m, left, e = 0, 0, nil
  if src.kind == "rs" then
    m, e = HX.fromRS(dest, it, n); m = m or 0; left = n - m
  else
    local t; t, e = HX.toRS(src, n); t = t or 0
    if t > 0 then local m2, e2 = HX.fromRS(dest, it, t); m = m2 or 0; e = e or e2 end
    left = t - m
  end
  local nh
  if swap then
    -- the old item: back into the slot you picked from if that slot is now empty, else it waits in storage
    local home = { kind = "rs" }
    if src.kind ~= "rs" and n >= (it.count or 1) then
      local f = exactFilter(occ, oc); f.toSlot = src.slot
      local back
      if src.kind == "me" then back = try(im.importItem, RS, f)
      elseif src.kind == "bp" then local w = wrapBp(S.backpacks[src.bp]); back = w and try(w.importItem, RS, f)
      elseif src.kind == "curio" then back = try(im.importCuriosItem, src.curio, RS, f) end
      if back and back >= oc then home = src end
    end
    nh = { loc = home, item = occ, n = oc }
  elseif left > 0 then
    nh = { loc = { kind = "rs" }, item = it, n = left }
  end
  if m == 0 then setStatus("Couldn't place there" .. (e and (" (" .. tostring(e) .. ")") or ""), colors.orange)
  elseif swap then setStatus("Swapped: now holding " .. (occ.displayName or occ.name), colors.lime)
  else setStatus("Placed " .. m .. "x " .. label, colors.lime) end
  return nh
end

-- push missing crafting ingredients from player + backpacks into RS. returns table of still-missing
local function feedMissing(missing)
  local still = {}
  local inv = try(im.list) or {}
  for _, m in ipairs(missing) do
    local need = m.count or 0
    if m.type == nil then -- items only (fluids carry a "type" table)
      for slot, it in pairs(inv) do
        if need <= 0 then break end
        local okSlot = slot <= 36 and not (cfg.protectHotbar and slot <= 9)
        if okSlot and it.name == m.name and (it.nbt or "") == (m.nbt or "") then
          local moved = try(im.exportItem, RS, { fromSlot = slot, count = need }) or 0
          need = need - moved
        end
      end
      for _, bp in ipairs(S.backpacks) do
        if need <= 0 then break end
        local w = wrapBp(bp)
        if w then
          local moved = try(w.exportItem, RS, exactFilter(m, need)) or 0
          need = need - moved
        end
      end
    end
    if need > 0 then still[#still + 1] = { name = m.name, displayName = m.displayName, count = need } end
  end
  return still
end

local function startCraft(it, n, deliver, entry)
  local job, err = try(rs.craftItem, { name = it.name, count = n })
  if not job then return setStatus("Craft failed: " .. tostring(err), colors.red) end
  entry = entry or {}
  entry.job = job; entry.id = job.getId(); entry.item = it; entry.count = n
  entry.deliver = deliver; entry.mgr = entry.mgr or CUR; entry.state = "calc"; entry.msg = "Calculating"
  if not entry.listed then entry.listed = true; table.insert(S.jobs, 1, entry) end
  setStatus("Requested " .. n .. "x " .. (it.displayName or it.name), colors.lime)
end

local function pollJobs()
  for _, j in ipairs(S.jobs) do
    if j.state == "calc" or j.state == "crafting" then
      local job = j.job
      local msg = job.getDebugMessage and job.getDebugMessage() or nil
      if job.isDone() or msg == "JOB_DONE" then
        j.state = "done"; j.msg = "Done"
        if j.deliver then
          local saved, savedBp = CUR, S.backpacks
          useManager(j.mgr or CUR)
          S.backpacks = findBackpacks(try(im.list) or {})
          pullItem(j.item, j.count, j.deliver)
          useManager(saved); S.backpacks = savedBp
        end
        refreshItems()
      elseif msg == "MISSING_ITEMS" then
        local missing = job.getMissingItems() or {}
        if cfg.feedFromMe and not j.retried and S.online then
          refreshMe()
          local still = feedMissing(missing)
          if #still == 0 then
            j.retried = true
            startCraft(j.item, j.count, j.deliver, j)
            j.msg = "Fed from your inventory, retrying"
          else
            j.state = "error"; j.missing = still
            j.msg = "Missing " .. #still .. " ingredient(s)"
          end
        else
          j.state = "error"; j.missing = missing; j.msg = "Missing " .. #missing .. " ingredient(s)"
        end
      elseif job.isCanceled() then
        j.state = "error"; j.msg = "Canceled"
      elseif job.isCalculationNotSuccessful() or (job.hasErrorOccurred() and msg ~= "CALCULATION_STARTED") then
        j.state = "error"; j.msg = tostring(msg or "Error")
      elseif job.isCraftingStarted() then
        j.state = "crafting"
        local tot, prog = job.getTotalItems(), job.getItemProgress()
        j.msg = "Crafting"
        for _, t in ipairs(S.tasks) do
          if t.bridgeId == j.id then j.msg = string.format("Crafting %d%%", math.floor(t.completion or 0)) end
        end
      end
    end
  end
end

-- craft with RS (item has a pattern) or the crafting turtle (any crafting-table recipe)
function HX.craftAny(it, n, dest)
  local CR = HX.CR
  if it.rsPattern or it.isCraftable or not (CR and CR.can(it.name)) then
    if cfg.feedFromMe then refreshMe() end
    startCraft(it, n, dest); refreshTasks(); return
  end
  refreshItems()
  local plan = CR.plan(it.name, n, CR.stockFrom(S.items))
  if not plan.ok and cfg.feedFromMe and next(plan.missing) and S.online then
    refreshMe()
    local miss = {}
    for id, c in pairs(plan.missing) do miss[#miss + 1] = { name = id, displayName = CR.label(id), count = c } end
    local still = feedMissing(miss)
    if #still < #miss then refreshItems(); plan = CR.plan(it.name, n, CR.stockFrom(S.items)) end
  end
  if not plan.ok then
    local parts = {}
    for id, c in pairs(plan.missing) do parts[#parts + 1] = c .. "x " .. CR.label(id) end
    S.cplanKey = nil
    return setStatus("Can't craft, missing " .. (#parts > 0 and table.concat(parts, ", ") or tostring(plan.err)), colors.red)
  end
  S.tcraft = { item = it, n = n, msg = "Starting" }
  local ok, err = CR.run(plan, function(m) S.tcraft.msg = m; setStatus("Turtle: " .. m, colors.yellow) end)
  S.tcraft = nil; S.cplanKey = nil
  refreshItems()
  if not ok then return setStatus("Turtle craft stopped: " .. tostring(err), colors.red) end
  if dest then
    local plain
    for _, x in ipairs(S.items) do if x.name == it.name and x.nbt == nil then plain = x end end
    if plain then pullItem(plain, n, dest) end
  end
  setStatus("Crafted " .. n .. "x " .. (it.displayName or it.name), colors.lime)
end

---------------------------------------------------------------- drawing
local targets = {}   -- {dev, win, w, h, name, hits}
local NATIVE = term.current()

-- softer, modern palette (brown is reused as the row stripe colour)
local THEME = {
  [colors.black] = 0x14161B, [colors.brown] = 0x1D212A, [colors.gray] = 0x2C323D, [colors.lightGray] = 0xA3ACBA,
  [colors.white] = 0xE8EBF0, [colors.blue] = 0x2F5D8C, [colors.cyan] = 0x56C2CF, [colors.lightBlue] = 0x74B9F7,
  [colors.green] = 0x3E9B57, [colors.lime] = 0x86DC93, [colors.red] = 0xD75A55, [colors.orange] = 0xF0A24E,
  [colors.yellow] = 0xF3CF5A, [colors.purple] = 0xA986F5, [colors.magenta] = 0xE184E1, [colors.pink] = 0xF4A3C6,
}
---------------------------------------------------------------- Tom's Peripherals GPU screen
-- A term-like object that draws onto a GPU + Bitmap Monitors, so the same UI code works.
local GLYPH_W = { [" "] = 5, ["!"] = 1, ['"'] = 4, ["'"] = 2, ["("] = 4, [")"] = 4, ["*"] = 4, [","] = 1, ["."] = 1,
  [":"] = 1, [";"] = 1, ["<"] = 4, [">"] = 4, ["@"] = 6, I = 3, ["["] = 3, ["]"] = 3, ["`"] = 2, f = 4, i = 1, k = 4,
  l = 2, t = 3, ["{"] = 4, ["|"] = 1, ["}"] = 4, ["~"] = 6 }
local GPU_CHARS = { ["\4"] = "*", ["\16"] = ">", ["\17"] = "<", ["\30"] = "^", ["\31"] = "v", ["\127"] = "|", ["\7"] = "*" }
local function argb(c)
  local rgb = THEME[c] or 0xFFFFFF
  return rgb + 0xFF000000 - 0x100000000   -- signed ARGB, full alpha
end
local function textW(str, size)
  local n = 0
  for ch in str:gmatch(".") do n = n + ((GLYPH_W[ch] or 5) + 1) * size end
  return n
end
local function gpuTerm(gpu)
  local size = cfg.gpuText == 2 and 2 or 1
  local CW, CH = 6 * size, 10 * size
  local pw, ph = gpu.getSize()
  local cols, rows = math.floor(pw / CW), math.floor(ph / CH)
  local t = { fg = colors.white, bg = colors.black, x = 1, y = 1, CW = CW, CH = CH }
  function t.getSize() return cols, rows end
  function t.isColor() return true end
  function t.setTextScale() end
  function t.setPaletteColour() end
  t.setPaletteColor = t.setPaletteColour
  function t.setCursorPos(x, y) t.x, t.y = x, y end
  function t.setTextColor(c) t.fg = c end
  t.setTextColour = t.setTextColor
  function t.setBackgroundColor(c) t.bg = c end
  t.setBackgroundColour = t.setBackgroundColor
  function t.clear() gpu.fill(argb(t.bg)) end
  function t.write(str)
    str = tostring(str)
    if t.y < 1 or t.y > rows then t.x = t.x + #str; return end
    if t.x < 1 then str = str:sub(2 - t.x); t.x = 1 end
    local n = math.min(#str, cols - t.x + 1)
    if n <= 0 then t.x = t.x + #str; return end
    str = str:sub(1, n)
    local x0, y0 = (t.x - 1) * CW + 1, (t.y - 1) * CH + 1
    gpu.filledRectangle(x0, y0, n * CW, CH, argb(t.bg))
    local txt = (str:gsub("[\0-\31\127]", function(c) return GPU_CHARS[c] or " " end)):gsub("%s+$", "")
    local lead = #txt:match("^%s*")
    txt = txt:sub(lead + 1)
    if #txt > 0 then
      local span = n * CW - lead * CW
      while #txt > 0 and textW(txt, size) > span do txt = txt:sub(1, -2) end
      local tx = x0 + lead * CW
      if #txt > 0 and tx - 1 + textW(txt, size) <= pw then
        pcall(gpu.drawText, tx, y0 + size, txt, argb(t.fg), -1, size, 1)
      end
    end
    t.x = t.x + #str
  end
  function t.setVisible(v) if v then pcall(gpu.sync) end end
  return t
end

local function setupTargets()
  targets = {}
  S.hasKbd = false
  local tw, th = term.getSize()
  local tt = { dev = NATIVE, name = "term" }
  targets[1] = tt
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "monitor") then
      local m = peripheral.wrap(name)
      if m.isColor() then
        m.setTextScale(cfg.monitorScale)
        targets[#targets + 1] = { dev = m, name = name }
      end
    end
  end
  for _, t in ipairs(targets) do
    for c, rgb in pairs(THEME) do pcall(t.dev.setPaletteColour, c, rgb) end
    t.w, t.h = t.dev.getSize()
    t.win = window.create(t.dev, 1, 1, t.w, t.h, false)
  end
  -- Tom's Peripherals: GPU screens + keyboards
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.hasType(name, "tm_gpu") then
      local g = peripheral.wrap(name)
      local ok = pcall(function()
        g.refreshSize(); sleep(0.3); g.setSize(64)
        local gt = gpuTerm(g)
        local w, h = gt.getSize()
        if w >= 20 and h >= 8 then targets[#targets + 1] = { dev = gt, win = gt, w = w, h = h, name = name, gpu = gt, gpuDev = g } end
      end)
      if not ok then S.status = "GPU found but not ready (check the screen)" end
    elseif peripheral.hasType(name, "tm_keyboard") then
      pcall(peripheral.call, name, "setFireNativeEvents", true)
      S.hasKbd = true
    end
  end
end

local T, HITS, W, H, TN
local function at(x, y, txt, fg, bg)
  T.setCursorPos(x, y)
  if fg then T.setTextColor(fg) end
  if bg then T.setBackgroundColor(bg) end
  T.write(txt)
end
local function fill(x, y, w, bg)
  T.setBackgroundColor(bg); T.setCursorPos(x, y); T.write(string.rep(" ", w))
end
local function hit(x1, y1, x2, y2, fn) HITS[#HITS + 1] = { x1, y1, x2, y2, fn } end
local function button(x, y, label, fg, bg, fn)
  local txt = " " .. label .. " "
  at(x, y, txt, fg or colors.black, bg or colors.lightGray)
  hit(x, y, x + #txt - 1, y, fn)
  return x + #txt + 1
end

local listTop, listBottom = 3, 0
local function listRows() return listBottom - listTop + 1 end

local function switchTab(id)
  S.tab = id; S.scroll = 0; S.popup = nil
  if id == "me" then enqueue("~me", refreshMe) elseif id == "jobs" then enqueue("~tasks", refreshTasks) else enqueue("~items", refreshItems) end
  if id == "apoth" and HX.AP then enqueue("~apoth", HX.AP.refresh) end
end
local function switchPlayer()
  S.popup = nil
  local nxt = CUR % #MGRS + 1
  cfg.lastPlayer = MGRS[nxt].owner; saveCfg()
  enqueue("switch", function() useManager(nxt); S.online = true; refreshMe(); setStatus("Now managing " .. MGRS[CUR].owner, colors.yellow) end)
  useManager(nxt)
end

local function drawTabs()
  fill(1, 1, W, colors.gray)
  local x = 1
  local tabs = { { "storage", "Storage" }, { "me", "Me" }, { "craft", "Craft" }, { "jobs", "Jobs" } }
  for _, t in ipairs(tabs) do
    local active = S.tab == t[1]
    local label = (W < 40 and t[1] == "storage") and "Store" or t[2]
    local txt = " " .. label .. " "
    at(x, 1, txt, active and colors.black or colors.white, active and colors.cyan or colors.gray)
    local id = t[1]
    hit(x, 1, x + #txt - 1, 1, function() switchTab(id) end)
    x = x + #txt
  end
  at(W - 2, 1, " = ", colors.white, colors.blue)
  hit(W - 2, 1, W, 1, function() S.popup = { kind = "settings" } end)
  local right = S.busy and "*" or ""
  if S.max and S.max > 0 and W >= 45 then right = right .. math.floor((S.used or 0) / S.max * 100) .. "% " end
  right = right .. " "
  at(W - 2 - #right, 1, right, colors.yellow, colors.gray)
  right = right .. "   "
  -- player switcher (only when there is more than one manager)
  if #MGRS > 1 then
    local room = W - x - #right - 1
    local who = " " .. clip(MGRS[CUR].owner, math.max(3, room - 2)) .. " "
    local px = x + 1
    at(px, 1, who, colors.black, colors.yellow)
    hit(px, 1, px + #who - 1, 1, switchPlayer)
  end
end

local function drawSearch()
  fill(1, 2, W, colors.black)
  if S.tab == "jobs" then at(2, 2, "Crafting jobs", colors.lightGray, colors.black) return end
  local nf = activeFilters()
  local fl = nf > 0 and ("Filter " .. nf) or "Filter"
  local bxw = W - #fl - 2 - 3 - 1
  fill(1, 2, bxw, colors.gray)
  if S.search == "" then at(2, 2, clip("Search...", bxw - 1), colors.lightGray, colors.gray)
  else at(2, 2, clip(S.search, bxw - 1), colors.white, colors.gray) end
  hit(1, 2, bxw, 2, function() setStatus("Type on the keyboard to search", colors.lightGray) end)
  at(bxw + 1, 2, " x ", colors.white, colors.red)
  hit(bxw + 1, 2, bxw + 3, 2, function() S.search = ""; S.scroll = 0 end)
  local fx = bxw + 4
  at(fx, 2, " " .. fl .. " ", colors.black, nf > 0 and colors.yellow or colors.lightGray)
  hit(fx, 2, W, 2, function() S.popup = { kind = "filter" } end)
end

local function drawChips()
  local y = 3
  fill(1, y, W, colors.black)
  local x = 1
  if S.chipOff > 0 then
    at(1, y, "\17", colors.white, colors.black)
    hit(1, y, 1, y, function() S.chipOff = math.max(0, S.chipOff - 1) end)
    x = 2
  end
  for i = S.chipOff + 1, #CATS do
    local c = CATS[i]
    local txt = " " .. c.label .. " "
    if x + #txt - 1 > W - 1 then
      at(W, y, "\16", colors.white, colors.black)
      hit(W, y, W, y, function() S.chipOff = math.min(#CATS - 1, S.chipOff + 1) end)
      break
    end
    local on = S.cat == c.id
    at(x, y, txt, on and colors.black or colors.lightGray, on and colors.cyan or colors.gray)
    hit(x, y, x + #txt - 1, y, function() S.cat = c.id; S.scroll = 0 end)
    x = x + #txt + 1
  end
end

local function drawItemLine(y, it, rightTxt, tag, idx, rightCol)
  local bg = (cfg.zebra and idx % 2 == 0) and colors.brown or colors.black
  fill(1, y, W, bg)
  local x = 1
  if tag then at(1, y, string.format("%-3s", tag), colors.lightGray, bg); x = 5 end
  -- marker: affixed (rarity coloured) / enchanted
  local r = rarityOf(it)
  if r then at(x, y, "\4", RARITY_COL[r] or colors.white, bg)
  elseif enchantsOf(it) then at(x, y, "+", colors.magenta, bg) end
  x = x + 2
  local modTxt = ""
  if W >= 45 then modTxt = clip(modOf(it), 12) end
  local nameW = W - x - #rightTxt - (#modTxt > 0 and #modTxt + 2 or 1)
  at(x, y, clip(it.displayName or it.name, nameW), itemColor(it), bg)
  if #modTxt > 0 then at(W - #rightTxt - #modTxt - 1, y, modTxt, colors.lightGray, bg) end
  at(W - #rightTxt + 1, y, rightTxt, rightCol or colors.yellow, bg)
end

local function openItemPopup(row) S.popup = { kind = S.tab, row = row, amount = 1, dest = "me" } end

local function drawList()
  local rows = listRows()
  local maxScroll = math.max(0, #S.view - rows)
  if S.scroll > maxScroll then S.scroll = maxScroll end
  for i = 1, rows do
    local y = listTop + i - 1
    local r = S.view[S.scroll + i]
    fill(1, y, W, colors.black)
    if r then
      if r.header then
        fill(1, y, W, colors.blue)
        at(2, y, clip(r.header, W - 2), colors.white, colors.blue)
      elseif r.job then
        local j = r.job
        local col = j.state == "done" and colors.lime or (j.state == "error" and colors.red or colors.yellow)
        local right = clip(j.msg, math.floor(W / 2))
        at(1, y, clip(j.count .. "x " .. (j.item.displayName or j.item.name), W - #right - 1), colors.white, colors.black)
        at(W - #right + 1, y, right, col, colors.black)
        hit(1, y, W, y, function() S.popup = { kind = "job", job = j } end)
      elseif r.task then
        local t = r.task
        local res = t.resource or {}
        local right = math.floor(t.completion or 0) .. "%"
        at(1, y, clip((t.quantity or "?") .. "x " .. (res.displayName or res.name or "?"), W - #right - 1), colors.lightGray, colors.black)
        at(W - #right + 1, y, right, colors.yellow, colors.black)
        hit(1, y, W, y, function() S.popup = { kind = "task", task = t } end)
      elseif r.item then
        local right
        local rc
        if S.tab == "craft" then right = short(r.stock); rc = r.stock > 0 and colors.yellow or colors.lightGray
        else right = short(r.item.count) end
        drawItemLine(y, r.item, right, r.tag, S.scroll + i, rc)
        hit(1, y, W, y, function() openItemPopup(r) end)
      end
    end
  end
  if #S.view == 0 then
    local msg = ({ storage = "No items", craft = "No patterns yet (see notes)", me = S.online and "Empty" or "Player offline", jobs = "No jobs" })[S.tab]
    at(2, listTop, msg, colors.gray, colors.black)
  end
end

local function drawBottom()
  local y = H - 1
  fill(1, y, W, colors.gray)
  local x = 1
  x = button(x, y, "\30", colors.white, colors.gray, function() S.scroll = math.max(0, S.scroll - listRows() + 1) end) - 1
  x = button(x, y, "\31", colors.white, colors.gray, function() S.scroll = S.scroll + listRows() - 1 end) - 1
  if S.tab == "storage" or S.tab == "craft" then
    local order = { count = "name", name = "mod", mod = "rarity", rarity = "new", new = "count" }
    x = button(x, y, "Sort: " .. cfg.sortBy, colors.black, colors.lightGray, function()
      cfg.sortBy = order[cfg.sortBy] or "count"; saveCfg()
    end)
    x = button(x, y, "Refresh", colors.black, colors.lightGray, function() enqueue("~items", refreshItems) end)
  elseif S.tab == "me" then
    x = button(x, y, "Dump inv", colors.black, colors.orange, function() enqueue("dump", function() dumpPlayer(); refreshMe(); refreshItems() end) end)
    if #S.backpacks > 0 then
      x = button(x, y, "Empty bag", colors.black, colors.orange, function() S.popup = { kind = "emptybp" } end)
    end
    if x + 4 <= W then x = button(x, y, "R", colors.black, colors.lightGray, function() enqueue("~me", refreshMe) end) end
  elseif S.tab == "jobs" then
    x = button(x, y, "Clear done", colors.black, colors.lightGray, function()
      local keep = {}
      for _, j in ipairs(S.jobs) do if j.state == "calc" or j.state == "crafting" then keep[#keep + 1] = j end end
      S.jobs = keep
    end)
  end
  -- status line
  fill(1, H, W, colors.black)
  at(1, H, clip(S.status, W), S.statusCol, colors.black)
end

-- popup box helpers
local function box(title, h)
  local bw = math.min(W - 2, 48)
  local bx = math.floor((W - bw) / 2) + 1
  local by = math.max(2, math.floor((H - h) / 2) + 1)
  for yy = by, by + h - 1 do fill(bx, yy, bw, colors.lightGray) end
  fill(bx, by, bw, colors.blue)
  at(bx + 1, by, clip(title, bw - 5), colors.white, colors.blue)
  at(bx + bw - 3, by, " x ", colors.white, colors.red)
  hit(bx + bw - 3, by, bx + bw - 1, by, function() S.popup = nil end)
  -- swallow clicks inside the box
  HITS[#HITS + 1] = { bx, by, bx + bw - 1, by + h - 1, function() end, low = true }
  return bx, by, bw
end
local function lineText(x, y, w, txt, fg) at(x, y, clip(txt, w), fg or colors.black, colors.lightGray) end

-- a row of buttons that wraps inside the box
local function buttonRow(bx, y, bw, list)
  local x = bx + 1
  for _, b in ipairs(list) do
    local len = #b[1] + 2
    if x + len - 1 > bx + bw - 1 then y = y + 1; x = bx + 1 end
    x = button(x, y, b[1], b[3] or colors.white, b[2] or colors.gray, b[4])
  end
  return y
end

local function destButtons(p)
  local list = { { "You", p.dest == "me" and colors.cyan or colors.gray, nil, function() p.dest = "me" end } }
  for i, bp in ipairs(S.backpacks) do
    list[#list + 1] = { bp.label, p.dest == i and colors.cyan or colors.gray, nil, function() p.dest = i end }
  end
  return list
end

-- word-wrap info lines to width w
local function wrapLines(L, w)
  local out = {}
  for _, l in ipairs(L) do
    local t = l[1]
    while #t > w do
      local cut = t:sub(1, w):match("^.*()[ ,]") or w
      if cut < w / 2 then cut = w end
      out[#out + 1] = { t:sub(1, cut), l[2], l[3] }
      t = "  " .. t:sub(cut + 1):gsub("^%s+", "")
    end
    out[#out + 1] = { t, l[2], l[3] }
  end
  return out
end

-- full-height item detail with scrollable info and an action area of `actRows` rows
local function drawDetail(p, it, actRows, drawActions)
  local h = H - 2
  local bx, by, bw = box(it.displayName or it.name, h)
  local lines = wrapLines(itemInfo(it), bw - 4)
  local area = h - actRows - 2
  p.info = p.info or {}; p.infoMax = p.infoMax or {}
  local tn = TN
  local maxS = math.max(0, #lines - area)
  local off = math.min(p.info[tn] or 0, maxS)
  p.info[tn] = off; p.infoMax[tn] = maxS
  for i = 1, area do
    local l = lines[off + i]
    if l then
      if l[3] then fill(bx + 1, by + i, bw - 3, colors.white) at(bx + 2, by + i, clip(l[1], bw - 5), l[2], colors.white)
      else lineText(bx + 2, by + i, bw - 4, l[1], l[2]) end
    end
  end
  if maxS > 0 then
    at(bx + bw - 1, by + 1, "\30", colors.white, colors.gray)
    hit(bx + bw - 1, by + 1, bx + bw - 1, by + 1, function() p.info[tn] = math.max(0, off - (area - 1)) end)
    at(bx + bw - 1, by + area, "\31", colors.white, colors.gray)
    hit(bx + bw - 1, by + area, bx + bw - 1, by + area, function() p.info[tn] = math.min(maxS, off + (area - 1)) end)
    local pos = math.floor(off / maxS * (area - 3)) + 2
    at(bx + bw - 1, by + pos, "\127", colors.gray, colors.lightGray)
  end
  fill(bx, by + area + 1, bw, colors.gray)
  drawActions(bx, by + area + 2, bw)
end

local function drawPopup()
  local p = S.popup
  if not p then return end
  if p.kind == "storage" then
    local it = p.row.item
    local acts = 3 + (it.isCraftable and 1 or 0)
    drawDetail(p, it, acts, function(bx, y0, bw)
      lineText(bx + 1, y0, bw - 2, "Send to:")
      local y = buttonRow(bx + 9, y0, bw - 9, destButtons(p))
      local stack = it.maxStackSize or 64
      local function go(n) return function()
        local dest = p.dest; S.popup = nil
        enqueue("pull", function() pullItem(it, n, dest); refreshItems(); if S.tab == "me" then refreshMe() end end)
      end end
      local list = {
        { "1", colors.green, nil, go(1) },
        { "8", colors.green, nil, go(math.min(8, stack)) },
        { "Stack", colors.green, nil, go(stack) },
        { "All", colors.green, nil, go(math.min(it.count, 2147483647)) },
      }
      if it.isCraftable or (HX.CR and HX.CR.can(it.name)) then list[#list + 1] = { "Craft", colors.purple, nil, function() S.tab = "craft"; S.popup = { kind = "craft", row = { item = it }, amount = 1, dest = "me" } end } end
      buttonRow(bx, y + 1, bw, list)
    end)
  elseif p.kind == "me" then
    local row = p.row
    local it = row.item
    drawDetail(p, it, 3, function(bx, y0, bw)
      local where = row.src == "me" and ("your slot " .. row.tag) or row.src == "curio" and ("curios " .. row.curio) or ((S.backpacks[row.bp] and S.backpacks[row.bp].label or "?") .. " slot " .. row.slot)
      lineText(bx + 1, y0, bw - 2, "In " .. where .. ". Move stack to:")
      local function mv(to) return function() S.popup = nil
        enqueue("move", function() moveFromRow(row, to); refreshMe(); refreshItems() end) end end
      local list = { { "Storage", colors.green, nil, mv("rs") } }
      if row.src == "bp" then list[#list + 1] = { "You", colors.green, nil, mv("me") } end
      for i, bp in ipairs(S.backpacks) do
        if not (row.src == "bp" and row.bp == i) and not isBackpack(it.name) then
          list[#list + 1] = { bp.label, colors.green, nil, mv(i) }
        end
      end
      buttonRow(bx, y0 + 1, bw, list)
    end)
  elseif p.kind == "craft" then
    local it = p.row.item
    local bx, by, bw = box("Craft " .. (it.displayName or it.name), 11)
    lineText(bx + 1, by + 1, bw - 2, "Amount: " .. p.amount, colors.black)
    local function add(n) return function() p.amount = math.max(1, p.amount + n) end end
    local y = buttonRow(bx, by + 2, bw, {
      { "-64", colors.gray, nil, add(-64) }, { "-8", colors.gray, nil, add(-8) }, { "-1", colors.gray, nil, add(-1) },
      { "+1", colors.gray, nil, add(1) }, { "+8", colors.gray, nil, add(8) }, { "+64", colors.gray, nil, add(64) },
    })
    lineText(bx + 1, y + 1, bw - 2, "Then send to:")
    local dl = destButtons(p)
    table.insert(dl, 1, { "Keep", p.dest == "keep" and colors.cyan or colors.gray, nil, function() p.dest = "keep" end })
    y = buttonRow(bx + 13, y + 1, bw - 13, dl)
    y = buttonRow(bx, y + 1, bw, { { "Use my inv: " .. (cfg.feedFromMe and "ON" or "OFF"), cfg.feedFromMe and colors.green or colors.red, nil,
      function() cfg.feedFromMe = not cfg.feedFromMe; saveCfg() end } })
    buttonRow(bx, y + 2, bw, { { "Craft", colors.purple, nil, function()
      local n, dest = p.amount, p.dest ~= "keep" and p.dest or nil
      S.popup = nil
      if it.rsPattern or it.isCraftable or not HX.CR then S.tab = "jobs" end
      enqueue("craft", function() HX.craftAny(it, n, dest) end)
    end } })
  elseif p.kind == "job" then
    local j = p.job
    local bx, by, bw = box(j.count .. "x " .. (j.item.displayName or j.item.name), 10)
    lineText(bx + 1, by + 1, bw - 2, "Status: " .. j.msg)
    local y = by + 2
    for i, m in ipairs(j.missing or {}) do
      if y > by + 7 then break end
      lineText(bx + 1, y, bw - 2, "need " .. short(m.count) .. "x " .. (m.displayName or m.name), colors.red); y = y + 1
    end
    local list = {}
    if j.state == "calc" or j.state == "crafting" then
      list[#list + 1] = { "Cancel", colors.red, nil, function() S.popup = nil; enqueue("cancel", function() try(j.job.cancel); j.state = "error"; j.msg = "Canceled" end) end }
    else
      list[#list + 1] = { j.state == "done" and "Craft again" or "Retry", colors.purple, nil, function() S.popup = nil
        enqueue("craft", function() j.retried = false; j.missing = nil; if cfg.feedFromMe then refreshMe() end; startCraft(j.item, j.count, j.deliver, j) end) end }
    end
    buttonRow(bx, by + 8, bw, list)
  elseif p.kind == "task" then
    local t = p.task
    local res = t.resource or {}
    local bx, by, bw = box((res.displayName or res.name or "?"), 6)
    lineText(bx + 1, by + 1, bw - 2, (t.crafted or 0) .. " / " .. (t.quantity or "?") .. "  (" .. math.floor(t.completion or 0) .. "%)")
    buttonRow(bx, by + 3, bw, { { "Cancel", colors.red, nil, function() S.popup = nil
      enqueue("cancel", function() try(rs.cancelCraftingTasks, { name = res.name }); refreshTasks() end) end } })
  elseif p.kind == "filter" then
    local bx, by, bw = box("Filters", 15)
    local y = by + 1
    lineText(bx + 1, y, bw - 2, "Rarity (tap to toggle):", colors.gray)
    local rl = {}
    for _, rn in ipairs(RARITIES) do
      local on = S.rar[rn]
      rl[#rl + 1] = { rn:sub(1, 1):upper() .. rn:sub(2), on and colors.black or colors.gray, on and RARITY_COL[rn] or (RARITY_COL[rn] == colors.white and colors.white or RARITY_COL[rn]),
        function() S.rar[rn] = (not on) or nil; S.scroll = 0 end }
      if on then rl[#rl][2] = RARITY_COL[rn]; rl[#rl][3] = colors.black end
    end
    y = buttonRow(bx, y + 1, bw, rl) + 2
    -- mods present
    local mods, seen = {}, {}
    for _, it in ipairs(S.items) do local m = modOf(it); if not seen[m] then seen[m] = true; mods[#mods + 1] = m end end
    table.sort(mods)
    local idx = 0
    for i, m in ipairs(mods) do if m == S.mod then idx = i end end
    lineText(bx + 1, y, bw - 2, "Mod:", colors.gray)
    local mx = bx + 6
    mx = button(mx, y, "\17", colors.white, colors.gray, function() idx = idx - 1; if idx < 1 then idx = #mods end; S.mod = mods[idx]; S.scroll = 0 end)
    local ml = clip(S.mod or "any", bw - 20)
    at(mx, y, ml, colors.black, colors.lightGray); mx = mx + #ml + 1
    mx = button(mx, y, "\16", colors.white, colors.gray, function() idx = idx + 1; if idx > #mods then idx = 1 end; S.mod = mods[idx]; S.scroll = 0 end)
    button(mx, y, "Any", colors.white, colors.gray, function() S.mod = nil end)
    y = y + 2
    lineText(bx + 1, y, bw - 2, "At least:", colors.gray)
    local cl = {}
    for _, n in ipairs(MINCOUNTS) do
      cl[#cl + 1] = { n == 0 and "any" or short(n), S.minCount == n and colors.cyan or colors.gray, S.minCount == n and colors.black or colors.white, function() S.minCount = n end }
    end
    y = buttonRow(bx + 10, y, bw - 10, cl) + 2
    lineText(bx + 1, y, bw - 2, "Sort:", colors.gray)
    local sl = {}
    for _, k in ipairs({ "count", "name", "mod", "rarity", "new" }) do
      sl[#sl + 1] = { k:sub(1, 1):upper() .. k:sub(2), cfg.sortBy == k and colors.cyan or colors.gray, cfg.sortBy == k and colors.black or colors.white, function() cfg.sortBy = k; saveCfg() end }
    end
    y = buttonRow(bx + 6, y, bw - 6, sl) + 2
    buttonRow(bx, math.min(y, by + 13), bw, {
      { "Clear all", colors.red, nil, function() S.cat = "all"; S.rar = {}; S.mod = nil; S.minCount = 0; S.search = "" end },
      { "Done", colors.green, nil, function() S.popup = nil end },
    })
    lineText(bx + 1, by + 14, bw - 2, "Search: @mod #tag $rarity words", colors.gray)
  elseif p.kind == "settings" then
    local bx, by, bw = box("Settings", 13)
    lineText(bx + 1, by + 1, bw - 2, "Monitor text size:", colors.gray)
    local sl = {}
    for _, sc in ipairs({ 0.5, 1, 1.5, 2 }) do
      sl[#sl + 1] = { tostring(sc), cfg.monitorScale == sc and colors.cyan or colors.gray, cfg.monitorScale == sc and colors.black or colors.white,
        function() cfg.monitorScale = sc; saveCfg(); setupTargets() end }
    end
    buttonRow(bx, by + 2, bw, sl)
    local function tog(label, key, y) buttonRow(bx, y, bw, { { label .. ": " .. (cfg[key] and "ON" or "OFF"), cfg[key] and colors.green or colors.red, nil, function() cfg[key] = not cfg[key]; saveCfg() end } }) end
    tog("Keep hotbar out of dumps", "protectHotbar", by + 4)
    tog("Crafting uses my inventory", "feedFromMe", by + 6)
    tog("Striped rows", "zebra", by + 8)
    local hasGpu = false
    for _, t in ipairs(targets) do if t.gpu then hasGpu = true end end
    if hasGpu then
      buttonRow(bx + 22, by + 12, bw - 22, { { "GPU text: " .. (cfg.gpuText == 2 and "big" or "small"), colors.gray, colors.white,
        function() cfg.gpuText = cfg.gpuText == 2 and 1 or 2; saveCfg(); setupTargets() end } })
    end
    lineText(bx + 1, by + 10, 9, "Wall UI:", colors.gray)
    local us = {}
    for _, v in ipairs({ "auto", 1, 2, 3 }) do
      local on = (cfg.uiScale or "auto") == v
      us[#us + 1] = { tostring(v), on and colors.cyan or colors.gray, on and colors.black or colors.white, function() cfg.uiScale = (v ~= "auto") and v or nil; saveCfg() end }
    end
    buttonRow(bx + 10, by + 10, bw - 10, us)
    lineText(bx + 1, by + 12, bw - 2, "inv " .. VERSION, colors.gray)
  elseif p.kind == "emptybp" then
    local bx, by, bw = box("Empty which backpack into storage?", 5)
    local list = {}
    for i, bp in ipairs(S.backpacks) do
      list[#list + 1] = { bp.label, colors.orange, colors.black, function() S.popup = nil
        enqueue("empty", function() emptyBackpack(i); refreshMe(); refreshItems() end) end }
    end
    buttonRow(bx, by + 2, bw, list)
  end
end

local KEYS = { "1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm" }
local function drawKeyboard()
  if not S.keyboard then return end
  local kw = 3 * 10 + 2
  local kx = math.max(1, math.floor((W - kw) / 2) + 1)
  local ky = math.max(3, H - 7)
  for yy = ky, ky + 5 do fill(kx, yy, math.min(kw, W), colors.gray) end
  HITS[#HITS + 1] = { kx, ky, kx + kw - 1, ky + 5, function() end, low = true }
  for r, row in ipairs(KEYS) do
    for i = 1, #row do
      local ch = row:sub(i, i)
      local x = kx + 1 + (i - 1) * 3 + (r - 1)
      at(x, ky + r - 1, " " .. ch .. " ", colors.white, colors.black)
      hit(x, ky + r - 1, x + 2, ky + r - 1, function() S.search = S.search .. ch; S.scroll = 0 end)
    end
  end
  local x = kx + 1
  x = button(x, ky + 4, "space", colors.white, colors.black, function() S.search = S.search .. " " end)
  x = button(x, ky + 4, "@", colors.white, colors.black, function() S.search = S.search .. "@" end)
  x = button(x, ky + 4, "del", colors.white, colors.black, function() S.search = S.search:sub(1, -2) end)
  x = button(x, ky + 4, "OK", colors.black, colors.lime, function() S.keyboard = false end)
end

---------------------------------------------------------------- v4: pixel UI on the GPU screen (Storage tab)
-- Dark Minecraft-menu look: beveled panels, inset slots, JEI-like grid, detail panel on the right.
local function px(hex) return hex + 0xFF000000 - 0x100000000 end
local PX = {
  bg = px(0x0E0F12), panel = px(0x2B2C32), hi = px(0x55575F), lo = px(0x0B0B0E),
  slot = px(0x17181C), slotTL = px(0x07080A), slotBR = px(0x44464F),
  btn = px(0x3B3D45), btnOn = px(0x6A6E7B), text = px(0xE8E8E8), dim = px(0x9B9DA7),
  gold = px(0xFFD75A), shadow = px(0x000000), red = px(0xA8403B), green = px(0x3C7F4A),
  sel = px(0xFFFFFF), glint = px(0xC77DFF), barBg = px(0x1E1F24), barFg = px(0x4FA3D9),
}
local RAR_PX = {
  common = px(0xC8C8C8), uncommon = px(0x3EE85B), rare = px(0x4F7BFF),
  epic = px(0xB54FE0), mythic = px(0xF08A1E), ancient = px(0xFF4F4F),
}
local ICON_PX = { 0x7A4E2D, 0x5B7F3A, 0x3A6E8F, 0x8F3A5E, 0x6F5A9E, 0x9E7A2F, 0x2F8F7A, 0x8F4A3A, 0x4A5A8F, 0x7F7F3A, 0x3A8F4A, 0x8F6A5A }
local function iconCol(it)
  local m, h = modOf(it), 0
  for i = 1, #m do h = (h * 31 + m:byte(i)) % 9973 end
  return px(ICON_PX[h % #ICON_PX + 1])
end
local function initials(it)
  local words = {}
  for w in (it.displayName or pretty(it.name)):gmatch("%a+") do words[#words + 1] = w end
  if #words == 0 then return "?" end
  if #words == 1 then return words[1]:sub(1, 1):upper() .. words[1]:sub(2, 2):lower() end
  return words[1]:sub(1, 1):upper() .. words[#words]:sub(1, 1):upper()
end
local function slotCount(n)
  n = math.floor(tonumber(n) or 0)
  if n < 1000 then return tostring(n) end
  if n < 1e6 then return math.floor(n / 1e3) .. "k" end
  if n < 1e9 then return math.floor(n / 1e6) .. "M" end
  return math.floor(n / 1e9) .. "G"
end
local function commas(n)
  local s = tostring(math.floor(tonumber(n) or 0))
  local c
  repeat s, c = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until c == 0
  return s
end

-- merged stacks: identical plain items with different data become one slot; affixed/enchanted stay separate
local function groupKey(it) return (rarityOf(it) or enchantsOf(it)) and keyOf(it) or it.name end
local function gridView(src, useFilter, stockOf)
  local groups, order = {}, {}
  for _, it in ipairs(src) do
    if not useFilter or passFilters(it, stockOf and stockOf(it) or nil) then
      local key = groupKey(it)
      local g = groups[key]
      if not g then g = { item = it, stock = 0, members = {}, key = key }; groups[key] = g; order[#order + 1] = g end
      g.stock = g.stock + (stockOf and stockOf(it) or it.count or 0)
      g.members[#g.members + 1] = it
      if (it.count or 0) > (g.item.count or 0) then g.item = it end
    end
  end
  for _, g in ipairs(order) do table.sort(g.members, function(a, b) return (a.count or 0) > (b.count or 0) end) end
  table.sort(order, SORTS[cfg.sortBy] or SORTS.count)
  return order, groups
end

-- pinned (saved) and recently taken (saved, newest first, max 12)
cfg.pins = type(cfg.pins) == "table" and cfg.pins or {}
cfg.recent = type(cfg.recent) == "table" and cfg.recent or {}
local function pinIndex(key) for i, p in ipairs(cfg.pins) do if p.key == key then return i end end end
local function togglePin(gp)
  local i = pinIndex(gp.key)
  if i then table.remove(cfg.pins, i)
  else cfg.pins[#cfg.pins + 1] = { key = gp.key, name = gp.item.name, displayName = gp.item.displayName } end
  saveCfg()
end
local function pushRecent(gp)
  for i = #cfg.recent, 1, -1 do if cfg.recent[i].key == gp.key then table.remove(cfg.recent, i) end end
  table.insert(cfg.recent, 1, { key = gp.key, name = gp.item.name, displayName = gp.item.displayName })
  while #cfg.recent > 12 do table.remove(cfg.recent) end
  saveCfg()
end

local function takeGroup(gp, n, dest)
  pushRecent(gp)
  enqueue("pull", function()
    local left = n
    for _, it in ipairs(gp.members) do
      if left <= 0 then break end
      local want = math.min(left, it.count or 0)
      if want > 0 then
        local moved = pullItem(it, want, dest)
        if not moved or moved == 0 then break end
        left = left - moved
      end
    end
    refreshItems()
  end)
end

local G
local function R(x, y, w, h, c) if w > 0 and h > 0 then G.gpu.filledRectangle(x, y, w, h, c) end end
local function bevel(x, y, w, h, fc, tl, br)
  R(x, y, w, h, fc); R(x, y, w, G.k, tl); R(x, y, G.k, h, tl)
  R(x, y + h - G.k, w, G.k, br); R(x + w - G.k, y, G.k, h, br)
end
local function outline(x, y, w, h, c, t)
  t = t or G.k
  R(x, y, w, t, c); R(x, y + h - t, w, t, c); R(x, y, t, h, c); R(x + w - t, y, t, h, c)
end
local function clean(s) return (tostring(s or ""):gsub("[\0-\31\127]", function(c) return GPU_CHARS[c] or " " end)) end
local function tw(s) return textW(clean(s), G.k) end
local function txt(x, y, s, c, shadow)
  s = clean(s)
  if s == "" then return end
  if shadow then pcall(G.gpu.drawText, x + G.k, y + G.k, s, PX.shadow, -1, G.k, 1) end
  pcall(G.gpu.drawText, x, y, s, c, -1, G.k, 1)
end
local function fit(s, w)
  s = clean(s)
  if tw(s) <= w then return s end
  while #s > 0 and tw(s .. "..") > w do s = s:sub(1, -2) end
  return s .. ".."
end
local function wrapText(s, w, maxLines)
  local out, line = {}, ""
  for word in clean(s):gmatch("%S+") do
    local try2 = line == "" and word or (line .. " " .. word)
    if tw(try2) <= w then line = try2
    else
      if line ~= "" then out[#out + 1] = line end
      line = fit(word, w)
    end
  end
  if line ~= "" then out[#out + 1] = line end
  if maxLines and #out > maxLines then
    local cut = {}
    for i = 1, maxLines do cut[i] = out[i] end
    cut[maxLines] = fit(cut[maxLines] .. " ...", w)
    out = cut
  end
  return out
end
local function phit(x, y, w, h, fn) G.hits[#G.hits + 1] = { x, y, x + w - 1, y + h - 1, fn } end
local function pbtn(x, y, label, on, fn, col, w)
  local k = G.k
  w = w or (tw(label) + 7 * k)
  bevel(x, y, w, 12 * k, col or (on and PX.btnOn or PX.btn), PX.hi, PX.lo)
  txt(x + math.floor((w - tw(label)) / 2), y + 2 * k, label, on and PX.gold or PX.text, true)
  if fn then phit(x, y, w, 12 * k, fn) end
  return x + w + k
end

-- real item icons: icons/<namespace>/<path>.bin, made by the tm_wallview mod's /tmicons command
local ICON_DIR = "icons"
local iconCache, iconCount = {}, 0
local function loadIcon(name)
  local c = iconCache[name]
  if c ~= nil then return c or nil end
  if iconCount > 800 then iconCache, iconCount = {}, 0 end
  iconCount = iconCount + 1
  local ns, path = tostring(name):match("^([^:]+):(.+)$")
  local f = ns and fs.exists(ICON_DIR .. "/" .. ns .. "/" .. path .. ".bin") and fs.open(ICON_DIR .. "/" .. ns .. "/" .. path .. ".bin", "rb")
  if not f then iconCache[name] = false; return nil end
  local s = f.readAll(); f.close()
  if type(s) ~= "string" or s:byte(1) ~= 84 then iconCache[name] = false; return nil end
  local n = s:byte(2)
  local pal = {}
  for i = 0, n - 1 do
    local p = 3 + i * 3
    pal[i] = 0xFF000000 + s:byte(p) * 65536 + s:byte(p + 1) * 256 + s:byte(p + 2)
  end
  local out, o, p = {}, 1, 3 + n * 3
  while o <= 256 and p < #s do
    local run, idx = s:byte(p), s:byte(p + 1)
    local col = pal[idx] or pal[0]
    for _ = 1, run do if o <= 256 then out[o] = col; o = o + 1 end end
    p = p + 2
  end
  if o <= 256 then iconCache[name] = false; return nil end
  iconCache[name] = out
  return out
end
local function drawIcon(x, y, name, scale)
  local ic = loadIcon(name)
  if not ic then return false end
  return pcall(G.gpu.drawBuffer, x, y, 16, scale, table.unpack(ic))
end

local function drawSlot(x, y, s, gp, selected)
  local k = G.k
  bevel(x, y, s, s, PX.slot, PX.slotTL, PX.slotBR)
  if not gp then return end
  local it = gp.item
  if G.hov then G.hov[#G.hov + 1] = { x, y, s, gp } end
  if not drawIcon(x + k, y + k, it.name, k) then
    R(x + 2 * k, y + 2 * k, s - 4 * k, s - 4 * k, gp.ghost and px(0x2A2A2E) or iconCol(it))
    txt(x + 3 * k, y + 3 * k, initials(it), gp.ghost and PX.dim or PX.text)
  end
  local r = rarityOf(it)
  if r then outline(x + k, y + k, s - 2 * k, s - 2 * k, RAR_PX[r] or PX.text)
  elseif enchantsOf(it) then R(x + s - 5 * k, y + 2 * k, 3 * k, 3 * k, PX.glint) end
  if gp.stock > 1 or gp.showZero then
    local c = slotCount(gp.stock)
    txt(x + s - tw(c), y + s - 8 * k, c, gp.stock > 0 and PX.text or PX.dim, true)
  end
  if gp.pinned then R(x + 2 * k, y + 2 * k, 3 * k, 3 * k, PX.gold) end
  if gp.members and HX.gNew(gp) > HX.now() - HX.HOUR then R(x + s - 5 * k, y + 2 * k, 3 * k, 3 * k, PX.green) end
  if selected then outline(x, y, s, s, PX.sel) end
end

-- cursor (Minecraft-style pick up / drop). S.held = { loc, item, n, gp }
-- Clicks run strictly in order: while a move is running, later clicks wait their turn
-- and then act on the fresh inventory (never on what the screen showed before the move).
function HX.sameLoc(a, b) return a and b and a.kind == b.kind and a.slot == b.slot and a.bp == b.bp and a.curio == b.curio end
function HX.itemAt(loc)
  if loc.kind == "curio" then
    for _, ct in ipairs(S.curioTypes or {}) do
      if ct.id == loc.curio then for _, sl in ipairs(ct.slots) do if sl.slot == loc.slot then return sl.item end end end
    end
    return nil
  end
  if not loc.slot or loc.kind == "rs" then return nil end
  for _, r in ipairs(S.meRows or {}) do
    if r.item and r.src == loc.kind and r.slot == loc.slot and (loc.kind ~= "bp" or r.bp == loc.bp) then return r.item end
  end
end
function HX.job(fn)
  S.moving = (S.moving or 0) + 1
  enqueue("move", function()
    local ok, err = pcall(fn)
    S.moving = math.max(0, (S.moving or 1) - 1)
    if S.itemsStale then
      local more = false
      for _, q in ipairs(queue) do if q.label == "move" then more = true end end
      if not more then S.itemsStale = false; pcall(refreshItems) end
    end
    if not ok then error(err, 0) end
  end)
end
function HX.runDrop(h, loc)
  setStatus("Moving " .. (h.item.displayName or h.item.name) .. "...", colors.lightGray); dirty()
  local occ = loc.kind ~= "rs" and HX.itemAt(loc) or nil
  S.held = HX.moveHeld(h, loc, occ)
  refreshMe(); S.itemsStale = true
end
function HX.click(kind, loc, gp, key, inWorker)
  if not inWorker and (S.moving or 0) > 0 then
    return HX.job(function() HX.click(kind, loc, gp, key, true) end)
  end
  local h = S.held
  if kind == "store" then
    if h and h.loc.kind ~= "rs" then kind, loc = "slot", { kind = "rs" }
    else
      -- a tap only selects; holding something from storage is just cancelled (nothing had moved)
      if h then S.held = nil; setStatus("Cancelled", colors.lightGray) end
      S.selKey = gp.key; S.selLoc = nil
      return
    end
  end
  if h then
    S.held = nil
    if HX.sameLoc(h.loc, loc) or (h.loc.kind == "rs" and loc.kind == "rs") then setStatus("Put back", colors.lightGray); return end
    if inWorker then HX.runDrop(h, loc) else HX.job(function() HX.runDrop(h, loc) end) end
    return
  end
  -- nothing held: a tap only selects (details show on the right). Use "Pick up" to move it.
  S.mkey = key
  if S.tab == "storage" then S.selKey = nil; S.selLoc = loc end
end
-- explicit pick up (detail panel button). Nothing moves until you tap where it goes.
function HX.pickStore(gp)
  local best = gp.members[1] or gp.item
  for _, m in ipairs(gp.members) do if (m.count or 0) > (best.count or 0) then best = m end end
  if (gp.stock or 0) <= 0 then return end
  S.held = { loc = { kind = "rs" }, item = best, gp = gp, n = math.min(best.count or 1, best.maxStackSize or 64) }
  setStatus("Holding " .. (best.displayName or best.name) .. ": tap a slot to place it", colors.yellow)
end
function HX.pickSlot(loc)
  local it = HX.itemAt(loc)
  if not it then return end
  S.held = { loc = loc, item = it, n = it.count or 1 }
  setStatus("Holding " .. (it.displayName or it.name) .. ": tap a slot to place it", colors.yellow)
end
-- held slot: thick gold frame so it reads differently from a plain selection
function HX.heldMark(x, y, s) outline(x, y, s, s, PX.gold, 2 * G.k) end
-- full screen: the held item follows the mouse (needs hover events from the wall viewer)
function HX.drawCursor(t)
  local h, c = S.held, HX.TT and HX.TT.cur
  if not h or not c or c.name ~= t.name or not c.x then return end
  local k = G.k
  local x, y = c.x + 3 * k, c.y + 3 * k
  local s = 16 * k
  if not drawIcon(x, y, h.item.name, k) then
    R(x, y, s, s, iconCol(h.item)); txt(x + k, y + k, initials(h.item), PX.text)
  end
  local n = commas(h.n)
  txt(x + s - tw(n), y + s - 7 * k, n, PX.text, true)
end
function HX.dropHeld(loc) HX.click("slot", loc) end
function HX.slotClick(loc, _, key) HX.click("slot", loc, nil, key) end
function HX.storageClick(gp) HX.click("store", nil, gp) end
-- "Holding" box at the top of a side panel; returns the y below it
function HX.heldBox(x, y, w)
  local h = S.held
  if not h then return y end
  local k, s = G.k, 18 * G.k
  local bh = 48 * k
  R(x, y, w, bh, px(0x5A4A10)); outline(x, y, w, bh, PX.gold, 2 * k)
  drawSlot(x + 3 * k, y + 3 * k, s, { item = h.item, stock = h.n })
  local tx = x + s + 6 * k
  txt(tx, y + 3 * k, "HOLDING - tap a slot", PX.gold, true)
  txt(tx, y + 12 * k, fit(commas(h.n) .. "x " .. (h.item.displayName or pretty(h.item.name)), x + w - tx - 3 * k), PX.text)
  local max = h.item.count or 1
  if h.loc.kind == "rs" then max = math.min(max, h.item.maxStackSize or 64) end
  local bw = math.floor((w - 6 * k - 3 * k) / 4)
  local by = y + 23 * k
  local bx = x + 3 * k
  bx = pbtn(bx, by, "1", h.n == 1, function() h.n = 1 end, nil, bw)
  bx = pbtn(bx, by, "Half", false, function() h.n = math.max(1, math.floor(max / 2)) end, nil, bw)
  bx = pbtn(bx, by, "All", h.n == max, function() h.n = max end, nil, bw)
  local cancel = function() S.held = nil; setStatus("Cancelled: nothing moved", colors.lightGray) end
  if h.loc.kind == "rs" then pbtn(bx, by, "Cancel", false, cancel, PX.red, bw)
  else
    pbtn(bx, by, "Store", false, function() HX.dropHeld({ kind = "rs" }) end, PX.green, bw)
    by = by + 11 * k; bx = x + 3 * k
  end
  if h.loc.kind ~= "rs" then pbtn(x + 3 * k, by, "Cancel (leave it)", false, cancel, PX.red, w - 6 * k)
  else txt(x + 3 * k, by + 13 * k, "Cancel = nothing moves", PX.dim) end
  return y + bh + 3 * k
end

local function cycleCat()
  local i = 1
  for n, c in ipairs(CATS) do if c.id == S.cat then i = n end end
  S.cat = CATS[i % #CATS + 1].id; S.gscroll = 0
end

-- active filters as removable chips
local function filterChips()
  local L = {}
  if S.search ~= "" then L[#L + 1] = { '"' .. S.search .. '"', function() S.search = "" end } end
  if S.cat ~= "all" then L[#L + 1] = { CAT_BY_ID[S.cat].label, function() S.cat = "all" end } end
  for _, r in ipairs(RARITIES) do
    if S.rar[r] then L[#L + 1] = { r:sub(1, 1):upper() .. r:sub(2), function() S.rar[r] = nil end, RAR_PX[r] } end
  end
  if S.mod then L[#L + 1] = { "@" .. S.mod, function() S.mod = nil end } end
  if S.minCount > 0 then L[#L + 1] = { ">=" .. short(S.minCount), function() S.minCount = 0 end } end
  return L
end

-- generic text panel with wrapped lines; returns next y
-- key: pass the selected item's key to make long text page (tap "more" / "back")
local function panelLines(ix, ly, iw, maxY, lines, key)
  local k = G.k
  local fitN = math.floor((maxY - ly + k) / (10 * k))
  local first = 1
  if key then
    S.ds = S.ds or {}
    if #lines > fitN then
      first = math.max(1, math.min((S.ds[key] or 0) + 1, #lines - fitN + 3))
      S.ds[key] = first - 1
      S.dsLast = key
    else first = 1 end
  end
  local function nav(label, fn)
    txt(ix, ly, label, PX.gold)
    phit(ix, ly - k, iw, 10 * k, fn)
    ly = ly + 10 * k
  end
  local room = fitN
  if key and first > 1 then
    local step = math.max(1, fitN - 2)
    nav("^ back", function() S.ds[key] = math.max(0, first - 1 - step) end); room = room - 1
  end
  local last = math.min(#lines, first + room - 1)
  if key and last < #lines then last = last - 1 end
  for i = first, last do
    local l = lines[i]
    local ind = l[4] and 4 * k or 0
    txt(ix + ind, ly, fit(l[1], iw - ind), l[2] or PX.text, l[3]); ly = ly + 10 * k
  end
  if key and last < #lines then
    local step = math.max(1, last - first + 1)
    nav("v more (" .. (#lines - last) .. ")", function() S.ds[key] = first - 1 + step end)
  end
  return ly
end

local function itemLines(it, iw)
  local L = {}
  local r = rarityOf(it)
  for _, l in ipairs(wrapText(it.displayName or pretty(it.name), iw, 3)) do L[#L + 1] = { l, r and RAR_PX[r] or PX.text, true } end
  L[#L + 1] = { modOf(it), PX.dim }
  if r then L[#L + 1] = { r:sub(1, 1):upper() .. r:sub(2) .. " gear", RAR_PX[r] } end
  local function wrapAdd(s, col, ind)
    for _, l in ipairs(wrapText(s, iw - (ind and 4 * G.k or 0))) do L[#L + 1] = { l, col, nil, ind } end
  end
  local afl = HX.affixList(it)
  if #afl > 0 then
    L[#L + 1] = { #afl .. " affixes", PX.gold }
    for _, a in ipairs(afl) do
      wrapAdd(a[3], r and RAR_PX[r] or PX.text)
      if a[4] then wrapAdd(a[4], PX.dim, true) end
    end
  end
  for _, e in ipairs(HX.enchList(it)) do
    wrapAdd(e[3] .. " " .. (ROMAN[e[2]] or tostring(e[2])), PX.glint)
    local d = HX.enchDesc(e[1])
    if d then wrapAdd(d, PX.dim, true) end
  end
  -- Apotheosis: loose gem, sockets with the gem bonus that applies, durability bonus
  local function cap1(x) return x:sub(1, 1):upper() .. x:sub(2) end
  local gem = comp(it, "apotheosis:gem")
  if gem then
    local pu = HX.stripNs(comp(it, "apotheosis:purity")) or "normal"
    local _, bl = HX.gemBonuses(type(gem) == "table" and (gem.id or gem[1]) or tostring(gem), pu, nil)
    L[#L + 1] = { cap1(pu) .. " gem", PX.gold }
    for _, b in ipairs(bl) do wrapAdd(b[1] .. ":", PX.text); wrapAdd(b[2], PX.dim, true) end
  end
  local sockets = tonumber(comp(it, "apotheosis:sockets"))
  local sg = HX.socketedGems(it)
  if (sockets and sockets > 0) or #sg > 0 then
    L[#L + 1] = { "Sockets " .. #sg .. "/" .. (sockets or #sg), PX.gold }
    local cats = HX.gearCats(it)
    for _, g in ipairs(sg) do
      local n, bl = HX.gemBonuses(g[1], g[2], cats)
      wrapAdd(n .. " (" .. cap1(g[2]) .. ")", px(0x5ED3E0))
      local any = false
      for _, b in ipairs(bl) do if b[3] then wrapAdd(b[2], PX.dim, true); any = true end end
      if not any then for _, b in ipairs(bl) do wrapAdd(b[1] .. ": " .. b[2], PX.dim, true) end end
    end
    for _ = #sg + 1, (sockets or 0) do L[#L + 1] = { "- empty socket", PX.dim, nil, true } end
  end
  local db = tonumber(comp(it, "apotheosis:durability_bonus"))
  if db then L[#L + 1] = { string.format("Ignores %d%% durability loss", math.floor(db * 100 + 0.5)), PX.green } end
  local maxD = comp(it, "minecraft:max_damage") or proto(it, "minecraft:max_damage")
  if maxD then
    local left = maxD - (tonumber(comp(it, "minecraft:damage") or 0) or 0)
    L[#L + 1] = { "Durability " .. left .. "/" .. maxD, PX.dim }
  end
  for _, f in ipairs({ { "apotheosis:from_boss", "Dropped by a boss" }, { "apotheosis:from_chest", "Found in a chest" }, { "apotheosis:from_trader", "Bought from a trader" }, { "apotheosis:from_mob", "Dropped by a mob" } }) do
    if comp(it, f[1]) then L[#L + 1] = { f[2], PX.dim } end
  end
  return L
end

-- big icon + count header; returns y below it
local function detailHeader(ix, iy, x, w, it, count, sub)
  local k = G.k
  local big = 36 * k
  local r = rarityOf(it)
  bevel(ix, iy, big, big, PX.slot, PX.slotTL, PX.slotBR)
  if not drawIcon(ix + 2 * k, iy + 2 * k, it.name, 2 * k) then
    R(ix + 3 * k, iy + 3 * k, big - 6 * k, big - 6 * k, iconCol(it))
    pcall(G.gpu.drawText, ix + 6 * k, iy + 10 * k, clean(initials(it)), PX.text, -1, 2 * k, 1)
  end
  if r then outline(ix + k, iy + k, big - 2 * k, big - 2 * k, RAR_PX[r] or PX.text) end
  local cx = ix + big + 4 * k
  local cw = x + w - cx - 3 * k
  txt(cx, iy + 2 * k, count[1], PX.dim)
  txt(cx, iy + 12 * k, fit(count[2], cw), PX.gold, true)
  if sub then txt(cx, iy + 23 * k, fit(sub, cw), PX.dim) end
  return iy + big + 4 * k
end

-- button rows at the bottom of a panel: rows = { {label, col, fn}, ... } (two per row)
local function panelButtons(ix, iw, bottom, rows)
  local k = G.k
  local bw = math.floor((iw - k) / 2)
  local n = math.ceil(#rows / 2)
  local by = bottom - n * 13 * k
  for i, b in ipairs(rows) do
    local col = (i - 1) % 2
    local row = math.floor((i - 1) / 2)
    local full = (i == #rows and col == 0)
    pbtn(ix + col * (bw + k), by + row * 13 * k, fit(b[1], (full and iw or bw) - 6 * k), b[4], b[3], b[2], full and iw or bw)
  end
  return by
end

local function slotGrid(ox, oy, cols, rows, s, list, first, selKey, onPick)
  for rI = 0, rows - 1 do
    for cI = 0, cols - 1 do
      local gp = list[first + rI * cols + cI + 1]
      local sx, sy = ox + cI * s, oy + rI * s
      drawSlot(sx, sy, s, gp, gp and gp.key == selKey)
      if gp then phit(sx, sy, s, s, function() onPick(gp) end) end
    end
  end
end

local function scrollbar(tx, ty, th, pos, maxPos, page, setPos)
  local k = G.k
  bevel(tx, ty, 5 * k, th, PX.slot, PX.slotTL, PX.slotBR)
  local thH = math.max(6 * k, math.floor(th * page / math.max(page, maxPos + page)))
  local thY = ty + (maxPos > 0 and math.floor((th - thH) * pos / maxPos) or 0)
  bevel(tx, thY, 5 * k, thH, PX.btnOn, PX.hi, PX.lo)
  phit(tx - k, ty, 7 * k, thY - ty, function() setPos(pos - math.max(1, page - 1)) end)
  phit(tx - k, thY + thH, 7 * k, ty + th - thY - thH, function() setPos(pos + math.max(1, page - 1)) end)
end

---------------------------------------------------------------- tab bodies
local function bodyStorage(L)
  local k, s = G.k, L.s
  local list, all = gridView(S.items, true), nil
  S.grid = list
  local _, byKey = gridView(S.items, false)
  -- pinned + recent strip (unfiltered, so pins are always reachable)
  local strip = {}
  local seen = {}
  for _, p in ipairs(cfg.pins) do
    local gp = byKey[p.key] or { item = { name = p.name, displayName = p.displayName, count = 0 }, stock = 0, members = {}, key = p.key, ghost = true, showZero = true }
    gp.pinned = true; strip[#strip + 1] = gp; seen[p.key] = true
  end
  local nPins = #strip
  for _, r in ipairs(cfg.recent) do
    if #strip >= L.cols then break end
    if not seen[r.key] and byKey[r.key] then strip[#strip + 1] = byKey[r.key]; seen[r.key] = true end
  end
  local gy, rows = L.oy, L.rows
  local sel
  local function pick(gp) HX.storageClick(gp) end
  -- holding something from your inventory: a tap anywhere on the grid stores it
  if S.held and S.held.loc.kind ~= "rs" then phit(L.ox, L.oy, L.cols * s, L.rows * s, function() HX.dropHeld({ kind = "rs" }) end) end
  local invY
  if L.cols >= 9 and L.rows >= 8 then invY = L.oy + L.rows * s - 4 * s - 2 * k end
  if #strip > 0 then
    txt(L.ox, gy, nPins > 0 and "Pinned / recent" or "Recent", PX.dim)
    slotGrid(L.ox, gy + 9 * k, L.cols, 1, s, strip, 0, S.selKey, pick)
    gy = gy + 9 * k + s + 4 * k
    rows = math.max(1, math.floor((L.oy + L.rows * s - gy) / s))
  end
  if invY then
    rows = math.max(1, math.floor((invY - 11 * k - gy) / s))
    local inv = {}
    for _, r in ipairs(S.meRows or {}) do if r.src == "me" and r.item then inv[r.slot] = r.item end end
    txt(L.ox, invY - 9 * k, (MGRS[CUR] and MGRS[CUR].owner or "Your") .. " inventory", PX.dim)
    local function cell(slot, cx, cy)
      local it = inv[slot]
      local loc = { kind = "me", slot = slot }
      drawSlot(cx, cy, s, it and { item = it, stock = it.count or 1 } or nil, not S.held and HX.sameLoc(S.selLoc, loc))
      if S.held and HX.sameLoc(S.held.loc, loc) then HX.heldMark(cx, cy, s) end
      phit(cx, cy, s, s, function() HX.slotClick(loc, it, "me:" .. slot) end)
    end
    for r0 = 0, 2 do for i = 1, 9 do cell(9 + r0 * 9 + i, L.ox + (i - 1) * s, invY + r0 * s) end end
    for i = 1, 9 do cell(i, L.ox + (i - 1) * s, invY + 3 * s + 2 * k) end
  end
  local maxRow = math.max(0, math.ceil(#list / L.cols) - rows)
  S.gscroll = math.max(0, math.min(S.gscroll or 0, maxRow))
  slotGrid(L.ox, gy, L.cols, rows, s, list, S.gscroll * L.cols, S.selKey, pick)
  if #list == 0 then txt(L.ox + 2 * k, gy + 4 * k, "No items", PX.dim, true) end
  scrollbar(L.ox + L.cols * s + 2 * k, gy, rows * s, S.gscroll, maxRow, rows, function(v) S.gscroll = v end)
  S.gridRows = rows
  for _, gp in ipairs(strip) do if gp.key == S.selKey then sel = gp end end
  for _, gp in ipairs(list) do if gp.key == S.selKey then sel = gp end end
  -- detail panel
  local x, y, w, h = L.dx, L.by, L.dw, L.bh
  bevel(x, y, w, h, PX.panel, PX.hi, PX.lo)
  local ix, iy, iw = x + 4 * k, y + 4 * k, w - 8 * k
  iy = HX.heldBox(ix, iy, iw)
  local sl = S.selLoc and S.selLoc.kind == "me" and HX.itemAt(S.selLoc)
  if sl then
    local loc = S.selLoc
    local ly = detailHeader(ix, iy, x, w, sl, { "Count", commas(sl.count or 1) }, "Your slot " .. loc.slot)
    local by = panelButtons(ix, iw, y + h - 3 * k, {
      { S.held and "Holding..." or "Pick up", px(0x8F7A1E), (not S.held) and function() HX.pickSlot(loc) end or nil },
      { "To storage", PX.green, function() S.selLoc = nil; HX.pickSlot(loc); HX.dropHeld({ kind = "rs" }) end },
      { "Info", PX.btn, function() S.pinfo = sl end } })
    panelLines(ix, ly, iw, by - 2 * k, itemLines(sl, iw), "me:" .. loc.slot)
    return
  end
  if not sel then
    local total = 0
    for _, g in ipairs(list) do total = total + g.stock end
    panelLines(ix, iy, iw, y + h, { { "Tap an item", PX.dim }, { "" }, { "Showing", PX.dim },
      { commas(#list) .. " stacks" }, { commas(total) .. " items" }, { "" }, { "Pin items you use", PX.dim }, { "a lot from here.", PX.dim } })
    return
  end
  local it = sel.item
  local ly = detailHeader(ix, iy, x, w, it, { "Count", commas(sel.stock) }, #sel.members > 1 and (#sel.members .. " variants") or nil)
  local stack = it.maxStackSize or 64
  local takeN = math.max(1, math.min(stack, sel.stock))
  local btns = {
    { S.held and "Holding..." or "Pick up", px(0x8F7A1E), (sel.stock > 0 and not S.held) and function() HX.pickStore(sel) end or nil },
    { "Take 1", PX.green, sel.stock > 0 and function() takeGroup(sel, 1, "me") end or nil },
    { "Take " .. takeN, PX.green, sel.stock > 0 and function() takeGroup(sel, takeN, "me") end or nil },
    { S.backpacks[1] and "To bag" or "No bag", PX.btn, (S.backpacks[1] and sel.stock > 0) and function() takeGroup(sel, takeN, 1) end or nil },
    { pinIndex(sel.key) and "Unpin" or "Pin", PX.btn, function() togglePin(sel) end, pinIndex(sel.key) ~= nil },
  }
  if it.isCraftable or (HX.CR and HX.CR.can(it.name)) then btns[#btns + 1] = { "Craft", px(0x6A3D8F), function() S.tab = "craft"; S.ckey = it.name; S.camount = 1 end } end
  btns[#btns + 1] = { "Info", PX.btn, function() S.pinfo = it end }
  local by = panelButtons(ix, iw, y + h - 3 * k, btns)
  panelLines(ix, ly, iw, by - 2 * k, itemLines(it, iw), sel.key)
end

-- Craft tab list. The turtle makes it ~10k items long, so it is built in two cached stages:
--  base: filtered + grouped + sorted by name; only when search/filters/recipes change.
--  view: stock numbers + final order; on stock changes. Count/New order = the few items you
--  have, sorted, then everything else in the already-sorted name order (no 10k re-sort).
function HX.craftList()
  local rk = {}
  for r in pairs(S.rar) do rk[#rk + 1] = r end
  table.sort(rk)
  local bk = table.concat({ S.search, S.cat, tostring(S.mod), HX.craftVer or 0, table.concat(rk, ",") }, "|")
  local B = HX.craftBase
  if not B or B.key ~= bk then
    -- recipes sorted by name once per recipe list, so typing in search never re-sorts 10k items
    if HX.craftSortedVer ~= (HX.craftVer or 0) then
      local src = {}
      for i, it in ipairs(S.craftable) do
        it._lnm = it._lnm or (it.displayName or it.name):lower()
        src[i] = it
      end
      table.sort(src, function(x, y) return x._lnm < y._lnm end)
      HX.craftSorted, HX.craftSortedVer = src, HX.craftVer or 0
    end
    local groups, order = {}, {}
    for _, it in ipairs(HX.craftSorted) do
      if passFilters(it, math.huge) then
        local key = groupKey(it)
        local g = groups[key]
        if not g then g = { item = it, stock = 0, members = {}, key = key, showZero = true }; groups[key] = g; order[#order + 1] = g end
        g.members[#g.members + 1] = it
      end
    end
    B = { key = bk, groups = groups, order = order, id = (B and B.id or 0) + 1 }
    HX.craftBase = B
  end
  local sv, sb = HX.stockVer or 0, cfg.sortBy
  local vk = table.concat({ B.id, sv, sb, S.minCount }, "|")
  local V = HX.craftView
  if V and V.key == vk then return V.list end
  local stock = {}
  for _, it in ipairs(S.items) do stock[it.name] = (stock[it.name] or 0) + (it.count or 0) end
  local minC = S.minCount
  local have, rest = {}, {}
  for _, g in ipairs(B.order) do
    local n = 0
    for _, m in ipairs(g.members) do n = n + (stock[m.name] or 0) end
    g.stock = n; g._new = nil
    if minC <= 0 or n >= minC then
      if (sb == "count" and n > 0) or (sb == "new" and HX.gNew(g) > 0) then have[#have + 1] = g
      else rest[#rest + 1] = g end
    end
  end
  local list
  if sb == "count" or sb == "new" then
    table.sort(have, SORTS[sb])
    list = have
    for _, g in ipairs(rest) do list[#list + 1] = g end
  elseif sb == "name" then list = rest
  else
    -- mod / rarity don't depend on stock: sort once per base
    if not (B.sorted and B.sortedBy == sb) then
      local l = {}
      for i, g in ipairs(B.order) do l[i] = g end
      table.sort(l, SORTS[sb] or SORTS.name)
      B.sorted, B.sortedBy = l, sb
    end
    if minC <= 0 then list = B.sorted
    else list = {}; for _, g in ipairs(B.sorted) do if g.stock >= minC then list[#list + 1] = g end end end
  end
  HX.craftView = { key = vk, list = list }
  return list
end

local function bodyCraft(L)
  local k, s = G.k, L.s
  local list = HX.craftList()
  S.grid = list
  local maxRow = math.max(0, math.ceil(#list / L.cols) - L.rows)
  S.cscroll = math.max(0, math.min(S.cscroll or 0, maxRow))
  slotGrid(L.ox, L.oy, L.cols, L.rows, s, list, S.cscroll * L.cols, S.ckey, function(gp) S.ckey = gp.key; S.camount = 1 end)
  if #list == 0 then
    txt(L.ox + 2 * k, L.oy + 4 * k, HX.CR and "Nothing craftable" or "No patterns yet", PX.dim, true)
    txt(L.ox + 2 * k, L.oy + 14 * k, (HX.CR and not HX.CR.hasApi()) and "(restart the server for cc_recipes)" or "(add them in an Autocrafter)", PX.dim)
  end
  scrollbar(L.ox + L.cols * s + 2 * k, L.oy, L.rows * s, S.cscroll, maxRow, L.rows, function(v) S.cscroll = v end)
  S.gridRows = L.rows
  local sel = S.ckey and HX.craftBase and HX.craftBase.groups[S.ckey]
  local x, y, w, h = L.dx, L.by, L.dw, L.bh
  bevel(x, y, w, h, PX.panel, PX.hi, PX.lo)
  local ix, iy, iw = x + 4 * k, y + 4 * k, w - 8 * k
  iy = HX.heldBox(ix, iy, iw)
  if not sel then
    local running = 0
    for _, j in ipairs(S.jobs) do if j.state == "calc" or j.state == "crafting" then running = running + 1 end end
    local tl = { { "Tap something", PX.dim }, { "to craft it.", PX.dim }, { "" },
      { commas(#list) .. " craftable" }, { running .. " RS jobs running", running > 0 and PX.gold or PX.dim } }
    if HX.CR then tl[#tl + 1] = { "Turtle: " .. HX.CR.state, HX.CR.state == "ready" and PX.green or PX.dim } end
    panelLines(ix, iy, iw, y + h, tl)
    panelButtons(ix, iw, y + h - 3 * k, { { "Jobs", PX.btn, function() switchTab("jobs") end } })
    return
  end
  local it = sel.item
  S.camount = math.max(1, S.camount or 1)
  local ly = detailHeader(ix, iy, x, w, it, { "In storage", commas(sel.stock) }, nil)
  ly = panelLines(ix, ly, iw, ly + 20 * k, { { it.displayName or pretty(it.name), PX.text, true } })
  txt(ix, ly, "Amount", PX.dim)
  txt(ix + iw - tw(commas(S.camount)), ly, commas(S.camount), PX.gold, true)
  ly = ly + 11 * k
  local function add(n) return function() S.camount = math.max(1, S.camount + n) end end
  local q = math.floor((iw - 3 * k) / 4)
  for i, d in ipairs({ { "-8", -8 }, { "-1", -1 }, { "+1", 1 }, { "+8", 8 } }) do
    pbtn(ix + (i - 1) * (q + k), ly, d[1], false, add(d[2]), nil, q)
  end
  ly = ly + 13 * k
  for i, d in ipairs({ { "-64", -64 }, { "x2", 0 }, { "+64", 64 } }) do
    local q3 = math.floor((iw - 2 * k) / 3)
    pbtn(ix + (i - 1) * (q3 + k), ly, d[1], false, d[2] == 0 and function() S.camount = S.camount * 2 end or add(d[2]), nil, q3)
  end
  local function craft(dest) return function()
    local n = S.camount
    enqueue("craft", function() HX.craftAny(it, n, dest) end)
  end end
  ly = ly + 13 * k
  local byTop = y + h - 3 * k - 2 * 13 * k
  local CR = HX.CR
  if CR and not it.rsPattern and not it.isCraftable then
    -- turtle recipe: plan it in the background, show what it uses and what's missing
    local pk = it.name .. "|" .. S.camount
    if S.cplanKey ~= pk then
      S.cplanKey = pk; S.cplan = nil
      enqueue("~plan", function()
        if CR.state == "unknown" then CR.connect() end
        local want = S.cplanKey or ""; local nm, amt = want:match("^(.*)|(%d+)$"); if not nm then return end; local p = CR.plan(nm, tonumber(amt), CR.stockFrom(S.items))
        if S.cplanKey == want then S.cplan = p end
        dirty()
      end)
    end
    local pl = {}
    local function lab(id) return CR.label(id) end
    if S.tcraft then pl[#pl + 1] = { S.tcraft.msg, PX.gold }
    elseif CR.state ~= "ready" then pl[#pl + 1] = { "Turtle: " .. (CR.err or CR.state), PX.red } end
    local p = S.cplan
    if not p then pl[#pl + 1] = { "Working out recipe...", PX.dim }
    else
      if p.ok then pl[#pl + 1] = { "Can craft " .. commas(S.camount), PX.green }
      elseif next(p.missing) then
        pl[#pl + 1] = { "Missing:", PX.red }
        for id, c in pairs(p.missing) do pl[#pl + 1] = { commas(c) .. " " .. lab(id), PX.red, false, true } end
      else pl[#pl + 1] = { tostring(p.err or "Can't craft"), PX.red } end
      local u = {}
      for id, c in pairs(p.used) do if c > 0 then u[#u + 1] = { id, c } end end
      table.sort(u, function(a, b) return a[2] > b[2] end)
      if #u > 0 then pl[#pl + 1] = { "Uses:", PX.dim } end
      for _, e in ipairs(u) do pl[#pl + 1] = { commas(e[2]) .. " " .. lab(e[1]), PX.text, false, true } end
      if #p.steps > 1 then
        pl[#pl + 1] = { "Crafts first:", PX.dim }
        for i = 1, #p.steps - 1 do
          local st = p.steps[i]
          pl[#pl + 1] = { commas(st.batches * st.count) .. " " .. lab(st.out), PX.text, false, true }
        end
      end
    end
    panelLines(ix, ly, iw, byTop - 2 * k, pl, "cplan")
  elseif it.rsPattern or it.isCraftable then
    panelLines(ix, ly, iw, byTop - 2 * k, { { "Uses your RS pattern", PX.dim } })
  end
  panelButtons(ix, iw, y + h - 3 * k, {
    { "Craft", px(0x6A3D8F), craft(nil) }, { "& take", px(0x6A3D8F), craft("me") },
    { "Inv: " .. (cfg.feedFromMe and "on" or "off"), cfg.feedFromMe and PX.green or PX.red, function() cfg.feedFromMe = not cfg.feedFromMe; saveCfg() end },
    { "Jobs", PX.btn, function() switchTab("jobs") end },
  })
end

local function meKey(r)
  if r.src == "curio" then return "cu:" .. r.curio .. ":" .. r.slot end
  return r.src == "me" and ("me:" .. r.slot) or ("bp:" .. r.bp .. ":" .. r.slot)
end
local function bodyMe(L)
  local k, s = G.k, L.s
  local mine, bags, curios = {}, {}, {}
  for _, r in ipairs(S.meRows) do
    if r.item then
      local cell = { item = r.item, stock = r.item.count or 0, key = meKey(r), row = r, members = { r.item } }
      if r.src == "me" then cell.loc = { kind = "me", slot = r.slot }
      elseif r.src == "bp" then cell.loc = { kind = "bp", bp = r.bp, slot = r.slot }
      else cell.loc = { kind = "curio", curio = r.curio, slot = r.slot } end
      if not passFilters(r.item) then cell.ghost = true end
      if r.src == "curio" then curios[#curios + 1] = cell
      elseif r.src == "me" then mine[r.slot] = cell
      else bags[r.bp] = bags[r.bp] or {}; table.insert(bags[r.bp], cell) end
    end
  end
  -- lines: title / slot rows of up to 9
  local lines = {}
  local function title(t) lines[#lines + 1] = { title = t } end
  local function row(cells) lines[#lines + 1] = { cells = cells } end
  local function P(slot) return mine[slot] or { empty = true, loc = { kind = "me", slot = slot } } end
  title((MGRS[CUR] and MGRS[CUR].owner or "You") .. "  (" .. tostring(S.freeSlots or "?") .. " free)")
  row({ P(40), P(39), P(38), P(37), nil, P(41) })
  for r0 = 0, 2 do
    local c = {}
    for i = 1, 9 do c[i] = P(9 + r0 * 9 + i) end
    row(c)
  end
  local hb = {}
  for i = 1, 9 do hb[i] = P(i) end
  row(hb)
  for bi, bp in ipairs(S.backpacks) do
    local list = {}
    for _, c in ipairs(bags[bi] or {}) do list[#list + 1] = c end
    list[#list + 1] = { empty = true, loc = { kind = "bp", bp = bi } }   -- "drop here": any free slot
    title(bp.label .. "  (" .. (#list - 1) .. " stacks)")
    for i = 1, #list, 9 do
      local c = {}
      for j = 0, 8 do c[j + 1] = list[i + j] or false end
      row(c)
    end
  end
  -- curios: one line per slot type, label on the left
  if S.curioTypes and #S.curioTypes > 0 then
    title("Curios")
    local per = math.max(1, math.min(9, L.cols) - 3)
    for _, ct in ipairs(S.curioTypes) do
      local cells = {}
      for _, sl in ipairs(ct.slots) do
        local loc = { kind = "curio", curio = ct.id, slot = sl.slot }
        local found
        for _, c in ipairs(curios) do if c.loc.curio == ct.id and c.loc.slot == sl.slot then found = c end end
        cells[#cells + 1] = found or { empty = true, loc = loc }
      end
      for i = 1, #cells, per do
        local c = {}
        for j = 0, per - 1 do c[j + 1] = cells[i + j] end
        lines[#lines + 1] = { cells = c, label = (i == 1) and (pretty(ct.id):gsub("^%l", string.upper)) or "" }
      end
    end
  end
  local cols = math.min(9, L.cols)
  local avail = L.rows * s
  local lineH = function(l) return l.title and 11 * k or s end
  -- scrolling by line
  local total = #lines
  S.mscroll = math.max(0, math.min(S.mscroll or 0, total - 1))
  local y = L.oy
  local shown = 0
  for li = S.mscroll + 1, total do
    local l = lines[li]
    if y + lineH(l) > L.oy + avail then break end
    if l.title then txt(L.ox, y + 2 * k, fit(l.title, cols * s), PX.gold, true)
    else
      local off = 0
      if l.label then
        off = 3
        txt(L.ox, y + math.floor((s - 7 * k) / 2), fit(l.label, 3 * s - 2 * k), PX.dim)
      end
      for ci = 1, cols - off do
        local c = l.cells[ci]
        if c then
          local sx = L.ox + (ci - 1 + off) * s
          local held = S.held and c.loc and HX.sameLoc(S.held.loc, c.loc)
          drawSlot(sx, y, s, (not c.empty) and c or nil, not c.empty and c.key == S.mkey and not S.held)
          if held then HX.heldMark(sx, y, s) end
          if c.loc then
            phit(sx, y, s, s, function()
              if c.empty then HX.slotClick(c.loc, nil, nil) else HX.slotClick(c.loc, c.item, c.key) end
            end)
          end
        end
      end
    end
    y = y + lineH(l); shown = shown + 1
  end
  scrollbar(L.ox + L.cols * s + 2 * k, L.oy, avail, S.mscroll, math.max(0, total - shown), shown, function(v) S.mscroll = math.max(0, v) end)
  S.gridRows = shown
  if not S.online then txt(L.ox, L.oy + avail - 10 * k, "Player offline", PX.red, true) end
  -- detail
  local sel
  for _, r in ipairs(S.meRows) do if r.item and meKey(r) == S.mkey then sel = r end end
  local x, y0, w, h = L.dx, L.by, L.dw, L.bh
  bevel(x, y0, w, h, PX.panel, PX.hi, PX.lo)
  local ix, iy, iw = x + 4 * k, y0 + 4 * k, w - 8 * k
  iy = HX.heldBox(ix, iy, iw)
  if not sel then
    local btns = { { "Dump inv", px(0x8F5A1E), function() enqueue("dump", function() dumpPlayer(); refreshMe(); refreshItems() end) end } }
    for bi, bp in ipairs(S.backpacks) do
      btns[#btns + 1] = { "Empty " .. bp.label, px(0x8F5A1E), function() enqueue("emptybp", function() emptyBackpack(bi); refreshMe(); refreshItems() end) end }
      -- chests: type a name in the search box, then tap "Name <chest>"
      if bp.kind == "chest" and S.search ~= "" then
        btns[#btns + 1] = { "Name " .. bp.label, PX.btn, function() local nm = S.search; S.search = ""; enqueue("chestname", function() HX.CH.rename(bp.per, nm); refreshMe() end) end }
      end
    end
    btns[#btns + 1] = { "Refresh", PX.btn, function() enqueue("~me", refreshMe) end }
    local by = panelButtons(ix, iw, y0 + h - 3 * k, btns)
    panelLines(ix, iy, iw, by - 2 * k, { { "Tap a slot to see it,", PX.dim }, { "then Pick up to move.", PX.dim }, { "" },
      { "Name a chest: type it,", PX.dim }, { "tap Name <chest>.", PX.dim }, { "" },
      { "Dump inv keeps your", PX.dim }, { cfg.protectHotbar and "hotbar and armour." or "armour.", PX.dim } })
    return
  end
  local it = sel.item
  local where = sel.src == "me" and ("Your slot " .. sel.tag) or sel.src == "curio" and ("Curios: " .. pretty(sel.curio)) or ((S.backpacks[sel.bp] and S.backpacks[sel.bp].label or "?") .. " slot " .. sel.slot)
  local ly = detailHeader(ix, iy, x, w, it, { "Count", commas(it.count or 0) }, where)
  local function mv(to) return function() S.mkey = nil; enqueue("move", function() moveFromRow(sel, to); refreshMe(); refreshItems() end) end end
  local btns = { { S.held and "Holding..." or "Pick up", px(0x8F7A1E), (not S.held) and function() HX.pickSlot({ kind = sel.src, slot = sel.slot, bp = sel.bp, curio = sel.curio }) end or nil }, { "To storage", PX.green, mv("rs") } }
  if sel.src == "bp" or sel.src == "curio" then btns[#btns + 1] = { "To you", PX.green, mv("me") } end
  for bi, bp in ipairs(S.backpacks) do
    if sel.src ~= "curio" and not (sel.src == "bp" and sel.bp == bi) and not HX.isContainer(it.name) then btns[#btns + 1] = { "To " .. bp.label, PX.btn, mv(bi) } end
  end
  btns[#btns + 1] = { "Info", PX.btn, function() S.pinfo = it end }
  local by = panelButtons(ix, iw, y0 + h - 3 * k, btns)
  panelLines(ix, ly, iw, by - 2 * k, itemLines(it, iw), "me:" .. tostring(S.mkey))
end

-- full item info as a pixel overlay (replaces the old text popup on the wall)
function HX.pxCol(c)
  if c == nil or c == colors.black or c == colors.white then return PX.text end
  if c == colors.gray or c == colors.lightGray then return PX.dim end
  if c == colors.blue then return PX.gold end
  if c == colors.purple or c == colors.magenta then return PX.glint end
  return argb(c)
end
function HX.infoOverlay(pw, ph)
  local k, it = G.k, S.pinfo
  phit(1, 1, pw, ph, function() S.pinfo = nil end)
  local w = math.min(pw - 12 * k, 360 * k)
  local h = ph - 20 * k
  local x, y = math.floor((pw - w) / 2), 10 * k
  R(x + 2 * k, y + 2 * k, w, h, PX.shadow)
  bevel(x, y, w, h, PX.panel, PX.hi, PX.lo)
  phit(x, y, w, h, function() end)
  local ix, iy, iw = x + 5 * k, y + 5 * k, w - 10 * k
  local ly = detailHeader(ix, iy, x, w - 44 * k, it, { "Count", commas(it.count or 0) }, modOf(it))
  pbtn(x + w - 42 * k, y + 5 * k, "Close", false, function() S.pinfo = nil end, PX.red, 36 * k)
  local r = rarityOf(it)
  local L = {}
  for _, l in ipairs(wrapText(it.displayName or pretty(it.name), iw)) do L[#L + 1] = { l, r and RAR_PX[r] or PX.text, true } end
  for _, l in ipairs(itemInfo(it)) do
    local ind = l[1]:sub(1, 2) == "  "
    local col = l[3] and PX.gold or HX.pxCol(l[2])
    if l[3] then L[#L + 1] = { "" } end
    for _, wl in ipairs(wrapText(l[1], iw - (ind and 6 * k or 0))) do L[#L + 1] = { wl, col, l[3], ind or nil } end
  end
  R(ix, ly - 2 * k, iw, k, PX.lo)
  panelLines(ix, ly + k, iw, y + h - 4 * k, L, "info:" .. keyOf(it))
end

---------------------------------------------------------------- pixel popups (filters, settings, keyboard, jobs)
HX.PIXPOP = { filter = true, settings = true, job = true, task = true, emptybp = true }
-- centered modal panel; returns inner x, y, w and the panel's bottom
function HX.pModal(pw, ph, title, w, h)
  local k = G.k
  w = math.min(w, pw - 6 * k); h = math.min(h, ph - 6 * k)
  local x, y = math.floor((pw - w) / 2) + 1, math.floor((ph - h) / 2) + 1
  R(x + 2 * k, y + 2 * k, w, h, PX.shadow)
  bevel(x, y, w, h, PX.panel, PX.hi, PX.lo)
  phit(x, y, w, h, function() end)
  txt(x + 5 * k, y + 5 * k, fit(title, w - 26 * k), PX.gold, true)
  pbtn(x + w - 17 * k, y + 3 * k, "x", false, function() S.popup = nil; S.keyboard = false end, PX.red, 14 * k)
  return x + 5 * k, y + 18 * k, w - 10 * k, y + h - 4 * k
end
-- buttons that wrap onto new lines: items = { {label, on, fn, col}, ... }; returns y below
function HX.pFlow(x, y, w, items)
  local k, cx = G.k, x
  for _, b in ipairs(items) do
    local bw = tw(b[1]) + 7 * k
    if cx > x and cx + bw > x + w then cx = x; y = y + 13 * k end
    cx = pbtn(cx, y, b[1], b[2], b[3], b[4], math.min(bw, w))
  end
  return y + 13 * k
end
function HX.popFilter(pw, ph)
  local k = G.k
  local ix, y, iw = HX.pModal(pw, ph, "Filters", 230 * k, 186 * k)
  local function lbl(t) txt(ix, y, t, PX.dim); y = y + 9 * k end
  lbl("Show")
  local cl = {}
  for _, c in ipairs(CATS) do cl[#cl + 1] = { c.label, S.cat == c.id, function() S.cat = c.id; S.gscroll = 0 end } end
  y = HX.pFlow(ix, y, iw, cl) + k
  lbl("Rarity (tap to toggle)")
  local rl = {}
  for _, rn in ipairs(RARITIES) do
    local on = S.rar[rn]
    rl[#rl + 1] = { rn:sub(1, 1):upper() .. rn:sub(2), on, function() S.rar[rn] = (not on) or nil; S.gscroll = 0 end, on and RAR_PX[rn] and px(0x4A4B55) or nil }
  end
  y = HX.pFlow(ix, y, iw, rl) + k
  -- mod picker
  local mods, seen = {}, {}
  for _, it in ipairs(S.items) do local m = modOf(it); if not seen[m] then seen[m] = true; mods[#mods + 1] = m end end
  table.sort(mods)
  local idx = 0
  for i, m in ipairs(mods) do if m == S.mod then idx = i end end
  lbl("Mod")
  local mx = pbtn(ix, y, "<", false, function() idx = idx - 1; if idx < 1 then idx = #mods end; S.mod = mods[idx]; S.gscroll = 0 end, nil, 14 * k)
  local anyW = tw("Any") + 7 * k
  local nameW = iw - 14 * k - k - 14 * k - k - anyW - k
  bevel(mx, y, nameW, 12 * k, PX.slot, PX.slotTL, PX.slotBR)
  txt(mx + 3 * k, y + 2 * k, fit(S.mod or "any mod", nameW - 6 * k), S.mod and PX.text or PX.dim)
  mx = mx + nameW + k
  mx = pbtn(mx, y, ">", false, function() idx = idx + 1; if idx > #mods then idx = 1 end; S.mod = mods[idx]; S.gscroll = 0 end, nil, 14 * k)
  pbtn(mx, y, "Any", S.mod == nil, function() S.mod = nil end, nil, anyW)
  y = y + 14 * k
  lbl("At least")
  local ml = {}
  for _, n in ipairs(MINCOUNTS) do ml[#ml + 1] = { n == 0 and "any" or short(n), S.minCount == n, function() S.minCount = n end } end
  y = HX.pFlow(ix, y, iw, ml) + k
  lbl("Sort by")
  local sl = {}
  for _, kk in ipairs({ { "count", "Count" }, { "name", "Name" }, { "mod", "Mod" }, { "rarity", "Rarity" }, { "new", "Newest" } }) do
    sl[#sl + 1] = { kk[2], cfg.sortBy == kk[1], function() cfg.sortBy = kk[1]; saveCfg() end }
  end
  y = HX.pFlow(ix, y, iw, sl) + 2 * k
  local bx = pbtn(ix, y, "Clear all", false, function() S.cat = "all"; S.rar = {}; S.mod = nil; S.minCount = 0; S.search = "" end, PX.red)
  pbtn(bx, y, "Done", false, function() S.popup = nil end, PX.green)
end
function HX.popSettings(pw, ph)
  local k = G.k
  local ix, y, iw = HX.pModal(pw, ph, "Settings", 200 * k, 120 * k)
  local function tog(label, key)
    local on = cfg[key] and true or false
    pbtn(ix, y, on and "ON" or "OFF", on, function() cfg[key] = not cfg[key]; saveCfg() end, on and PX.green or PX.red, 24 * k)
    txt(ix + 27 * k, y + 2 * k, fit(label, iw - 27 * k), PX.text)
    y = y + 14 * k
  end
  tog("Keep hotbar out of dumps", "protectHotbar")
  tog("Crafting uses my inventory", "feedFromMe")
  txt(ix, y + 2 * k, "UI size", PX.dim)
  local ul = {}
  for _, v in ipairs({ "auto", 1, 2, 3 }) do
    ul[#ul + 1] = { tostring(v), (cfg.uiScale or "auto") == v, function() cfg.uiScale = (v ~= "auto") and v or nil; saveCfg() end }
  end
  y = HX.pFlow(ix + 34 * k, y, iw - 34 * k, ul) + 2 * k
  txt(ix, y, "inv " .. VERSION .. "   Tab key = next tab", PX.dim)
end
function HX.popEmptyBp(pw, ph)
  local k = G.k
  local ix, y, iw = HX.pModal(pw, ph, "Empty which bag into storage?", 200 * k, 70 * k)
  local l = {}
  for i, bp in ipairs(S.backpacks) do
    l[#l + 1] = { bp.label, false, function() S.popup = nil; enqueue("empty", function() emptyBackpack(i); refreshMe(); refreshItems() end) end, px(0x8F5A1E) }
  end
  if #l == 0 then txt(ix, y, "No bags found", PX.dim) else HX.pFlow(ix, y, iw, l) end
end
function HX.popJob(pw, ph)
  local k, p = G.k, S.popup
  if p.kind == "task" then
    local t = p.task
    local res = t.resource or {}
    local ix, y = HX.pModal(pw, ph, (t.quantity or "?") .. "x " .. (res.displayName or res.name or "?"), 200 * k, 64 * k)
    txt(ix, y, (t.crafted or 0) .. " / " .. (t.quantity or "?") .. " crafted  (" .. math.floor(t.completion or 0) .. "%)", PX.text)
    pbtn(ix, y + 14 * k, "Cancel job", false, function() S.popup = nil
      enqueue("cancel", function() try(rs.cancelCraftingTasks, { name = res.name }); refreshTasks() end) end, PX.red)
    return
  end
  local j = p.job
  local ix, y, iw, bot = HX.pModal(pw, ph, j.count .. "x " .. (j.item.displayName or j.item.name), 220 * k, 120 * k)
  txt(ix, y, fit("Status: " .. tostring(j.msg), iw), PX.text); y = y + 10 * k
  for _, m in ipairs(j.missing or {}) do
    if y > bot - 26 * k then break end
    txt(ix, y, fit("need " .. short(m.count) .. "x " .. (m.displayName or m.name), iw), PX.red); y = y + 10 * k
  end
  local by = bot - 13 * k
  if j.state == "calc" or j.state == "crafting" then
    pbtn(ix, by, "Cancel", false, function() S.popup = nil; enqueue("cancel", function() try(j.job.cancel); j.state = "error"; j.msg = "Canceled" end) end, PX.red)
  else
    pbtn(ix, by, j.state == "done" and "Craft again" or "Retry", false, function() S.popup = nil
      enqueue("craft", function() j.retried = false; j.missing = nil; if cfg.feedFromMe then refreshMe() end; startCraft(j.item, j.count, j.deliver, j) end) end, px(0x6A3D8F))
  end
end
-- on-screen keyboard for the search box (pixel)
function HX.pKeyboard(pw, ph)
  local k = G.k
  local rows = { "1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm" }
  local kw = math.max(12 * k, math.min(22 * k, math.floor((pw - 12 * k) / 10) - k))
  local w = 10 * (kw + k) + 9 * k
  local h = 18 * k + 5 * 13 * k + 4 * k
  local x, y = math.floor((pw - w) / 2) + 1, ph - h - 12 * k
  R(x + 2 * k, y + 2 * k, w, h, PX.shadow)
  bevel(x, y, w, h, PX.panel, PX.hi, PX.lo)
  phit(x, y, w, h, function() end)
  bevel(x + 4 * k, y + 3 * k, w - 8 * k, 12 * k, PX.slot, PX.slotTL, PX.slotBR)
  txt(x + 7 * k, y + 5 * k, fit((S.search == "" and "Type to search" or S.search) .. "_", w - 14 * k), S.search == "" and PX.dim or PX.text)
  local ky = y + 18 * k
  for r, row in ipairs(rows) do
    local kx = x + 4 * k + (r - 1) * math.floor(kw / 2)
    for i = 1, #row do
      local ch = row:sub(i, i)
      kx = pbtn(kx, ky, ch, false, function() S.search = S.search .. ch; S.gscroll = 0 end, nil, kw)
    end
    ky = ky + 13 * k
  end
  local kx = x + 4 * k
  local spec = { { "space", " " }, { ",", "," }, { '"', '"' }, { "@", "@" }, { "#", "#" }, { "$", "$" } }
  for _, sp in ipairs(spec) do
    local v = sp[2]
    kx = pbtn(kx, ky, sp[1], false, function() S.search = S.search .. v; S.gscroll = 0 end, nil, sp[1] == "space" and 2 * kw or kw)
  end
  kx = pbtn(kx, ky, "del", false, function() S.search = S.search:sub(1, -2); S.gscroll = 0 end, PX.red, kw + 6 * k)
  pbtn(kx, ky, "OK", false, function() S.keyboard = false end, PX.green, math.max(kw, x + w - 4 * k - kx))
end
-- Jobs tab (pixel): your crafting jobs and RS autocrafting tasks
function HX.bodyJobs(L)
  local k, s = G.k, L.s
  local x, y, w = L.ox, L.oy, L.cols * s
  local rows = S.view or {}
  if #rows == 0 then txt(x, y, "No crafting jobs", PX.dim, true); return end
  local rh = 12 * k
  local fitN = math.max(1, math.floor((L.rows * s) / rh))
  S.jscroll = math.max(0, math.min(S.jscroll or 0, #rows - fitN))
  for i = S.jscroll + 1, math.min(#rows, S.jscroll + fitN) do
    local r = rows[i]
    local name, right, col, fn
    if r.job then
      local j = r.job
      name = j.count .. "x " .. (j.item.displayName or j.item.name)
      right = tostring(j.msg or j.state)
      col = j.state == "done" and px(0x3EE85B) or (j.state == "error" and PX.red or PX.gold)
      fn = function() S.popup = { kind = "job", job = j } end
    else
      local t = r.task
      local res = t.resource or {}
      name = (t.quantity or "?") .. "x " .. (res.displayName or res.name or "?") .. " (RS)"
      right = math.floor(t.completion or 0) .. "%"
      col = PX.gold
      fn = function() S.popup = { kind = "task", task = t } end
    end
    if i % 2 == 0 then R(x, y, w, rh, px(0x24252B)) end
    local rw = math.min(tw(right), math.floor(w / 2))
    txt(x + 2 * k, y + 2 * k, fit(name, w - rw - 8 * k), PX.text)
    txt(x + w - rw - 2 * k, y + 2 * k, fit(right, rw), col)
    phit(x, y, w, rh, fn)
    y = y + rh
  end
  local dx = L.dx
  bevel(dx, L.by, L.dw - 2 * k, L.bh, PX.panel, PX.hi, PX.lo)
  local ix = dx + 5 * k
  txt(ix, L.by + 5 * k, "Jobs", PX.gold, true)
  local ly = L.by + 18 * k
  for _, l in ipairs(wrapText("Tap a job to cancel or retry it. Start crafts from the Craft tab.", L.dw - 12 * k)) do txt(ix, ly, l, PX.dim); ly = ly + 10 * k end
  local done = 0
  for _, j in ipairs(S.jobs) do if j.state ~= "calc" and j.state ~= "crafting" then done = done + 1 end end
  if done > 0 then
    pbtn(ix, ly + 4 * k, "Clear finished", false, function()
      local keep = {}
      for _, j in ipairs(S.jobs) do if j.state == "calc" or j.state == "crafting" then keep[#keep + 1] = j end end
      S.jobs = keep
    end)
  end
end
function HX.pixelOverlay(t, pw, ph)
  if not (S.popup or S.keyboard) then return end
  t.overlayFrom = #G.hits + 1
  if S.popup then
    local kd = S.popup.kind
    if kd == "filter" then HX.popFilter(pw, ph)
    elseif kd == "settings" then HX.popSettings(pw, ph)
    elseif kd == "emptybp" then HX.popEmptyBp(pw, ph)
    elseif kd == "job" or kd == "task" then HX.popJob(pw, ph) end
  elseif S.keyboard then HX.pKeyboard(pw, ph) end
end

-- Enchant tab (invapoth.lua): drawing helpers it uses (kept in one function: Lua caps upvalues per function)
function HX.apU()
  if not HX.apUT then
    HX.apUT = { G = function() return G end, PX = PX, RAR_PX = RAR_PX, R = R, bevel = bevel, txt = txt, tw = tw, fit = fit,
      pbtn = pbtn, phit = phit, px = px, wrapText = wrapText, gridView = gridView, slotGrid = slotGrid, scrollbar = scrollbar,
      drawSlot = drawSlot, panelLines = panelLines, panelButtons = panelButtons, commas = commas, pretty = pretty,
      rarityOf = rarityOf, enchantsOf = enchantsOf }
  end
  return HX.apUT
end

---------------------------------------------------------------- frame
local function renderPixel(t)
  local g = t.gpuDev
  local pw, ph = g.getSize()
  local k = math.max(1, math.min(math.floor(pw / 250), math.floor(ph / 180)))
  if tonumber(cfg.uiScale) then k = math.max(1, math.min(k, cfg.uiScale)) end
  G = { gpu = g, k = k, hits = {}, hov = {} }
  t.hits = G.hits; t.hov = G.hov; t.overlayFrom = 1
  g.fill(PX.bg)
  -- top bar: tabs + player + settings
  local topH = 14 * k
  bevel(1, 1, pw, topH, PX.panel, PX.hi, PX.lo)
  local x = 2 * k + 1
  local tabList = { { "storage", "Storage" }, { "me", "Me" }, { "craft", "Craft" }, { "jobs", "Jobs" } }
  if HX.AP and (S.tab == "apoth" or HX.AP.any()) then table.insert(tabList, 4, { "apoth", "Enchant" }) end
  for _, tb in ipairs(tabList) do
    local id = tb[1]
    x = pbtn(x, k + 1, tb[2], S.tab == id, function() switchTab(id) end)
  end
  local rx = pw - 2 * k - 12 * k
  pbtn(rx, k + 1, "=", false, function() S.popup = { kind = "settings" } end, nil, 12 * k)
  if #MGRS > 1 then
    local name = fit(MGRS[CUR].owner, math.max(20 * k, rx - x - 12 * k))
    local nw = tw(name) + 7 * k
    pbtn(rx - nw - k, k + 1, name, true, switchPlayer, px(0x6B5A1E), nw)
  end
  -- search row
  local sy = topH + 2 * k + 1
  local nf = activeFilters()
  local fl = nf > 0 and ("Filter " .. nf) or "Filter"
  local catLbl = CAT_BY_ID[S.cat].label
  local right = tw(fl) + 7 * k + tw(catLbl) + 7 * k + 12 * k + 3 * k
  local sw = pw - 4 * k - right
  bevel(2 * k + 1, sy, sw, 12 * k, PX.slot, PX.slotTL, PX.slotBR)
  if S.search == "" then txt(5 * k + 1, sy + 2 * k, fit("Search...", sw - 6 * k), PX.dim)
  else txt(5 * k + 1, sy + 2 * k, fit(S.search .. "_", sw - 6 * k), PX.text) end
  phit(2 * k + 1, sy, sw, 12 * k, function() setStatus("Type on the keyboard to search", colors.lightGray) end)
  x = 2 * k + 1 + sw + k
  x = pbtn(x, sy, "x", false, function() S.search = ""; S.gscroll = 0 end, PX.red, 12 * k)
  x = pbtn(x, sy, catLbl, S.cat ~= "all", cycleCat)
  pbtn(x, sy, fl, nf > 0, function() S.popup = { kind = "filter" } end)
  local by = sy + 14 * k
  -- removable filter chips
  local chips = filterChips()
  if #chips > 0 then
    local cx = 2 * k + 1
    for _, c in ipairs(chips) do
      local label = c[1] .. " x"
      local cw = tw(label) + 7 * k
      if cx + cw > pw - 2 * k then break end
      local fn = c[2]
      cx = pbtn(cx, by, label, false, function() fn(); S.gscroll = 0 end, c[3] and px(0x33343B) or PX.btn, cw)
    end
    by = by + 14 * k
  end
  -- body layout
  local statusH = 11 * k
  local bh = ph - by - statusH - k
  local s = 18 * k
  local dw = math.max(100 * k, math.floor(pw * 0.38))
  local gw = pw - dw - 5 * k
  local cols = math.max(1, math.floor((gw - 8 * k - 7 * k) / s))
  if S.tab == "me" then cols = math.max(1, math.min(9, math.floor((pw - 80 * k - 5 * k - 15 * k) / s))) end
  local rows = math.max(1, math.floor((bh - 8 * k) / s))
  gw = cols * s + 8 * k + 7 * k
  dw = pw - gw - 5 * k
  local gx = 2 * k + 1
  bevel(gx, by, gw, bh, PX.panel, PX.hi, PX.lo)
  local L = { s = s, cols = cols, rows = rows, ox = gx + 4 * k, oy = by + 4 * k, by = by, bh = bh, dx = gx + gw + k, dw = dw }
  if S.tab == "me" then bodyMe(L) elseif S.tab == "craft" then bodyCraft(L) elseif S.tab == "jobs" then HX.bodyJobs(L)
  elseif S.tab == "apoth" and HX.AP then HX.AP.body(L, HX.apU()) else bodyStorage(L) end
  -- status bar: storage used, last message, player, time
  local yy = ph - statusH + 1
  R(1, yy, pw, statusH, PX.panel); R(1, yy, pw, k, PX.lo)
  local sx = 3 * k + 1
  local pct = (S.max and S.max > 0) and math.floor((S.used or 0) / S.max * 100) or nil
  if pct then
    local bwid = 30 * k
    R(sx, yy + 3 * k, bwid, 5 * k, PX.barBg)
    R(sx, yy + 3 * k, math.floor(bwid * math.min(100, pct) / 100), 5 * k, pct > 90 and PX.red or PX.barFg)
    sx = sx + bwid + 3 * k
    txt(sx, yy + 2 * k, pct .. "%", PX.text); sx = sx + tw(pct .. "%") + 6 * k
  end
  local clock = textutils.formatTime(os.time(), false)
  local who = MGRS[CUR] and MGRS[CUR].owner or "?"
  local rtxt = (S.busy and "* " or "") .. who .. "  " .. clock
  txt(pw - tw(rtxt) - 3 * k, yy + 2 * k, rtxt, PX.dim)
  txt(sx, yy + 2 * k, fit(S.status, pw - tw(rtxt) - 9 * k - sx), argb(S.statusCol or colors.lightGray))
  if S.pinfo then HX.infoOverlay(pw, ph) end
  HX.pixelOverlay(t, pw, ph)
  if S.held then outline(1, 1, pw, ph, PX.gold, 2 * k); pcall(HX.drawCursor, t) end
  if HX.TT then pcall(HX.TT.draw, t, pw, ph, { S = S, G = G, R = R, txt = txt, tw = tw, fit = fit, wrap = wrapText, rarityOf = rarityOf, commas = commas, modOf = modOf }) end
  pcall(g.sync)
end

local function pixelScroll(d)
  if S.pinfo then
    local key = "info:" .. keyOf(S.pinfo)
    S.ds = S.ds or {}; S.ds[key] = math.max(0, (S.ds[key] or 0) + d * 3)
  elseif S.tab == "craft" then S.cscroll = math.max(0, (S.cscroll or 0) + d)
  elseif S.tab == "jobs" then S.jscroll = math.max(0, (S.jscroll or 0) + d)
  elseif S.tab == "apoth" and HX.AP then HX.AP.scrollBy(d)
  elseif S.tab == "me" then S.mscroll = math.max(0, (S.mscroll or 0) + d)
  else S.gscroll = math.max(0, (S.gscroll or 0) + d) end
end

local function render(t)
  t.pixel = false
  if t.gpuDev and (not S.popup or HX.PIXPOP[S.popup.kind]) then
    local ok, err = pcall(renderPixel, t)
    if ok then t.pixel = true; return end
    S.status = "GPU draw: " .. tostring(err); S.statusCol = colors.red
  end
  if not HX.viewBuilt then buildView(); HX.viewBuilt = true end
  T, W, H, TN = t.win, t.w, t.h, t.name
  HITS = {}
  t.hits = HITS
  listBottom = H - 2
  listTop = (S.tab == "jobs") and 3 or 4
  T.setVisible(false)
  T.setBackgroundColor(colors.black); T.clear()
  drawTabs(); drawSearch()
  if S.tab ~= "jobs" then drawChips() end
  drawList(); drawBottom()
  t.overlayFrom = (S.popup or S.keyboard) and (#HITS + 1) or 1
  if S.popup then drawPopup() end
  drawKeyboard()
  T.setVisible(true)
end

local function redraw()
  -- buildView sorts the whole list (10k+ on Craft): pixel screens don't use it except on Jobs
  HX.viewBuilt = false
  if S.tab == "jobs" then buildView(); HX.viewBuilt = true end
  for _, t in ipairs(targets) do pcall(render, t) end
end

local function click(t, x, y)
  if not t or not t.hits then return end
  -- last drawn wins (popups/keyboard on top); "low" hits only swallow
  for i = #t.hits, (t.overlayFrom or 1), -1 do
    local h = t.hits[i]
    if x >= h[1] and x <= h[3] and y >= h[2] and y <= h[4] then
      h[5](); return
    end
  end
  -- click outside popup/keyboard closes it
  if S.keyboard then S.keyboard = false elseif S.popup then S.popup = nil elseif S.pinfo then S.pinfo = nil end
end

-- Apotheosis tables (invapoth.lua + the cc_apoth_tables server mod): the Enchant tab
do
  local path = fs.combine(fs.getDir(shell.getRunningProgram()), "invapoth.lua")
  if fs.exists(path) then
    local ok, m = pcall(dofile, path)
    if ok and type(m) == "table" then
      HX.AP = m
      m.init({ rs = rs, isSide = isSide, enqueue = enqueue, setStatus = setStatus, dirty = dirty, S = S,
        refreshItems = refreshItems, exactFilter = exactFilter, player = function() return MGRS[CUR] and MGRS[CUR].owner end })
    else printError("invapoth.lua: " .. tostring(m)) end
  end
end

---------------------------------------------------------------- loops
local function worker()
  while S.running do
    if #queue > 0 then
      local q = table.remove(queue, 1)
      S.busy = q.label; dirty()
      local ok, err = pcall(q.fn)
      if not ok then setStatus("Error: " .. tostring(err), colors.red) end
      S.busy = nil; dirty()
    else
      os.pullEvent("inv_work")
    end
  end
end

local function ticker()
  local n = 0
  while S.running do
    sleep(1)
    n = n + 1
    local active = false
    for _, j in ipairs(S.jobs) do if j.state == "calc" or j.state == "crafting" then active = true end end
    if active then enqueue("~poll", function() refreshTasks(); pollJobs() end)
    elseif S.tab == "jobs" and n % 3 == 0 then enqueue("~tasks", refreshTasks) end
    if not S.popup and not S.keyboard then
      if (S.tab == "me" or S.tab == "storage") and n % 5 == 0 and (S.moving or 0) == 0 then enqueue("~me", refreshMe) end
      if (S.tab == "storage" or S.tab == "craft" or S.tab == "apoth") and n % 15 == 0 then enqueue("~items", refreshItems) end
      if S.tab == "apoth" and HX.AP and n % 3 == 0 then enqueue("~apoth", HX.AP.refresh) end
    end
    if active then dirty() end
  end
end

local function ui()
  redraw()
  while S.running do
    local ev = { os.pullEvent() }
    -- input from the full-screen wall viewer (tm_wallview mod): tm_monitor_<ev>(name, x, y, param)
    if ev[1] == "tm_monitor_char" and type(ev[5]) == "number" then ev = { "char", string.char(ev[5]) }
    elseif ev[1] == "tm_monitor_key" and type(ev[5]) == "number" then ev = { "key", ev[5], false }
    elseif ev[1] == "tm_monitor_mouse_scroll" and type(ev[5]) == "number" then ev = { "mouse_scroll", ev[5], 1, 1 }
    elseif ev[1] == "tm_monitor_mouse_move" or ev[1] == "tm_monitor_mouse_leave" then
      ev = HX.TT and HX.TT.move(targets, ev) or { "inv_hover" }
      if S.held and HX.TT then ev = { "inv_redraw" } end
    end
    local e = ev[1]
    local draw = true
    if e == "inv_redraw" then
      -- just redraw
    elseif e == "mouse_click" then
      click(targets[1], ev[3], ev[4])
    elseif e == "tm_monitor_touch" then
      for _, t in ipairs(targets) do
        if t.name == ev[2] and t.pixel then click(t, ev[3], ev[4])
        elseif t.name == ev[2] and t.gpu then click(t, math.floor((ev[3] - 1) / t.gpu.CW) + 1, math.floor((ev[4] - 1) / t.gpu.CH) + 1) end
      end
    elseif e == "monitor_touch" then
      for _, t in ipairs(targets) do if t.name == ev[2] then click(t, ev[3], ev[4]) end end
    elseif e == "mouse_scroll" then
      if S.popup and S.popup.infoMax then
        local n = targets[1].name
        S.popup.info[n] = math.max(0, math.min(S.popup.infoMax[n] or 0, (S.popup.info[n] or 0) + ev[2] * 2))
      else S.scroll = math.max(0, S.scroll + ev[2] * 3); pixelScroll(ev[2]) end
    elseif e == "char" then
      if S.tab ~= "jobs" and not S.popup then S.search = S.search .. ev[2]; S.scroll = 0; S.gscroll = 0 end
    elseif e == "key" then
      if ev[2] == keys.backspace then S.search = S.search:sub(1, -2); S.scroll = 0
      elseif ev[2] == keys.delete then S.search = ""
      elseif ev[2] == keys.pageDown then S.scroll = S.scroll + listRows() - 1; pixelScroll((S.gridRows or 4) - 1)
      elseif ev[2] == keys.pageUp then S.scroll = math.max(0, S.scroll - listRows() + 1); pixelScroll(1 - (S.gridRows or 4))
      elseif ev[2] == keys.tab then
        local order = { storage = "me", me = "craft", craft = "jobs", jobs = "storage", apoth = "jobs" }
        S.tab = order[S.tab]; S.scroll = 0; S.popup = nil
        if S.tab == "me" then enqueue("~me", refreshMe) elseif S.tab == "jobs" then enqueue("~tasks", refreshTasks) end
      end
    elseif e == "monitor_resize" or e == "peripheral" or e == "peripheral_detach" or e == "term_resize" then
      setupTargets(); scanManagers(); enqueue("~me", refreshMe)
    else
      draw = false
    end
    if draw then redraw() end
  end
end

setupTargets()
setStatus("inv " .. VERSION .. " - loading...")
enqueue("~items", function() refreshItems(); refreshMe(); if HX.AP then pcall(HX.AP.refresh) end; setStatus("Ready") end)
local ok, err = pcall(parallel.waitForAny, ui, worker, ticker)
for _, t in ipairs(targets) do
  for i = 0, 15 do pcall(t.dev.setPaletteColour, 2 ^ i, term.nativePaletteColour(2 ^ i)) end
  t.dev.setBackgroundColor(colors.black); t.dev.clear(); t.dev.setCursorPos(1, 1)
end
if not ok and err ~= "Terminated" then printError(err) end
print("inv stopped.")

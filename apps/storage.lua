-- storage: the storage app on a Menu Terminal (cc_menus). Right-click the terminal to open it.
--   storage            run it
--   storage startup    run it, and start it whenever this computer boots
-- Needs on the same cable: Menu Terminal, RS Bridge and/or ME Bridge (AE2). Optional: Inventory Managers (curios, bags, Store all),
-- chests (Bags tab), a crafting turtle running invcrafter (Auto tab), a Tom's GPU (wall mirror).
-- Enchanting, reforging, augmenting, gems and salvaging are in the apoth app since 1.5.0.
-- Uses invcraft.lua (same file as the inv app) and menuwall.lua. Settings: storage.cfg { rows = 5..8 }
local VERSION = "1.7.0"
local DIR = fs.getDir(shell.getRunningProgram())

if (...) == "startup" then
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "storage") .. '")\n'); f.close()
    print("storage will start on boot")
  end
end

---------------------------------------------------------------- devices
local T, TN                       -- menu terminal and its name
local P = {}                      -- P.rs, P.rsName, P.tables[n] (names of the Apotheosis tables), P.gpu
local S = { tab = {}, sort = 1, jobs = {}, qty = 1, plan = nil, busy = false,
  sys = "rs",                     -- which storage the menu shows: "rs", "me", or "all" = both as one (cc_menus 1.6.0)
  want = nil,                     -- the one picked with the RS / AE2 button of older jars (storage.sys)
  home = "rs",                    -- "all": where items go that neither has yet (storage.new)
  ins = {}, wearing = 0, hold = 0, stray = false, kept = {} }
local SYSNAME = { rs = "RS", me = "AE2", all = "storage" }
local CR                          -- invcraft module
local B = { list = {}, page = 1, names = {}, stray = true }   -- bags and chests, see part 5
local F = { st = {}, ov = {}, sent = {}, items = {}, mods = {}, modn = {}, extra = {}, at = -99, ready = false, text = {}, typeN = 0 }   -- filters of the storage tab

local SIDES = {}
for _, s in ipairs(redstone.getSides()) do SIDES[s] = true end
local function isSide(n) return SIDES[n] == true end
-- things on a cable only reach things on that cable, things touching the computer only each other
local function sameNet(a, b) return isSide(a) == isSide(b) end

-- the apoth app's tables: only known here so that they don't show up as chests
local TABLES = { { "apoth_enchanting_table" }, { "apoth_reforging_table" }, { "apoth_augmenting_table" }, { "apoth_gem_cutting_table" }, { nil, "salvaging_table" } }
local SORTS = { "count", "name", "mod" }
local STAGE = 12                  -- buffer slots 1-12 are the Salvage row of the apoth app, 13-27 are for moving things

local function findType(ptype, match)
  local other
  for _, n in ipairs(peripheral.getNames()) do
    local hit = ptype and peripheral.hasType(n, ptype)
    if match and not hit then
      hit = n:find(match, 1, true) ~= nil
      for _, t in ipairs({ peripheral.getType(n) }) do if t:find(match, 1, true) then hit = true end end
    end
    if hit then
      if TN == nil or sameNet(n, TN) then return n end
      other = other or n
    end
  end
  return nil, other
end

local function scan()
  if not (TN and peripheral.hasType(TN, "menu_terminal")) then
    TN = nil
    S.tab = {}
    TN = findType("menu_terminal")
    T = TN and peripheral.wrap(TN)
  end
  if not T then return false end
  local n, far = findType("rs_bridge")
  P.rsName, P.rsFar = n, far
  P.rs = (n or far) and peripheral.wrap(n or far) or nil
  P.meName, P.meFar = findType("me_bridge")
  P.me = P.meName and peripheral.wrap(P.meName) or nil
  -- cc_menus 1.2.0 reads AE2 by itself like RS. With an older one the grids are filled from here.
  P.meLink = false
  if P.meName and T.sourceType then
    local ok, kind = pcall(T.sourceType, P.meName)
    P.meLink = ok and kind == "me"
  end
  -- both, and a jar that can use them as one: "rs_bridge_0+me_bridge_0", the first one gets new items
  P.src = nil
  if P.rsName and P.meName and T.extractFrom then
    local src = S.home == "me" and P.meName .. "+" .. P.rsName or P.rsName .. "+" .. P.meName
    local ok, kind = pcall(T.sourceType, src)
    if ok and kind == "merged" then P.src = src end
  end
  if P.src then S.sys = "all"
  elseif S.want and P[S.want .. "Name"] then S.sys = S.want
  else S.sys = (P.meName and not P.rsName) and "me" or "rs" end
  P.tables = {}
  for i, m in ipairs(TABLES) do P.tables[i] = findType(m[1], m[2]) end
  return true
end

local function bridge() return P[S.sys] end                  -- nil when both are used as one
local function order() if S.sys ~= "all" then return { S.sys } end return S.home == "me" and { "me", "rs" } or { "rs", "me" } end
-- name of the storage for the mod: both, or the one a player looks at (view = "rs" / "me")
local function srcOf(view)
  if S.sys == "all" then return view and P[view .. "Name"] or P.src end
  return P[S.sys .. "Name"]
end
local function fed() return S.sys == "me" and not P.meLink end   -- the shown storage is AE2 and the mod can't read it
local function both() return P.rsName ~= nil and P.meName ~= nil end

-- everything stored: { { name=, count=, nbt=, components=, by = { rs=, me= } }... }, nil if nothing could be read.
-- A chest that both systems reach is in both lists, the mod says how many that makes too many.
local function readItems()
  if S.sys ~= "all" then
    local br = bridge()
    if not br then return nil end
    local ok, l = pcall(br.getItems)
    return ok and type(l) == "table" and l or nil
  end
  local out, idx, any = {}, {}, false
  for _, sys in ipairs(order()) do
    local ok, l = pcall(P[sys].getItems)
    if ok and type(l) == "table" then
      any = true
      for _, it in pairs(l) do
        local k = it.name .. "|" .. (it.nbt or "")
        local e, n = idx[k], it.count or 0
        if e then
          e.count = e.count + n
          e.isCraftable = e.isCraftable or it.isCraftable
        else e = it; e.count = n; e.by = {}; idx[k] = e; out[#out + 1] = e end
        e.by[sys] = (e.by[sys] or 0) + n
      end
    end
  end
  if not any then return nil end
  local ok, twice = pcall(T.sharedItems, P.src)
  for _, d in pairs(ok and type(twice) == "table" and twice or {}) do
    local e = idx[d.name .. "|" .. (d.nbtHash or "")]
    if e then e.count = math.max(1, e.count - d.count) end
  end
  return out
end
local function readCraftable()       -- { item... } with .sys = the system that has the pattern
  local out, seen = {}, {}
  for _, sys in ipairs(order()) do
    local ok, l = false, nil
    if P[sys] then ok, l = pcall(P[sys].getCraftableItems) end
    for _, it in pairs(ok and type(l) == "table" and l or {}) do
      local k = tostring(it.name) .. "|" .. (it.nbt or "")
      if not seen[k] then seen[k] = true; it.sys = sys; out[#out + 1] = it end
    end
  end
  return out
end

-- the Inventory Manager holding this player's memory card, a bridge (of the shown storage) it can reach, whether it reaches the
-- terminal, and with both systems used as one all bridges it reaches
local function managerOf(player)
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "inventory_manager") then
      local ok, _, owner = pcall(peripheral.call, n, "getOwner")
      if ok and owner == player then
        local br, all
        for _, sys in ipairs(order()) do
          for _, b in ipairs(peripheral.getNames()) do
            if peripheral.hasType(b, sys .. "_bridge") and sameNet(b, n) then
              all = all or {}
              all[#all + 1] = b
              if S.sys ~= "all" or not br then br = b end
            end
          end
        end
        return peripheral.wrap(n), br, sameNet(n, TN), all
      end
    end
  end
end

---------------------------------------------------------------- text helpers
local function clean(s) return (tostring(s or ""):gsub("\194?\167.", ""):gsub("^%[(.*)%]$", "%1")) end
local function pretty(id) return (tostring(id):gsub("^.*:", ""):gsub("_", " "):gsub("^%l", string.upper)) end
local function nameOf(it) return it and clean(it.displayName or pretty(it.name)) or "?" end
-- 6 px per character is exact on the wall and never too little in game
local function fit(s, px)
  local n = math.max(1, math.floor(px / 6))
  s = tostring(s or "")
  if #s <= n then return s end
  return s:sub(1, math.max(1, n - 2)) .. ".."
end
local function wrap(s, px, max)
  local n, out, cur = math.max(1, math.floor(px / 6)), {}, ""
  for word in tostring(s or ""):gmatch("%S+") do
    if #word > n then word = word:sub(1, n) end
    if #cur == 0 then cur = word
    elseif #cur + 1 + #word <= n then cur = cur .. " " .. word
    else out[#out + 1] = cur; cur = word end
  end
  if #cur > 0 then out[#out + 1] = cur end
  if max and #out > max then
    for i = #out, max + 1, -1 do out[i] = nil end
    out[max] = out[max]:sub(1, math.max(1, n - 2)) .. ".."
  end
  return out
end
local function short(n)
  n = math.floor(n or 0)
  if n < 1000 then return tostring(n) end
  if n < 1e4 then return (string.format("%.1fk", math.floor(n / 100) / 10):gsub("%.0k", "k")) end
  if n < 1e6 then return math.floor(n / 1000) .. "k" end
  if n < 1e7 then return (string.format("%.1fM", math.floor(n / 1e5) / 10):gsub("%.0M", "M")) end
  return math.floor(n / 1e6) .. "M"
end
local function commas(n)
  local s = string.format("%d", math.floor(n or 0))
  while true do
    local k; s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
    if k == 0 then return s end
  end
end

-- setItems of cc_menus before 1.4.1 makes an item plain (no affixes, no rarity) if there is a list anywhere in its data, and
-- the name of affixed gear has one. For such a jar: the finished name instead, and parts with a list left out (socketed gems).
local D = {}
function D.list(v)
  if type(v) ~= "table" then return false end
  if v[1] ~= nil then return true end
  for _, x in pairs(v) do if D.list(x) then return true end end
  return false
end
function D.comps(it)                 -- the item's components as setItems can read them
  local c = it.components
  if type(c) ~= "table" or T.keepsItemData then return c end
  local o = {}
  for k, v in pairs(c) do
    if not (D.list(v) or type(v) == "table" and next(v) == nil and (k == "minecraft:lore" or k == "apotheosis:socketed_gems")) then o[k] = v end
  end
  if c["apotheosis:affix_name"] ~= nil then
    o["apotheosis:affix_name"] = nil
    if it.displayName and not c["minecraft:custom_name"] then
      o["minecraft:item_name"] = '"' .. clean(it.displayName):gsub('[%c"\\]', function(ch) return string.format("\\u%04x", ch:byte()) end) .. '"'
    end
  end
  if c["apotheosis:socketed_gems"] ~= nil and o["apotheosis:socketed_gems"] == nil then o["apotheosis:sockets"] = nil end   -- not "empty socket"
  return o
end

local C = { text = 0xE6E6E6, dim = 0xA0A0A0, good = 0x7FCC19, warn = 0xF2B233, bad = 0xFF6B6B, gold = 0xFFD75E, blue = 0x99B2F2 }

---------------------------------------------------------------- layout (every widget stays inside the 256 px panel)
local L, W, G = nil, {}, {}       -- layout, widgets by id, geometry
local dirty = false

local function build(rows)
  local old = W
  local me = S.sys == "me"
  local lua = fed()                          -- true: the grids have no source and are filled from here
  local src = not lua and srcOf() or nil
  local all, middle = S.sys == "all", T.locate and "middle" or nil
  local gy = 20                   -- top of the page area
  local iy = gy + 18 * rows + 3   -- top of the inventory
  local sx, sw = 171, 81          -- column right of the inventory
  G = { rows = rows, gy = gy, iy = iy, sx = sx, sw = sw, bottom = gy + 18 * rows }
  L = { title = "Storage", showTitle = false, theme = "dark", width = 256, height = iy + 79 }
  W = {}
  local function add(w) L[#L + 1] = w; if w.id then W[w.id] = w end; return w end
  local function button(id, page, x, y, w, text, tip, vis) add { type = "button", id = id, page = page, x = x, y = y, w = w, h = 14, text = text, tooltip = tip, visible = vis } end
  local function label(id, page, x, y, w, text, color) add { type = "label", id = id, page = page, x = x, y = y, w = w, h = 10, text = text or "", color = color or C.text } end

  add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 23, color = 0x4A6FA5, tabs = {
    { item = "minecraft:chest", tooltip = "Storage" },
    { item = "minecraft:crafting_table", tooltip = "Crafting grid" },
    { item = "computercraft:turtle_normal", tooltip = "Auto craft: multi-step crafts with the turtle" },
    { item = "minecraft:diamond_chestplate", tooltip = "Armor and curios" },
    { item = "sophisticatedbackpacks:backpack", tooltip = "Your bags, and chests on the cable" } } }
  add { type = "textbox", id = "search", x = 149, y = 4, w = (all or both()) and 58 or 88, h = 14, placeholder = "Search...", jei = true, tooltip = F.TIPS }
  button("help", nil, (all or both()) and 209 or 239, 4, 13, "?", F.TIPS)

  if all then
    button("sys", 1, 225, 4, 27, "All")
    button("sys2", 2, 225, 4, 27, "All")
  elseif both() then button("sys", nil, 225, 4, 27, SYSNAME[S.sys], { "Showing " .. SYSNAME[S.sys] .. ".", "Click for " .. (me and "RS" or "AE2") .. "." }) end

  -- 1 storage
  add { type = "itemgrid", id = "store", page = 1, x = 4, y = gy, cols = 13, rows = rows, source = src, readonly = not lua and not src or nil, search = "search",
        sort = SORTS[S.sort], craftable = true, interval = 10, pick = middle }
  add { type = "itemgrid", id = "find", page = 1, x = 4, y = gy, cols = 13, rows = rows, search = "search", sort = SORTS[S.sort], craftable = true, interval = 200, visible = false }
  local function light(id, x, y, w) add { type = "rect", id = id, page = 1, x = x - 1, y = y - 1, w = w + 2, h = 16, color = 0xFFFFD75E, visible = false } end
  light("hlf", sx, iy, 44)
  button("filter", 1, sx, iy, 44, "Filter", { "Types, rarity, mod, gem purity, amount.", not F.each() and "Everybody at this terminal sees the same filter." or nil })
  button("sort1", 1, sx + 45, iy, 36, SORTS[S.sort], "Sorted by this. Click to change.")
  for i = 1, 6 do button("chip" .. i, 1, 4, gy + 1, 40, "", nil, false) end
  button("chipn", 1, 4, gy + 1, 25, "", "Show all filters", false)
  button("chipc", 1, 212, gy + 1, 40, "Clear", "Shows everything again", false)
  local fx = 133
  for _, s in ipairs(F.SECS) do button("fs_" .. s[1], 1, fx, gy, s[3], s[2], nil, false); fx = fx + s[3] + 1 end
  for i = 1, 10 do
    local x, y = 133 + (i - 1) % 2 * 60, gy + 15 + math.floor((i - 1) / 2) * 15
    light("hl" .. i, x, y, 59)
    button("f" .. i, 1, x, y, 59, "", nil, false)
  end
  for i, t in ipairs(F.HELP) do label("fh" .. i, 1, 133, gy + 7 + i * 9, 119, t, i == 1 and C.gold or C.text); W["fh" .. i].visible = false end
  button("dump", 1, sx, iy + 16, sw, "Store all", { "Puts your inventory into storage.", "Keeps your hotbar and backpacks." })
  add { type = "bar", id = "used", page = 1, x = sx, y = iy + 34, w = middle and 43 or sw, h = 12, value = 0, color = 0x3E7BD6, text = "" }
  if middle then                   -- where things are: drives, disks, chests (F.where)
    button("where", 1, sx + 45, iy + 33, 36, "Where", { "Shows the drive and disk an item is in", "and how full your disks are.", "Faster: middle-click an item." })
    add { type = "icon", id = "wicon", page = 1, x = 134, y = gy + 1, item = "minecraft:air", frame = true, visible = false }
    label("wname", 1, 153, gy, 99, "", C.gold)
    label("wsum", 1, 153, gy + 10, 99, "", C.text)
    G.wl = math.floor((18 * rows - 36) / 10)
    for i = 1, G.wl do
      label("wl" .. i, 1, 133, gy + 11 + i * 10, 86, "", C.text)
      label("wr" .. i, 1, 219, gy + 11 + i * 10, 33, "", C.text)
      W["wr" .. i].align = "right"
      W["wl" .. i].visible, W["wr" .. i].visible = false, false
    end
    button("wall", 1, 133, gy + 18 * rows - 14, 59, "All disks", "Every disk, the fullest first", false)
    button("wmore", 1, 193, gy + 18 * rows - 14, 59, "", "Next page", false)
    W.wname.visible, W.wsum.visible = false, false
  end

  -- 2 crafting grid
  add { type = "itemgrid", id = "cstore", page = 2, x = 4, y = gy, cols = 6, rows = rows, source = src, readonly = not lua and not src or nil, search = "search",
        sort = SORTS[S.sort], craftable = true, interval = 200, pick = middle }
  add { type = "crafting", id = "craft", page = 2, x = 137, y = gy, source = src }
  label("chelp1", 2, 137, gy + 58, 114, "JEI's + fills this", C.dim)
  label("chelp2", 2, 137, gy + 68, 114, lua and "from you. Take what" or "from you, then from", C.dim)
  label("chelp3", 2, 137, gy + 78, 114, lua and "AE2 has first" or "storage", C.dim)
  button("sort2", 2, sx, iy, sw, "Sort: " .. SORTS[S.sort])
  button("goauto", 2, sx, iy + 16, sw, "Auto craft", "Things that need several crafts")

  -- 3 auto craft
  add { type = "itemgrid", id = "auto", page = 3, x = 4, y = gy, cols = 6, rows = rows, search = "search", sort = "name",
        readonly = true, shiftTarget = false, interval = 200, emptyText = "Loading..." }
  add { type = "icon", id = "aicon", page = 3, x = 134, y = gy + 1, item = "minecraft:air", frame = true, visible = false }
  label("aname1", 3, 156, gy, 96, "Pick something", C.gold)
  label("aname2", 3, 156, gy + 10, 96, "on the left", C.gold)
  label("ainfo", 3, 133, gy + 22, 119, "", C.dim)
  for i = 1, 12 do
    local x, y = 134 + ((i - 1) % 6) * 19, gy + 34 + math.floor((i - 1) / 6) * 19
    add { type = "rect", id = "um" .. i, page = 3, x = x - 2, y = y - 2, w = 20, h = 20, color = 0xFFCC4C4C, visible = false }
    add { type = "icon", id = "u" .. i, page = 3, x = x, y = y, item = "minecraft:air", frame = true, visible = false }
  end
  label("amiss", 3, 133, gy + 72, 119, "", C.bad)
  label("asteps", 3, 133, gy + 81, 119, "", C.dim)
  add { type = "textbox", id = "qty", page = 3, x = sx, y = iy, w = 39, h = 14, text = "1", maxLength = 5, tooltip = "How many (press Enter)" }
  button("stack", 3, sx + 42, iy, 39, "x64")
  button("cmake", 3, sx, iy + 17, sw, "Craft", "Result goes into storage")
  button("ctake", 3, sx, iy + 33, sw, "Craft + take", "Result goes to you")

  -- 4 armor and curios
  add { type = "slots", id = "armor", page = 4, source = "armor", x = 4, y = gy }
  add { type = "slots", id = "off", page = 4, source = "offhand", x = 4, y = gy + 72 }
  add { type = "itemgrid", id = "curios", page = 4, x = 26, y = gy, cols = 6, rows = 5, sort = "name", scrollbar = false,
        shiftTarget = false, interval = 200, emptyText = "No curios" }
  label("gname", 4, 140, gy, 112, "", C.gold)
  for i = 1, 7 do label("g" .. i, 4, 140, gy + 2 + i * 10, 112, "", C.dim) end
  for i, t in ipairs { "Click a curio", "to take it", "off. Click", "holding one", "to put it on." } do
    label(nil, 4, sx, iy + (i - 1) * 10, sw, t, C.dim)
  end

  -- 5 bags and chests
  G.bags = math.floor((18 * rows + 2) / 16)
  for i = 1, G.bags do button("bag" .. i, 5, 4, gy + (i - 1) * 16, 84, "", nil, false) end
  local py = gy + (G.bags - 1) * 16
  button("bprev", 5, 4, py, 22, "<", nil, false)
  label("bpage", 5, 28, py + 3, 36, "", C.dim)
  W.bpage.align, W.bpage.visible = "center", false
  button("bnext", 5, 66, py, 22, ">", nil, false)
  add { type = "itemgrid", id = "bag", page = 5, x = 92, y = gy, cols = 8, rows = rows, search = "search", sort = SORTS[S.sort], interval = 200, readonly = true, emptyText = "Loading..." }
  add { type = "itemgrid", id = "chest", page = 5, x = 92, y = gy, cols = 8, rows = rows, search = "search", sort = SORTS[S.sort], interval = 200, visible = false, emptyText = "Empty" }
  button("bempty", 5, sx, iy, 39, "Empty", { "Puts everything in it into storage.", "Asks once more before it does." })
  button("bfill", 5, sx + 42, iy, 39, "Fill", { "Puts your inventory into it.", "Keeps your hotbar and backpacks." })
  button("bname", 5, sx, iy + 16, sw, "Name chest", { "Type a name in the search box,", "then click this." })
  add { type = "bar", id = "bused", page = 5, x = sx, y = iy + 34, w = sw, h = 12, value = 0, color = 0x3E7BD6, text = "" }

  -- always there
  add { type = "slots", id = "inv", source = "player", x = 4, y = iy }
  label("msg", nil, sx, iy + 56, sw, "")
  W.msg.h = 20
  -- same counters as before, or open screens would jump back to the first tab
  for _, id in ipairs { "tab", "qty", "search" } do if old[id] then W[id]._rev = old[id]._rev end end
end

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
-- set(id, {field = value}) ; use NIL to remove a field. Nothing is sent until flush().
local NIL = {}
local function set(id, props)
  local w = W[id]
  if not w then return end
  for k, v in pairs(props) do
    if v == NIL then v = nil end
    if not same(w[k], v) then w[k] = v; dirty = true end
  end
end
local function flush()
  if dirty and T then dirty = false; T.setLayout(L); F.send() end
end
-- text boxes and tabs keep what each player typed; pushing a value needs update() (it counts _rev)
local function force(id, key, value)
  flush()
  T.update(id, { [key] = value })
  W[id][key] = value
  W[id]._rev = (W[id]._rev or 0) + 1
  if id == "tab" then set("tab", { selected = NIL }) end   -- only move who is looking now, not everyone who opens it later
end

local function say(text, color)
  text = clean(text)
  set("msg", { text = table.concat(wrap(text, G.sw, 2), "\n"), color = color or C.good, tooltip = text ~= "" and wrap(text, 240) or NIL })
  S.msgAt = os.clock()
  if text ~= "" then print(text) end
end

---------------------------------------------------------------- worker queues (peripheral calls eat events, so input only queues)
local queues = { main = {}, craft = {} }
local function push(q, key, fn)
  local list = queues[q]
  if key then for i = 1, #list do if list[i].key == key then list[i].fn = fn; return end end end
  list[#list + 1] = { key = key, fn = fn }
  os.queueEvent("storage_job")
end
local function worker(q)
  local list = queues[q]
  while true do
    while #list > 0 do
      local j = table.remove(list, 1)
      local ok, err = true, nil
      if T or j.key == "scan" then ok, err = pcall(j.fn) end
      if not ok then
        if tostring(err):find("Terminated", 1, true) then error(err, 0) end
        printError(tostring(err))
        say(tostring(err):gsub("^.-:%d+: ", ""), C.bad)
      end
      local ok2, err2 = pcall(flush)
      if not ok2 then printError(tostring(err2)) end
    end
    os.pullEvent("storage_job")
  end
end

local function viewersOn(tab)
  local n, last = 0, nil
  for who, t in pairs(S.tab) do if not tab or t == tab then n = n + 1; last = who end end
  return n, last
end

---------------------------------------------------------------- moving things through the terminal's buffer
local function freeSlot(from, to)
  local l = T.list()
  for i = from, to do if not l[i] then return i end end
end
-- When the mod can't read AE2, the ME Bridge moves things in and out of the terminal's buffer.
-- Both return how many really moved, and what does not move stays where it was.
local function meOut(item, n, slot)
  local m, err = P.me.exportItem(TN, { name = item.name, nbtHash = item.nbtHash or "", count = n, toSlot = slot })
  return tonumber(m) or 0, err
end
local function meIn(filter)
  local m, err = P.me.importItem(TN, filter)
  return tonumber(m) or 0, err
end
local function take(item, n, slot, src)   -- storage -> buffer slot. src: only with both as one
  if S.sys == "all" then return T.extractFrom(src or P.src, item, n, slot) end
  if fed() then return (meOut(item, n, slot)) end
  return T.gridExtract("store", item, n, slot)
end
local function back(slot, src)      -- buffer slot -> storage
  local l = T.list()[slot]
  if not l then return 0 end
  if S.sys == "all" then
    local ok, m = pcall(T.insertInto, src or P.src, slot, 64)
    m = ok and tonumber(m) or 0
    if m < l.count then B.keep() end  -- both full or off: sweep() keeps trying
    return m
  end
  if S.sys ~= "me" then return T.gridInsert("store", slot, 64) end
  local ok, m
  if fed() then ok, m = pcall(meIn, { fromSlot = slot, count = 64 })
  else ok, m = pcall(T.gridInsert, "store", slot, 64) end
  m = ok and m or 0
  if m < l.count then S.stray = true end   -- AE2 full or off: sweep() keeps trying
  return m
end
-- storage -> player. item = {name=, nbtHash=}
local function give(item, n, player)
  local total = 0
  while n > 0 do
    local b = freeSlot(20, 27)
    if not b then break end
    local got = take(item, math.min(n, 64), b)
    if got <= 0 then break end
    local ok, g = pcall(T.givePlayer, player, b, got)
    g = ok and g or 0
    total = total + g; n = n - got
    if g < got then back(b); break end
  end
  return total
end

---------------------------------------------------------------- AE2: list, clicks, drops
-- The list comes from the ME Bridge every few seconds. Moves made here change the counts at once.
local ME = { list = {}, idx = {}, craft = {}, rev = 0, sent = {}, at = -99, craftAt = -99 }
local function meKey(name, hash) return name .. "|" .. (hash or "") end

local function meFeed()             -- give the list to the grids someone looks at
  if not fed() then return end
  for page, id in ipairs { "store", "cstore" } do
    if viewersOn(page) > 0 and ME.sent[id] ~= ME.rev then
      flush()
      T.setItems(id, ME.list)
      ME.sent[id] = ME.rev
    end
  end
end

-- both as one: is each of them on. One that is off is left out by the mod, the other keeps working.
local function health()
  if S.sys ~= "all" then return end    -- asked for before a bridge went away
  ME.at = os.clock()
  local off, names = {}, {}
  for _, sys in ipairs { "rs", "me" } do
    local ok, on = pcall(P[sys].isOnline)
    if not (ok and on) then off[sys] = true; names[#names + 1] = SYSNAME[sys] end
  end
  local key = table.concat(names, "+")
  if key == (S.offKey or "") then return end
  S.offKey, S.off = key, off
  if #names == 2 then say("RS and AE2 have no power", C.bad)
  elseif #names == 1 then say(names[1] .. " is offline, the other one works", C.bad)
  else say("") end
  S.stock = nil
  F.soon(); F.paint()
end

local function meLoad()
  if S.sys == "all" then return health() end
  if S.sys ~= "me" or not P.me then return end
  ME.at = os.clock()
  if P.meLink then                   -- the mod keeps the grids up to date: only tell when AE2 is off
    local ok, on = pcall(P.me.isOnline)
    ME.off = not (ok and on)
    local why = { emptyText = ME.off and "AE2 is offline" or NIL }
    set("store", why); set("cstore", why)
    if ME.off and not S.meOffSaid then S.meOffSaid = true; say("ME Bridge has no power or channel", C.bad)
    elseif S.meOffSaid and not ME.off then S.meOffSaid = nil; say("") end
    return
  end
  local ok, l, err = pcall(P.me.getItems)
  local ok2, on = pcall(P.me.isOnline)
  if not ok or type(l) ~= "table" or not ok2 or not on then
    ME.off = true
    ME.list, ME.idx, ME.sig, ME.rev = {}, {}, nil, ME.rev + 1
    local why = { emptyText = "AE2 is offline" }
    set("store", why); set("cstore", why)
    if not S.meOffSaid then S.meOffSaid = true; say("ME Bridge has no power or channel", C.bad) end
    return meFeed()
  end
  ME.off = false
  if S.meOffSaid then S.meOffSaid = nil; say("") end
  if os.clock() - ME.craftAt > 30 then
    local ok3, c = pcall(P.me.getCraftableItems)
    if ok3 and type(c) == "table" then
      ME.craft, ME.craftAt = {}, os.clock()
      for _, it in pairs(c) do ME.craft[#ME.craft + 1] = { name = it.name, nbt = it.nbt, components = it.components, maxStackSize = it.maxStackSize } end
    end
  end
  local list, idx, sig = {}, {}, {}
  local function add(it, count, craft)
    local k = meKey(it.name, it.nbt)
    local e = idx[k]
    if e then e.isCraftable = e.isCraftable or craft; return end
    e = { name = it.name, count = count, nbt = it.nbt, components = it.components, isCraftable = craft, max = it.maxStackSize }
    idx[k] = e; list[#list + 1] = e
  end
  for _, it in pairs(l) do add(it, it.count or 0, it.isCraftable and true or false) end
  for _, it in pairs(ME.craft) do add(it, 0, true) end    -- its count is what is stored, already counted above
  for i, e in ipairs(list) do sig[i] = e.name .. "|" .. tostring(e.nbt) .. "|" .. e.count .. (e.isCraftable and "c" or "") end
  table.sort(sig)
  sig = table.concat(sig, "\n")
  if sig ~= ME.sig then ME.list, ME.idx, ME.sig, ME.rev = list, idx, sig, ME.rev + 1 end
  set("store", { emptyText = NIL }); set("cstore", { emptyText = NIL })
  meFeed()
end
local function meEvery() return math.max(2, math.min(10, #ME.list / 400)) end   -- big systems are read less often

local function meCount(it, d)       -- show a move right away
  local k = meKey(it.name, it.nbt or it.nbtHash)
  local e = ME.idx[k]
  if not e then
    if d <= 0 then return end
    e = { name = it.name, count = 0, nbt = it.nbt or it.nbtHash, components = it.components }
    ME.idx[k] = e; ME.list[#ME.list + 1] = e
  end
  e.count = math.max(0, e.count + d)
  ME.rev, ME.sig = ME.rev + 1, nil
end

-- the stored item a click means. Item data can come back slightly different, so a missing hash is not the end.
local function meFind(it)
  local e = ME.idx[meKey(it.name, it.nbtHash)]
  if e and e.count > 0 then return e end
  local hits, exact = {}, nil
  for _, x in ipairs(ME.list) do
    if x.name == it.name and x.count > 0 then
      hits[#hits + 1] = x
      if same(x.components or {}, it.components or {}) then exact = x end
    end
  end
  return exact or (#hits == 1 and hits[1]) or nil
end

local function meTake(player, it, button, shift)
  if not fed() then return end
  local e = meFind(it)
  if not e then meLoad(); return say("That one is gone", C.warn) end
  local b = freeSlot(13, 19)
  if not b then S.stray = true; return say("The terminal's buffer is full", C.warn) end
  local max = math.min(64, e.max or 64)
  local n = button == "right" and math.max(1, math.floor((math.min(max, e.count) + 1) / 2)) or max
  local ok, got, err = pcall(meOut, { name = e.name, nbtHash = e.nbt }, n, b)
  if not ok then err, got = got, 0 end
  if got <= 0 then
    meLoad()
    if not ME.off then say(err and ("AE2: " .. tostring(err)) or "That one is gone", C.warn) end
    return
  end
  local ok2, g = pcall(shift and T.givePlayer or T.giveCursor, player, b, got)
  g = ok2 and tonumber(g) or 0
  if g < got then
    -- no room, or the menu was closed: into storage again, else to the player, else sweep() has it
    local r = back(b)
    if g + r < got then
      local ok3, g2 = pcall(T.givePlayer, player, b, got - g - r)
      g = g + (ok3 and tonumber(g2) or 0)
    end
    got = got - r
    if shift and g == 0 then say("No room in your inventory", C.warn) end
  end
  meCount(e, -got)
  meFeed()
end

-- things dropped on the grid wait in the buffer (S.ins, filled by the event loop)
local function storeDrops()
  local bags
  while #S.ins > 0 do
    S.stray = true                     -- a drop can merge with the Salvage row and push some of it into a moving slot
    local j = table.remove(S.ins, 1)
    local left, err = j.count, nil
    if j.bag then
      B.put(j)
      left, bags = 0, true
    elseif fed() then
      local hash = j.item.nbtHash or ""
      local ok, m, e = pcall(meIn, { name = j.item.name, fromSlot = j.slot, count = left })
      if ok then left, err = left - m, e else err = m end
      if ok and left > 0 then          -- a stack can be split over two buffer slots
        ok, m = pcall(meIn, { name = j.item.name, nbtHash = hash, count = left })
        if ok then left = left - m end
      end
      if left < j.count then meCount(j.item, j.count - left) end
    else
      local ok, m
      if S.sys == "all" then
        local view = F.of(j.player).view
        ok, m = pcall(T.insertInto, srcOf(view), j.slot, left)
        if not ok or (tonumber(m) or 0) < left then err = view and S.off and S.off[view] end
      else ok, m = pcall(T.gridInsert, "store", j.slot, left) end
      if ok then left = left - (tonumber(m) or 0) end
    end
    if left > 0 then
      local ok, g = pcall(T.givePlayer, j.player, j.slot, left)
      left = left - (ok and tonumber(g) or 0)
      if left > 0 then S.kept[j.slot] = j.item.name; B.keep(); say(left .. " kept in the terminal's buffer", C.bad)
      else
        local name = SYSNAME[S.sys == "all" and F.of(j.player).view or S.sys]
        say(err and (name .. " is offline") or ("No room in " .. name), C.bad)
      end
    end
  end
  if bags and viewersOn(5) > 0 then B.draw(); B.show() end
  F.soon()
  meFeed()
end

-- anything a failed move left in the moving slots goes into storage once it can
local function sweep()
  local rs = S.sys ~= "me"
  if rs and not (B.stray and srcOf()) or not rs and ME.off then return end
  local l = T.list()
  if #S.ins > 0 or S.wearing > 0 or S.hold > 0 then return end
  S.stray, B.stray = false, false
  local any
  local kept = S.kept
  S.kept = {}
  for s = 1, 27 do                   -- the first ones only if a drop got stuck there
    if l[s] and (s > STAGE or kept[s] == l[s].name) then
      local ok, m
      if rs then ok, m = pcall(back, s) else ok, m = pcall(meIn, { fromSlot = s, count = l[s].count }) end
      if ok and m > 0 then any = true end
      if not ok or m < l[s].count then B.keep(); if s <= STAGE then S.kept[s] = l[s].name end end
    end
  end
  if any then meLoad() end
end

---------------------------------------------------------------- 1 storage
local function fullness(used, max) local f = math.min(1, used / max); return f, f > 0.95 and 0xCC4C4C or f > 0.8 and 0xF2B233 or 0x3E7BD6 end
local function refreshUsed()
  if S.sys == "all" then             -- RS counts items, AE2 bytes: the bar is the fuller one, the tooltip has both
    local top, name, tip = nil, nil, {}
    for _, sys in ipairs { "rs", "me" } do
      local ok, used = pcall(P[sys].getUsedItemStorage)
      local ok2, max = pcall(P[sys].getMaxItemStorage)
      used, max = ok and tonumber(used), ok2 and tonumber(max)
      if S.off and S.off[sys] then tip[#tip + 1] = SYSNAME[sys] .. ": offline"
      elseif used and max and max > 0 then
        local f = fullness(used, max)
        tip[#tip + 1] = SYSNAME[sys] .. ": " .. math.floor(f * 100 + 0.5) .. "% full, " .. commas(used) .. " of " .. commas(max) .. (sys == "me" and " bytes" or " items")
        if not top or f > top then top, name = f, SYSNAME[sys] end
      end
    end
    local _, color = fullness(top or 0, 1)
    return set("used", { value = math.floor((top or 0) * 100 + 0.5) / 100, text = top and fit(name .. " " .. math.floor(top * 100 + 0.5) .. "%", 48) or "", color = color, tooltip = #tip > 0 and tip or NIL })
  end
  local br = bridge()
  if not br then return end
  local ok, used = pcall(br.getUsedItemStorage)
  local ok2, max = pcall(br.getMaxItemStorage)
  used, max = ok and tonumber(used), ok2 and tonumber(max)
  if not used or not max or max <= 0 then return end
  local f = math.min(1, used / max)
  set("used", { value = math.floor(f * 100 + 0.5) / 100, text = math.floor(f * 100 + 0.5) .. (T.locate and "%" or "% full"),
    color = f > 0.95 and 0xCC4C4C or f > 0.8 and 0xF2B233 or 0x3E7BD6,
    tooltip = S.sys == "me" and { commas(used) .. " of " .. commas(max) .. " bytes used", "(item cells)" }
      or { commas(used) .. " items stored", "Room for " .. commas(math.max(0, max - used)) .. " more" } })
end

local function isBag(name)
  return name:find("backpack", 1, true) or name:find("shulker_box", 1, true) or name:find("quiver", 1, true) or name:find("storage_disk", 1, true)
end
local function storeAll(player)
  if T.storeInventory then            -- cc_menus 1.6.0 does it by itself, without an Inventory Manager
    local src = srcOf(S.sys == "all" and F.of(player).view or nil)
    if not src then return say("No RS or ME Bridge found", C.bad) end
    local r = T.storeInventory(src, player, { "backpack", "shulker_box", "quiver", "storage_disk" })
    meLoad(); refreshUsed(); F.soon()
    if r.left > 0 then return say("Stored " .. r.moved .. ", " .. r.left .. " stacks left", C.warn) end
    return say(r.moved > 0 and ("Stored " .. r.moved .. " items") or "Nothing to store", r.moved > 0 and C.good or C.warn)
  end
  local im, br = managerOf(player)
  if not im then return say("No Inventory Manager with your memory card", C.warn) end
  if not br then return say("Your Inventory Manager can't reach the " .. (S.sys == "me" and "ME" or "RS") .. " Bridge", C.warn) end
  local total = 0
  for slot, it in pairs(im.list()) do
    if slot > 9 and slot <= 36 and not isBag(it.name) then total = total + (tonumber((im.exportItem(br, { fromSlot = slot }))) or 0) end
  end
  T.refresh()
  meLoad()
  refreshUsed()
  F.soon()
  say(total > 0 and ("Stored " .. total .. " items") or "Nothing to store", total > 0 and C.good or C.warn)
end

---------------------------------------------------------------- 1 storage: filters
-- What the player's screen can check by itself (tags, mod) goes into the grid's `filter`: instant, no server work.
-- Everything else (rarity, enchants...) needs the item data: the list is read here and shown in the `find` grid,
-- which sits where the storage grid was. The search box works on top of both.
-- F.st[who] = the filters of a player. Jars before cc_menus 1.4.0 can only show everybody the same: F.st["*"].
F.KINDS = {
  { id = "gear",  text = "Gear",      tip = "Tools, weapons, armor: all that wears out", test = function(it) return it.rarity ~= nil or it.dur end },
  { id = "affix", text = "Affixed",   tip = "Apotheosis gear with a rarity", own = true, test = function(it) return it.rarity ~= nil end },
  { id = "ench",  text = "Enchanted", tip = "Enchanted gear and books", own = true, test = function(it) return it.ench end },
  { id = "mat",   text = "Materials", tip = "Ingots, ores, dusts, nuggets, plates, blocks...",
    q = "$c:ingots|$c:ores|$c:raw_materials|$c:gems|$c:dusts|$c:nuggets|$c:plates|$c:storage_blocks" },
  { id = "gem",   text = "Gems",      tip = "Apotheosis gems", test = function(it) return it.gem end },
  { id = "food",  text = "Food",      tip = "Everything you can eat", test = function(it) return it.food end },
  { id = "tool",  text = "Tools",     tip = "Tools and weapons", q = "$c:tools|$minecraft:pickaxes|$minecraft:axes|$minecraft:shovels|$minecraft:hoes|$minecraft:swords" },
  { id = "armor", text = "Armor",     tip = "Things to wear", q = "$c:armors|$minecraft:head_armor|$minecraft:chest_armor|$minecraft:leg_armor|$minecraft:foot_armor" },
  { id = "craft", text = "Craftable", tip = "What storage has a pattern for", own = true, test = function(it) return it.isCraftable end },
}
F.RAR = { "common", "uncommon", "rare", "epic", "mythic", "ancient" }
F.PUR = { "cracked", "chipped", "flawed", "normal", "flawless", "perfect" }
F.MIN = { { 64, "64+" }, { 1000, "1000+" }, { 10000, "10000+" } }
F.SECS = { { "type", "Type", 27 }, { "rar", "Rarity", 39 }, { "mod", "Mod", 21 }, { "more", "More", 29 } }
F.TIPS = {
  "Words you type look in the name.",
  "#sharpness  in the tooltip: enchants, affixes, stats",
  "$ingots  item tag",
  "@mekanism  mod",
  "-iron  leaves it out, also -@create or -$ores",
  "gold|iron  one or the other",
  "Words with a space need a sign each: #fire #aspect",
  "!epic  rarity, or purity of gems: !perfect",
  "!epic|mythic  one or the other, -!common  leaves it out",
}
F.HELP = { "In the search box:", "#sharpness tooltip", "$ingots    tag", "@mekanism  mod", "-iron      without", "gold|iron  either", "#fire #aspect  both", "!epic      rarity" }

function F.each() return T ~= nil and T.setLayoutFor ~= nil end
function F.key(who) return F.each() and who or "*" end
function F.of(who)
  local k = F.key(who)
  local st = F.st[k]
  if not st then
    local used, n = {}, 1
    for _, x in pairs(F.st) do used[x.grid] = true end
    while used["find" .. n] do n = n + 1 end
    st = { sec = "type", on = {}, rar = {}, pur = {}, min = 0, page = 1, chips = {}, grid = k == "*" and "find" or "find" .. n }
    F.st[k] = st
  end
  return st
end
function F.kind(id) for _, k in ipairs(F.KINDS) do if k.id == id then return k end end end

-- Typed rarity: !epic, !epic|mythic, -!common. The player's screen would look for "!epic" in the names, so while such a word
-- is in the box the grid lets go of the box (no `search`) and gets the other words through its `filter`.
-- F.text[who] = { no = {...}, yes = {...}, rest = "other words" } for players who typed one, else nil.
function F.parse(text)
  local yes, no, rest, hit = {}, {}, {}, false
  for word in tostring(text or ""):lower():gmatch("%S+") do
    local mine = false
    for alt in word:gmatch("[^|]+") do if alt:find("^%-?!") then mine = true end end
    if mine then
      hit = true
      local to = word:sub(1, 2) == "-!" and no or yes
      for alt in word:gmatch("[^|]+") do
        alt = alt:gsub("^%-?!?", "")
        if alt ~= "" then to[#to + 1] = alt end
      end
    else rest[#rest + 1] = word end
  end
  return hit and { yes = yes, no = no, rest = table.concat(rest, " ") } or nil
end
function F.typed(st)                 -- what counts for this grid. Shared grid: the last one typed by somebody on this tab
  if F.each() then
    for who, x in pairs(F.st) do if x == st then return F.text[who] end end
    return nil
  end
  local best
  for who, t in pairs(F.text) do if S.tab[who] == 1 and (not best or t.n > best.n) then best = t end end
  return best
end
function F.rare(t, it)
  local function any(l)
    for _, x in ipairs(l) do
      if it.rarity and it.rarity:sub(1, #x) == x or it.purity and it.purity:sub(1, #x) == x then return true end
    end
    return false
  end
  return (#t.yes == 0 or any(t.yes)) and not any(t.no)
end

-- does it need the item data, and the text for the grid's `filter`
function F.need(st)
  local k, t = F.kind(st.kind), F.typed(st)
  if t and #t.yes + #t.no > 0 then return true end
  return k and k.test ~= nil or next(st.on) ~= nil or next(st.rar) ~= nil or next(st.pur) ~= nil or st.min > 0
end
function F.query(st)
  local q = {}
  local k = F.kind(st.kind)
  if k and k.q then q[1] = k.q end
  if st.mod then q[#q + 1] = st.mod .. ":" end        -- the start of the item id
  local t = F.typed(st)
  if t and t.rest ~= "" then q[#q + 1] = t.rest end
  return #q > 0 and table.concat(q, " ") or nil
end
function F.pass(st, it, n)          -- n = how many of it this player sees (all, or only what RS / AE2 has)
  local k = F.kind(st.kind)
  if k and k.test and not k.test(it) then return false end
  for id in pairs(st.on) do if not F.kind(id).test(it) then return false end end
  if (next(st.rar) or next(st.pur)) and not (it.rarity and st.rar[it.rarity] or it.purity and st.pur[it.purity]) then return false end
  local t = F.typed(st)
  if t and not F.rare(t, it) then return false end
  return (n or it.count) >= st.min
end
function F.count(st, it) if st.view and it.by then return it.by[st.view] or 0 end return it.count end

local function idOf(v)               -- "apotheosis:epic" or { id = ... } -> "epic"
  if type(v) == "table" then v = v.id or v.name or v[1] end
  return v ~= nil and tostring(v):gsub("^.*:", "") or nil
end
function F.describe(it)              -- only what the filters look at
  local c, p = type(it.components) == "table" and it.components or {}, type(it.prototype) == "table" and it.prototype or {}
  local e = { name = it.name, count = it.count or 0, nbt = it.nbt, components = it.components, displayName = it.displayName, max = it.maxStackSize, isCraftable = it.isCraftable and true or false }
  e.rarity, e.purity = idOf(c["apotheosis:rarity"]), idOf(c["apotheosis:purity"])
  e.dur = (c["minecraft:max_damage"] or p["minecraft:max_damage"]) ~= nil
  e.gem = c["apotheosis:gem"] ~= nil or it.name == "apotheosis:gem"
  e.food = (c["minecraft:food"] or p["minecraft:food"]) ~= nil
  if not e.food and type(it.tags) == "table" then
    for k, v in pairs(it.tags) do if tostring(type(k) == "string" and k or v):find("c:foods", 1, true) then e.food = true end end
  end
  for _, key in ipairs { "minecraft:enchantments", "minecraft:stored_enchantments" } do
    local l = c[key]
    if type(l) == "table" then
      if type(l.levels) == "table" then l = l.levels end
      for _, v in pairs(l) do if type(v) == "number" then e.ench = true end end
    end
  end
  return e
end

function F.busy()                    -- someone looks at a list that is read here
  for k, st in pairs(F.st) do
    local seen = k == "*" and viewersOn(1) > 0 or S.tab[k] == 1
    if seen and (F.need(st) or st.open and st.sec == "mod") then return true end
  end
  return false
end
function F.every() return math.max(3, math.min(20, #F.items / 200)) end      -- big storages are read less often
function F.soon() F.at = math.min(F.at, os.clock() - F.every() + 1) end      -- something moved: read again in a second

function F.load()
  F.at = os.clock()
  local l = readItems()
  if not l or S.sys == "me" and ME.off then F.items, F.off = {}, true; return F.paint() end
  F.off = false
  local items, idx = {}, {}
  for _, it in pairs(l) do
    local e, k = F.describe(it), it.name .. "|" .. (it.nbt or "")
    e.by = it.by
    if idx[k] then idx[k].count = idx[k].count + e.count else idx[k] = e; items[#items + 1] = e end
  end
  local craft = false
  for _, st in pairs(F.st) do if st.on.craft then craft = true end end
  if craft then
    if not F.craft or os.clock() - F.craftAt > 30 then
      F.craft, F.craftAt = readCraftable(), os.clock()
    end
    for _, it in pairs(F.craft) do
      local e = idx[it.name .. "|" .. (it.nbt or "")]
      if not e then
        e = F.describe(it); e.count = 0
        idx[it.name .. "|" .. (it.nbt or "")] = e; items[#items + 1] = e
      end
      e.isCraftable = true
    end
  end
  local mods, n = {}, {}
  for _, e in ipairs(items) do
    local m = e.name:match("^([^:]+)") or "?"
    if not n[m] then n[m] = 0; mods[#mods + 1] = m end
    n[m] = n[m] + 1
  end
  table.sort(mods, function(a, b) if n[a] ~= n[b] then return n[a] > n[b] end return a < b end)
  F.items, F.mods, F.modn, F.ready = items, mods, n, true
  -- rarities other mods add
  local known, extra = {}, {}
  for _, r in ipairs(F.RAR) do known[r] = true end
  for _, e in ipairs(items) do if e.rarity and not known[e.rarity] then known[e.rarity] = true; extra[#extra + 1] = e.rarity end end
  table.sort(extra)
  F.extra = extra
  F.paint()
end

function F.feed(st)                  -- the matching items into this player's grid
  local list, sig = {}, {}
  for _, e in ipairs(F.items) do
    local n = F.count(st, e)
    if (n > 0 or e.isCraftable) and F.pass(st, e, n) then
      e.shown = e.shown or D.comps(e)
      list[#list + 1] = { name = e.name, count = n, nbt = e.nbt, components = e.shown, isCraftable = e.isCraftable }
      sig[#sig + 1] = e.name .. "|" .. tostring(e.nbt) .. "|" .. n .. (e.isCraftable and "c" or "")
    end
  end
  table.sort(sig)
  sig = table.concat(sig, "\n")
  if F.sent[st.grid] ~= sig then T.setItems(st.grid, list); F.sent[st.grid] = sig end
end

-- the active filters: { text, what a click on it removes }
function F.active(st)
  local l = {}
  if st.kind then l[#l + 1] = { F.kind(st.kind).text, function() st.kind = nil end } end
  for _, k in ipairs(F.KINDS) do if st.on[k.id] then l[#l + 1] = { k.text, function() st.on[k.id] = nil end } end end
  for _, t in ipairs { "rar", "pur" } do
    local names = {}
    for id in pairs(st[t]) do names[#names + 1] = id end
    table.sort(names)
    for _, id in ipairs(names) do l[#l + 1] = { pretty(id), function() st[t][id] = nil end } end
  end
  if st.mod then l[#l + 1] = { fit(pretty(st.mod), 72), function() st.mod = nil end } end
  for _, m in ipairs(F.MIN) do if st.min == m[1] then l[#l + 1] = { m[2], function() st.min = 0 end } end end
  return l
end
function F.clear(st) st.kind, st.mod, st.min, st.on, st.rar, st.pur = nil, nil, 0, {}, {}, {} end

-- the ten buttons of the open section: { text, on, click, tooltip }
function F.options(st)
  local o = {}
  if st.sec == "type" then
    for i, k in ipairs(F.KINDS) do
      if k.own then o[i] = { k.text, st.on[k.id], function() st.on[k.id] = not st.on[k.id] or nil end, { k.tip, "Can be added to another type." } }
      else o[i] = { k.text, st.kind == k.id, function() st.kind = st.kind ~= k.id and k.id or nil end, k.tip } end
    end
  elseif st.sec == "rar" then
    local function add(r) if #o < 9 then o[#o + 1] = { fit(pretty(r), 57), st.rar[r], function() st.rar[r] = not st.rar[r] or nil end, "Click more than one to see them all" } end end
    for _, r in ipairs(F.RAR) do add(r) end
    for _, r in ipairs(F.extra) do add(r) end
  elseif st.sec == "mod" then
    local pages = math.max(1, math.ceil(#F.mods / 8))
    if st.page > pages then st.page = 1 end
    for i = 1, 8 do
      local m = F.mods[(st.page - 1) * 8 + i]
      if m then o[i] = { fit(pretty(m), 57), st.mod == m, function() st.mod = st.mod ~= m and m or nil end, { pretty(m), F.modn[m] .. (F.modn[m] == 1 and " kind" or " kinds") .. " of items stored" } } end
    end
    if pages > 1 then o[9] = { fit("> " .. st.page .. "/" .. pages, 57), false, function() st.page = st.page % pages + 1 end, { "More mods. The ones with the most items come first.", "Faster: type @ and part of the mod's name." } } end
  elseif st.sec == "more" then
    for _, p in ipairs(F.PUR) do o[#o + 1] = { pretty(p), st.pur[p], function() st.pur[p] = not st.pur[p] or nil end, "Purity of Apotheosis gems" } end
    for _, m in ipairs(F.MIN) do o[#o + 1] = { m[2], st.min == m[1], function() st.min = st.min ~= m[1] and m[1] or 0 end, "At least this many stored" } end
  end
  if st.sec ~= "help" and st.sec ~= "where" then o[10] = { "Clear all", false, function() F.clear(st) end, "Shows everything again" } end
  return o
end

function F.draw(st, put)
  local act, need, q = F.active(st), F.need(st), F.query(st)
  local chips = #act > 0 and not st.open
  local y, rows = chips and G.gy + 18 or G.gy, chips and G.rows - 1 or G.rows
  local cols = st.open and 6 or 13
  local typed = F.typed(st) ~= nil
  local box = typed and NIL or "search"
  put("store", { visible = not need, y = y, rows = rows, cols = cols, filter = q or NIL, search = box })
  put("find", { visible = need, y = y, rows = rows, cols = cols, filter = q or NIL, search = box,
    emptyText = F.off and "Storage is offline" or not F.ready and "Loading..." or typed and "No matches" or NIL })
  local where = st.open and st.sec == "where"
  if S.sys == "all" then             -- this player's view: both, or only one of them
    local src, off = srcOf(st.view), st.view and S.off and S.off[st.view]
    local text = st.view and SYSNAME[st.view] or "All"
    local tip = { st.view and ("Showing only " .. SYSNAME[st.view] .. ".") or "Showing RS and AE2 as one storage.",
      "Click for " .. (st.view == nil and "only RS" or st.view == "rs" and "only AE2" or "both") .. ".",
      "New items go to " .. SYSNAME[S.home] .. ". Shift-click: " .. (S.home == "rs" and "AE2" or "RS") .. "." }
    for _, id in ipairs { "store", "cstore" } do put(id, { source = src, emptyText = off and (SYSNAME[st.view] .. " is offline") or NIL }) end
    put("sys", { text = text, tooltip = tip }); put("sys2", { text = text, tooltip = tip })
  end
  if T.locate then
    put("store", { pick = where or "middle" })
    put("where", { text = where and "Done" or "Where" })
    F.whereDraw(where and st.w or nil, put)
  end
  put("filter", { text = st.open and not where and "Done" or "Filter" })
  put("hlf", { visible = #act > 0 })
  -- chips
  local x, shown = 4, 0
  st.chips = {}
  for i, a in ipairs(act) do
    local w = #a[1] * 6 + 20
    local room = 252 - 41 - (i < #act and 27 or 0)      -- "Clear" always fits, and "+n" if there are more
    if not chips or shown == 5 or x + w > room then break end
    shown = i
    st.chips[i] = a[2]
    put("chip" .. i, { visible = true, x = x, w = w, text = a[1] .. " x", tooltip = "Click to remove this filter" })
    x = x + w + 2
  end
  for i = shown + 1, 6 do put("chip" .. i, { visible = false }) end
  put("chipn", { visible = chips and shown < #act, x = x, text = "+" .. (#act - shown) })
  put("chipc", { visible = chips })
  -- the panel
  for _, s in ipairs(F.SECS) do put("fs_" .. s[1], { visible = st.open and not where or false, enabled = st.sec ~= s[1] }) end
  local o = st.open and F.options(st) or {}
  st.opts = o
  for i = 1, 10 do
    local b = o[i]
    put("f" .. i, b and { visible = true, text = b[1], tooltip = b[4] or NIL } or { visible = false })
    put("hl" .. i, { visible = b and b[2] and true or false })
  end
  for i = 1, #F.HELP do put("fh" .. i, { visible = st.open and st.sec == "help" or false }) end
end

function F.paint()
  if not L then return end
  if F.each() then
    for who, st in pairs(F.st) do
      local ov = {}
      F.draw(st, function(id, props) local o = ov[id] or {}; for k, v in pairs(props) do o[k] = v end ov[id] = o end)
      ov.find.id = st.grid
      if not same(ov, F.ov[who]) then F.ov[who] = ov; dirty = true end
      if F.need(st) and F.ready then F.feed(st) end
    end
  else
    local st = F.of("*")
    F.draw(st, set)
    if F.need(st) and F.ready then flush(); F.feed(st) end
  end
end

function F.layout(who)               -- the layout with this player's filters in it
  local out = {}
  for k, v in pairs(L) do out[k] = v end
  for i, w in ipairs(L) do
    local o = w.id and F.ov[who][w.id]
    if o then
      local c = {}
      for k, v in pairs(w) do c[k] = v end
      for k, v in pairs(o) do if v == NIL then c[k] = nil else c[k] = v end end
      out[i] = c
    end
  end
  return out
end
function F.send() for who in pairs(F.ov) do T.setLayoutFor(who, F.layout(who)) end end

function F.changed(st)
  if F.busy() and (not F.ready or os.clock() - F.at > F.every() or st.on.craft and not F.craft) then F.load() else F.paint() end
end
function F.heard(who, text)          -- somebody typed in the search box (or opened the menu with something in it)
  local old, new = F.text[who], F.parse(text)
  if not S.tab[who] or same(old and { old.yes, old.no, old.rest }, new and { new.yes, new.no, new.rest }) then return end
  if new then F.typeN = F.typeN + 1; new.n = F.typeN end
  F.text[who] = new
  if new and not old then
    if S.tab[who] ~= 1 then say("Use ! on the Storage tab", C.blue)
    elseif not F.each() and viewersOn(1) > 1 then say("! shows for everybody", C.blue) end
  end
  F.changed(F.of(who))
end
function F.leave(who)                -- filters end when the menu is closed (shared ones when the last player leaves)
  local typed = F.text[who]
  F.text[who] = nil
  if F.each() then F.st[who], F.ov[who] = nil, nil
  elseif viewersOn() == 0 and F.st["*"] then F.st["*"] = nil; F.paint()
  elseif typed then F.paint() end
end

function F.click(id, who)            -- true if it was one of the filter buttons
  local st = F.of(who)
  if id == "help" then
    if S.tab[who] ~= 1 then say("Hover the ? for help", C.blue); return true end
    if st.open and st.sec == "help" then st.open, st.sec = false, "type" else st.open, st.sec = true, "help" end
  elseif id == "filter" then
    if st.open and st.sec == "where" then st.sec = "type" else st.open = not st.open end
    if st.sec == "help" or st.sec == "where" then st.sec = "type" end
    if st.open and not F.each() and viewersOn() > 1 then say("Filters show for everybody", C.blue) end
  elseif id == "where" then
    if st.open and st.sec == "where" then st.open, st.sec, st.w = false, "type", nil else F.where(who) end
  elseif id == "wall" then F.where(who)
  elseif id == "wmore" then if st.w then st.w.page = st.w.page + 1 end
  elseif id == "chipn" then st.open = true
  elseif id == "chipc" then F.clear(st)
  elseif id:find("^chip%d$") then
    local fn = st.chips[tonumber(id:sub(5))]
    if fn then fn() end
  elseif id:find("^fs_") then st.sec = id:sub(4)
  elseif id:find("^f%d+$") then
    local o = st.opts and st.opts[tonumber(id:sub(2))]
    if o then o[3]() end
  else return false end
  F.changed(st)
  return true
end

-- where things are, down to the disk. Read only when a player asks: every drive of both systems is looked at.
function F.spots(fresh)              -- every disk, storage block and outside chest; drives get numbers in order of where they stand
  if not fresh and F.disks and os.clock() - F.disksAt < 10 then return F.disks end
  local l = T.locate(srcOf())
  local pos = { rs = {}, me = {} }
  for _, x in ipairs(l) do
    x.at = x.dimension .. " " .. x.x .. " " .. x.y .. " " .. x.z
    if x.kind == "disk" and not pos[x.system][x.at] then pos[x.system][x.at] = x; table.insert(pos[x.system], x) end
  end
  F.drive = { rs = {}, me = {} }
  for sys, list in pairs(pos) do
    table.sort(list, function(a, b)
      if a.dimension ~= b.dimension then return a.dimension < b.dimension end
      if a.y ~= b.y then return a.y > b.y end          -- top row first, like reading
      if a.x ~= b.x then return a.x < b.x end
      return a.z < b.z
    end)
    for i, x in ipairs(list) do F.drive[sys][x.at] = i end
  end
  F.disks, F.disksAt = l, os.clock()
  return l
end
function F.spot(x, item)             -- one line of the panel: { left, right, color, tooltip }
  x.at = x.at or x.dimension .. " " .. x.x .. " " .. x.y .. " " .. x.z
  local sys, share = SYSNAME[x.system], x.capacity and x.capacity > 0 and x.used / x.capacity or nil
  local r, tip = { sys = x.system, share = share, count = x.count }, {}
  if x.kind == "disk" then
    r.left = sys .. " Drive " .. (F.drive[x.system][x.at] or "?") .. ":" .. x.slot
    tip[1] = sys .. ": " .. (x.diskName or "disk")
    tip[2] = "Slot " .. x.slot .. " of the " .. (x.name or "drive")
  else
    r.left = sys .. " " .. (x.name or "chest")
    tip[1] = sys .. ": " .. (x.name or "chest")
    if x.kind == "external" then tip[2] = x.shared and "A chest both systems use, counted once" or "Outside storage, connected to " .. sys end
  end
  tip[#tip + 1] = "At " .. x.x .. " " .. x.y .. " " .. x.z .. (x.dimension ~= "minecraft:overworld" and " in " .. pretty(x.dimension) or "")
  if item then tip[#tip + 1] = commas(x.count) .. " of it here" end
  if x.used then
    tip[#tip + 1] = commas(x.used) .. (share and (" of " .. commas(x.capacity)) or "") .. " " .. x.unit .. " used" .. (share and " (" .. math.floor(share * 100) .. "%)" or "")
  end
  if x.maxTypes and x.maxTypes > 0 then tip[#tip + 1] = x.types .. " of " .. x.maxTypes .. " kinds of items" end
  if x.full then tip[#tip + 1] = "Full" end
  r.right = item and short(x.count) or share and math.floor(share * 100) .. "%" or x.used and short(x.used) or ""
  r.color = (x.full or share and share > 0.95) and C.bad or share and share > 0.8 and C.warn or C.text
  r.tip = tip
  return r
end
function F.where(who, item)          -- fills the panel: one item, or all disks with no item
  local st = F.of(who)
  local ok, err = pcall(function()
    local all = F.spots(item == nil)
    local w = { page = 1, rows = {} }
    if item then
      local l = T.locate(srcOf(), { name = item.name, nbtHash = item.nbtHash })
      local seen, name = {}, {}
      for _, x in ipairs(l) do
        local at = x.dimension .. " " .. x.x .. " " .. x.y .. " " .. x.z
        if x.kind == "disk" and not F.drive[x.system][at] then F.spots(true) end
        seen[x.source] = (seen[x.source] or 0) + x.count
        if not st.view or st.view == x.system then w.rows[#w.rows + 1] = F.spot(x, true) end
      end
      for _, sys in ipairs { "rs", "me" } do
        local src = P[sys .. "Name"]
        local n = src and l.by[src]
        if n then
          name[#name + 1] = SYSNAME[sys] .. " " .. short(n)
          local rest = n - (seen[src] or 0)
          if rest > 0 and (not st.view or st.view == sys) then
            w.rows[#w.rows + 1] = { left = SYSNAME[sys] .. " elsewhere", right = short(rest), count = rest, color = C.text, tip = { commas(rest) .. " in something that can't be looked into" } }
          end
        end
      end
      table.sort(w.rows, function(a, b) return a.count > b.count end)
      w.item, w.sum = item.name, table.concat(name, "  ")
      w.name = (CR and clean(CR.label(item.name)) or pretty(item.name)):gsub("^%l", string.upper)
    else
      local full, n = 0, 0
      for _, x in ipairs(all) do
        if not st.view or st.view == x.system then
          w.rows[#w.rows + 1] = F.spot(x)
          if x.kind ~= "external" then n = n + 1; if x.full then full = full + 1 end end
        end
      end
      for i, x in ipairs(w.rows) do x.i = i end
      table.sort(w.rows, function(a, b) if (a.share or -1) ~= (b.share or -1) then return (a.share or -1) > (b.share or -1) end return a.i < b.i end)
      w.name = n .. (n == 1 and " disk" or " disks") .. (full > 0 and ", " .. full .. " full" or "")
      w.sum = "Click an item"
    end
    st.w = w
  end)
  if not ok then return say(tostring(err), C.bad) end
  st.open, st.sec = true, "where"
end
function F.whereSay(who, item)       -- on the crafting tab there is no room for the panel
  local ok, l = pcall(T.locate, srcOf(), { name = item.name, nbtHash = item.nbtHash })
  if not ok then return say(tostring(l), C.bad) end
  local t = {}
  for _, sys in ipairs { "rs", "me" } do
    local n = P[sys .. "Name"] and l.by[P[sys .. "Name"]]
    if n then t[#t + 1] = SYSNAME[sys] .. " " .. short(n) end
  end
  say(table.concat(t, ", "), C.blue)
end
function F.whereDraw(w, put)         -- w = nil: panel closed
  local n = w and #w.rows or 0
  local pages = math.max(1, math.ceil(n / G.wl))
  if w and w.page > pages then w.page = 1 end
  put("wicon", { visible = w and w.item ~= nil or false, item = w and w.item or "minecraft:air" })
  local x = w and w.item and 153 or 133
  put("wname", { visible = w ~= nil, x = x, w = 252 - x, text = w and fit(w.name, 252 - x) or "", tooltip = w and w.name or NIL })
  put("wsum", { visible = w ~= nil, x = x, w = 252 - x, text = w and fit(w.sum, 252 - x) or "" })
  for i = 1, G.wl do
    local r = w and w.rows[(w.page - 1) * G.wl + i]
    put("wl" .. i, { visible = r ~= nil, text = r and fit(r.left, 86) or "", color = r and r.color or C.text, tooltip = r and r.tip or NIL })
    put("wr" .. i, { visible = r ~= nil, text = r and r.right or "", color = r and r.color or C.text, tooltip = r and r.tip or NIL })
  end
  if w and n == 0 then put("wl1", { visible = true, text = w.item and "Not stored" or "No disks found" }) end
  put("wall", { visible = w ~= nil and w.item ~= nil })
  put("wmore", { visible = pages > 1, text = w and "> " .. w.page .. "/" .. pages or "" })
end

-- a click on a filtered item: onto the cursor (shift: inventory)
function F.take(player, it, button, shift)
  local e, hits = nil, {}
  for _, x in ipairs(F.items) do
    if x.name == it.name and x.count > 0 then
      if (x.nbt or "") == (it.nbtHash or "") then e = x; break end
      hits[#hits + 1] = x
    end
  end
  if not e then                      -- item data can come back slightly different, so a missing hash is not the end
    for _, x in ipairs(hits) do if same(x.shown or x.components or {}, it.components or {}) then e = x end end
    e = e or (#hits == 1 and hits[1]) or nil
  end
  if not e then F.load(); return say("That one is gone", C.warn) end
  local b = freeSlot(13, 19)
  if not b then B.keep(); return say("The terminal's buffer is full", C.warn) end
  local max = math.min(64, e.max or 64)
  local view = S.sys == "all" and F.of(player).view or nil
  local seen = F.count(F.of(player), e)
  local n = button == "right" and math.max(1, math.floor((math.min(max, seen) + 1) / 2)) or max
  local ok, got = pcall(take, { name = e.name, nbtHash = e.nbt }, n, b, srcOf(view))
  got = ok and tonumber(got) or 0
  if got <= 0 then F.load(); return say("That one is gone", C.warn) end
  local ok2, g = pcall(shift and T.givePlayer or T.giveCursor, player, b, got)
  g = ok2 and tonumber(g) or 0
  local out = got
  if g < got then                    -- no room, or the menu was closed: into storage again, else to the player, else sweep() has it
    local ok3, r = pcall(back, b, srcOf(view))
    r = ok3 and tonumber(r) or 0
    out = got - r
    if g + r < got then
      local ok4, g2 = pcall(T.givePlayer, player, b, got - g - r)
      if g + r + (ok4 and tonumber(g2) or 0) < got then B.keep() end
    end
    if shift and g == 0 then say("No room in your inventory", C.warn) end
  end
  e.count = math.max(0, e.count - out)
  if e.by then                       -- until the next look, which comes in a second
    for _, sys in ipairs(view and { view } or (e.by.rs or 0) > (e.by.me or 0) and { "me", "rs" } or { "rs", "me" }) do
      local x = math.min(out, e.by[sys] or 0)
      e.by[sys], out = (e.by[sys] or 0) - x, out - x
    end
  end
  if fed() then meCount({ name = e.name, nbt = e.nbt }, -out) end
  F.paint(); F.soon()
end

---------------------------------------------------------------- 5 bags and chests
-- B (declared above): B.of = whose bags, B.list = buttons, B.sel = the shown one, B.im / B.reach = that player's manager.
-- Chests are a grid with a source, the mod moves things itself. Bags are filled and moved from here.
B.SKIP = { "rs_bridge", "me_bridge", "inventory_manager", "turtle", "computer", "menu_terminal", "tm_gpu" }

function B.like(name)                -- can hold things: backpacks and shulker boxes, not their upgrades
  local path = tostring(name):match(":(.*)$") or tostring(name)
  return path:find("backpack", 1, true) or path:find("shulker_box", 1, true)
end
local function flat(v)
  if type(v) ~= "table" then return tostring(v) end
  local t = {}
  for k, x in pairs(v) do t[#t + 1] = tostring(k) .. "=" .. flat(x) end
  table.sort(t)
  return table.concat(t, ",")
end

do                                   -- names given to chests, same file as the inv app
  local path = fs.combine(DIR, "chests.cfg")
  if fs.exists(path) then
    local f = fs.open(path, "r"); local t = textutils.unserialize(f.readAll() or ""); f.close()
    if type(t) == "table" then B.names = t end
  end
end

function B.scan()
  local bags, chests = {}, {}
  local im, br, reach, brs
  if B.of then im, br, reach, brs = managerOf(B.of) end
  B.im, B.br, B.reach, B.brs = im, br, reach, brs or {}
  local function add(it, e)
    -- a stack of boxes shares one content, taking from it would copy things: leave those out
    if type(it) ~= "table" or not it.name or not B.like(it.name) or (it.count or 1) > 1 then return end
    local id = type(it.components) == "table" and it.components["sophisticatedcore:storage_uuid"]
    e.name, e.label, e.uuid = it.name, nameOf(it), id and flat(id) or nil
    e.key = e.uuid and ("bag|" .. e.uuid) or (e.kind .. "|" .. (e.curio or "") .. "|" .. e.slot .. "|" .. e.name)
    bags[#bags + 1] = e
  end
  if im then
    local ok, l = pcall(im.list)
    if ok and type(l) == "table" then
      for slot, it in pairs(l) do add(it, { kind = "inv", slot = slot, order = 100 + slot, where = "In your inventory" }) end
    else B.im, B.br, B.reach = nil, nil, nil end          -- not online
    local ok2, cur = pcall(im.listCurios)
    if ok2 and type(cur) == "table" then
      for id, slots in pairs(cur) do
        for slot, it in pairs(slots) do add(it, { kind = "curio", curio = id, slot = slot, order = slot, where = "Worn: " .. id:gsub("_", " ") }) end
      end
    end
  end
  table.sort(bags, function(a, b) if a.order ~= b.order then return a.order < b.order end return a.key < b.key end)
  local tables = {}
  for _, n in pairs(P.tables) do tables[n] = true end
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "inventory") and sameNet(n, TN) and not tables[n] then
      -- parts of the storage itself (disk drives...) and the salvaging table are not chests
      local skip = n:find("^refinedstorage:") or (n:find("^ae2:") and not n:find("sky_stone", 1, true)) or n:find("drive", 1, true) or n:find("salvaging_table", 1, true)
      for _, t in ipairs(B.SKIP) do if peripheral.hasType(n, t) then skip = true end end
      if not skip then
        local base, num = n:gsub("^.*:", ""):match("^(.-)_?(%d*)$")
        local named = B.names[n]
        chests[#chests + 1] = { kind = "chest", name = n, key = "chest|" .. n, label = named or pretty(base), twin = not named and num ~= "" and num or nil,
          named = named ~= nil, base = base, num = tonumber(num) or 0, where = "On the cable: " .. n }
      end
    end
  end
  table.sort(chests, function(a, b)
    if a.named ~= b.named then return a.named end
    if a.named and a.label ~= b.label then return a.label < b.label end
    if a.base ~= b.base then return a.base < b.base end
    if a.num ~= b.num then return a.num < b.num end
    return a.name < b.name
  end)
  B.list = bags
  for _, c in ipairs(chests) do bags[#bags + 1] = c end
  local seen = {}
  for _, e in ipairs(B.list) do if not e.twin then     -- chests without a name show their number on the network
    seen[e.label] = (seen[e.label] or 0) + 1
    if seen[e.label] > 1 then e.twin = seen[e.label] end
  end end
end

function B.find(e)                   -- the same bag or chest in the fresh list, also after it moved to another slot
  if not e then return end
  local hit, n = nil, 0
  for _, x in ipairs(B.list) do
    if x.key == e.key then return x end
    if e.kind ~= "chest" and not e.uuid and x.kind ~= "chest" and not x.uuid and x.name == e.name and x.label == e.label then hit, n = x, n + 1 end
  end
  return n == 1 and hit or nil
end

function B.open(e)                   -- list / importItem / exportItem of a carried bag, nil if it can't be opened
  if not B.im or not e or e.kind == "chest" then return end
  local ok, w
  if e.kind == "inv" then ok, w = pcall(B.im.wrapStorageItem, e.slot)
  else ok, w = pcall(B.im.wrapCuriosStorageItem, e.curio, e.slot) end
  if not ok or type(w) ~= "table" or not w.isItemStorage() then return end
  return w
end

function B.title(e, px)
  local num = e.twin and (" " .. e.twin) or ""
  return fit(e.label, px - #num * 6) .. num
end

function B.draw()
  local list, max = B.list, G.bags
  local per = #list > max and max - 1 or max
  local pages = math.max(1, math.ceil(#list / per))
  B.per, B.pages = per, pages
  B.page = math.max(1, math.min(B.page, pages))
  for i = 1, max do
    local e = i <= per and list[(B.page - 1) * per + i] or nil
    set("bag" .. i, e and { visible = true, text = B.title(e, 82), enabled = not (B.sel and B.sel.key == e.key), tooltip = { B.title(e, 240), fit(e.where, 240) } } or { visible = false })
  end
  local more = pages > 1
  set("bprev", { visible = more, enabled = B.page > 1 }); set("bnext", { visible = more, enabled = B.page < pages })
  set("bpage", { visible = more, text = B.page .. "/" .. pages })
  local e = B.sel
  local sure = B.sure and e and B.sure.key == e.key and os.clock() - B.sure.at < 5
  if not sure then B.sure = nil end
  set("bempty", { text = sure and "Sure?" or "Empty", enabled = e ~= nil })
  set("bfill", { enabled = e ~= nil })
  set("bname", { enabled = e ~= nil and e.kind == "chest" })
end

function B.show()                    -- the content of the shown one
  local e = B.sel
  local used, size = 0, 0
  if e and e.kind == "chest" then
    set("bag", { visible = false })
    set("chest", { visible = true, source = e.name, interval = viewersOn(5) > 0 and 10 or 200 })
    local ok, n = pcall(peripheral.call, e.name, "size")
    local ok2, l = pcall(peripheral.call, e.name, "list")
    size = ok and tonumber(n) or 0
    if ok2 and type(l) == "table" then for _ in pairs(l) do used = used + 1 end end
  else
    local w = B.open(e)
    local ok, l, ok2, n
    if w then ok, l = pcall(w.list); ok2, n = pcall(w.size) end
    if not ok or type(l) ~= "table" then l = {} end
    size = ok2 and tonumber(n) or 0
    local list, sig = {}, { e and e.key or "" }
    for _, it in pairs(l) do
      used = used + 1
      list[#list + 1] = { name = it.name, count = it.count or 1, components = D.comps(it), nbt = it.nbt }
      sig[#sig + 1] = it.name .. "|" .. tostring(it.nbt) .. "|" .. tostring(it.count)
    end
    table.sort(sig)
    sig = table.concat(sig, "\n")
    local why = not e and (B.im and "No bags or chests" or "No chests, no card") or not w and "Can't open this one" or size == 0 and "Open it once by hand" or "Empty"
    set("chest", { visible = false, source = NIL, interval = 200 })
    set("bag", { visible = true, readonly = (not w or size == 0) and true or NIL, emptyText = why })
    if sig ~= B.sig then flush(); T.setItems("bag", list); B.sig = sig end
  end
  set("bused", { value = size > 0 and math.floor(used / size * 100 + 0.5) / 100 or 0, text = size > 0 and (used .. "/" .. size) or "",
    color = size > 0 and used >= size and 0xF2B233 or 0x3E7BD6, tooltip = size > 0 and (used .. " of " .. size .. " slots used") or NIL })
end

function B.refresh()
  if viewersOn(5) == 0 then return end
  B.scan()
  B.sel = B.find(B.sel) or B.list[1]
  B.draw(); B.show()
end

function B.mine(who)                 -- bags belong to one player: show this player's before touching any
  if who == B.of then return true end
  B.of = who
  if B.sel and B.sel.kind ~= "chest" then B.sel = nil end
  B.page = 1
  B.refresh()
  say("Now showing your bags", C.blue)
  return false
end

function B.pick(i, who)
  local e = B.list[(B.page - 1) * (B.per or 1) + i]
  if not e then return end
  if e.kind ~= "chest" and not B.mine(who) then return end
  B.sel = e
  B.draw(); B.show()
end

-- the slots of a bag holding the clicked item. Item data can come back slightly different, so a missing hash is not the end.
function B.match(l, it)
  local kinds, by = {}, {}
  for slot, x in pairs(l) do
    if x.name == it.name then
      local h = x.nbt or ""
      if not by[h] then by[h] = { nbt = h, slots = {}, have = 0, max = x.maxStackSize or 64, components = D.comps(x) or {} }; kinds[#kinds + 1] = by[h] end
      by[h].slots[#by[h].slots + 1] = slot
      by[h].have = by[h].have + (x.count or 1)
    end
  end
  local k = by[it.nbtHash or ""]
  if not k then for _, x in ipairs(kinds) do if same(x.components, it.components or {}) then k = x end end end
  k = k or (#kinds == 1 and kinds[1]) or nil
  if k then table.sort(k.slots) end
  return k
end

function B.keep() B.stray, S.stray = true, true end        -- something is left in a moving slot: sweep() stores it

-- bag -> cursor (shift: inventory)
function B.take(player, it, button, shift)
  if not B.mine(player) then return end
  local w, k
  for try = 1, 2 do
    w = B.open(B.sel)
    local ok, l
    if w then ok, l = pcall(w.list) end
    k = ok and type(l) == "table" and B.match(l, it) or nil
    if k or try == 2 then break end
    B.scan(); B.sel = B.find(B.sel)                        -- it sits in another slot now
  end
  if not k then B.refresh(); return say("That one is gone", C.warn) end
  local n = math.min(k.max, k.have, 64)
  if button == "right" then n = math.max(1, math.floor((n + 1) / 2)) end
  local b = B.reach and freeSlot(13, 19)
  if B.reach and not b then B.keep(); return say("The terminal's buffer is full", C.warn) end
  local got, err = 0, nil
  for _, slot in ipairs(k.slots) do
    if got >= n then break end
    local ok, m, e = pcall(w.exportItem, b and TN or "@", { name = it.name, nbtHash = k.nbt, fromSlot = slot, toSlot = b or nil, count = n - got })
    if ok then got, err = got + (tonumber(m) or 0), err or e else err = m; break end
  end
  if got == 0 then
    B.refresh()
    return say(err and tostring(err) or b and "It won't come out" or "No room in your inventory", C.warn)
  end
  if b then
    local ok, g = pcall(shift and T.givePlayer or T.giveCursor, player, b, got)
    g = ok and tonumber(g) or 0
    if g < got then                                        -- no room or the menu was closed: into the bag again, else to the player, else storage
      local ok2, m = pcall(w.importItem, TN, { fromSlot = b, count = got - g })
      local left = got - g - (ok2 and tonumber(m) or 0)
      if left > 0 then local ok3, g2 = pcall(T.givePlayer, player, b, left); left = left - (ok3 and tonumber(g2) or 0) end
      if left > 0 then pcall(back, b); B.keep() end
      if shift and g == 0 then say("No room in your inventory", C.warn) end
    end
  end
  B.show()
end

-- buffer -> bag, called by storeDrops(). j.bag is what was shown when it was dropped
function B.put(j)
  local left, why = j.count, nil
  if j.player ~= B.of then B.mine(j.player)
  else
    B.scan()
    local w = B.open(B.find(j.bag))
    if not w then why = "That bag is gone"
    elseif not B.reach then why = "Manager not on the cable"
    else
      local ok, m = pcall(w.importItem, TN, { name = j.item.name, fromSlot = j.slot, count = left })
      if ok then left = left - (tonumber(m) or 0) end
      if ok and left > 0 then                              -- a stack can be split over two buffer slots
        ok, m = pcall(w.importItem, TN, { name = j.item.name, nbtHash = j.item.nbtHash or "", count = left })
        if ok then left = left - (tonumber(m) or 0) end
      end
      why = "It doesn't fit in there"
    end
  end
  if j.slot <= STAGE then B.keep() end                     -- it can have pushed some of the Salvage row into a moving slot
  if left <= 0 then return end
  local ok, g = pcall(T.givePlayer, j.player, j.slot, left)
  left = left - (ok and tonumber(g) or 0)
  if left > 0 then B.keep(); say(left .. " kept in the terminal's buffer", C.bad)
  elseif why then say(why, C.warn) end
end

-- both systems as one: each item of a bag into the one that has it, the rest and what didn't fit into any
function B.sorted(w)
  local first = true
  return function()
    local total, err = 0, nil
    local function out(br, filter)
      local ok, m, why = pcall(w.exportItem, br, filter)
      if not ok then why = m; m = 0 end
      total = total + (tonumber(m) or 0)
      err = err or why
    end
    if first then
      first = false
      local l = w.list()
      local ok, homes = pcall(T.homeOf, P.src, l)
      for slot in pairs(l) do
        local h = ok and homes[slot]
        if h and h ~= B.br then
          -- the manager can know the bridge by another name than the terminal does
          for _, n in ipairs(B.brs) do if n == h or peripheral.hasType(n, (h == P.meName and "me" or "rs") .. "_bridge") then out(n, { fromSlot = slot }); break end end
        end
      end
    end
    for _, n in ipairs(B.brs) do out(n, {}) end
    return total, total == 0 and err or nil
  end
end

function B.empty(who)
  local e = B.sel
  if not e or (e.kind ~= "chest" and not B.mine(who)) then return end
  if not (B.sure and B.sure.key == e.key and B.sure.who == who and os.clock() - B.sure.at < 5) then
    B.sure = { key = e.key, who = who, at = os.clock() }
    return B.draw()
  end
  B.sure = nil
  local kind = S.sys == "me" and "ME" or "RS"
  local from, args
  if e.kind == "chest" then
    if S.sys == "all" then
      local done = false                       -- the mod moves everything in one go
      from = function()
        if done then return 0 end
        done = true
        return T.storeFrom(e.name, P.src).moved
      end
    elseif not P[S.sys .. "Name"] then return say("No " .. kind .. " Bridge on the cable", C.warn)
    else from = function() return bridge().importItem(e.name, {}) end end
  else
    B.scan(); e = B.find(e)
    local w = B.open(e)
    if not w then B.refresh(); return say("That bag is gone", C.warn) end
    if not B.br then return say("Manager can't reach " .. SYSNAME[S.sys], C.warn) end
    from = function() return w.exportItem(B.br, {}) end
    if S.sys == "all" and #B.brs > 1 then from = B.sorted(w) end
  end
  -- one call takes at most a stack out of each slot, upgraded bags and barrels hold more
  local total, err = 0, nil
  for _ = 1, 200 do
    local ok, m, why = pcall(from)
    if not ok then err = m; break end
    m = tonumber(m) or 0
    if m <= 0 then err = why; break end
    total = total + m
  end
  T.refresh(); meLoad(); B.refresh()
  local left = tonumber((tostring(W.bused.text):match("^(%d+)/"))) or 0
  if err then say((total > 0 and ("Stored " .. total .. ", then: ") or "") .. tostring(err), C.bad)
  elseif total == 0 then say(left > 0 and "Nothing went into storage" or "It is empty", C.warn)
  else say("Stored " .. total .. (left > 0 and (", " .. left .. " slots left") or " items"), left > 0 and C.warn or C.good) end
end

function B.fill(who)
  local e = B.sel
  if not e or (e.kind ~= "chest" and not B.mine(who)) then return end
  local im, _, reach = managerOf(who)
  if not im then return say("No Manager has your card", C.warn) end
  local move
  if e.kind == "chest" then
    if not reach then return say("Manager not on the cable", C.warn) end
    move = function(slot) return im.exportItem(e.name, { fromSlot = slot }) end
  else
    B.scan(); e = B.find(e)
    local w = B.open(e)
    if not w then B.refresh(); return say("That bag is gone", C.warn) end
    move = function(slot) return w.importItem("@", { fromSlot = slot }) end
  end
  local total, left, err = 0, 0, nil
  for slot, it in pairs(im.list()) do
    if slot > 9 and slot <= 36 and not isBag(it.name) then
      local ok, m = pcall(move, slot)
      if not ok then err = m; break end
      m = tonumber(m) or 0
      total = total + m
      if m < (it.count or 1) then left = left + 1 end
    end
  end
  B.refresh()
  if err then say(tostring(err), C.bad)
  elseif total == 0 then say(left > 0 and "Nothing fits in there" or "Nothing to put in", C.warn)
  else say("Put in " .. total .. (left > 0 and (", " .. left .. " stacks left") or " items"), left > 0 and C.warn or C.good) end
end

function B.rename(who)               -- the name is what stands in this player's search box
  local e = B.sel
  if not e or e.kind ~= "chest" then return end
  local name = clean(T.getText(who, "search")):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 40)
  if name == "" and not B.names[e.name] then return say("Type its name in Search", C.blue) end
  B.names[e.name] = name ~= "" and name or nil
  local f = fs.open(fs.combine(DIR, "chests.cfg"), "w")
  if f then f.write(textutils.serialize(B.names)); f.close() end
  if name ~= "" then force("search", "text", "") end
  B.refresh()
  for i, x in ipairs(B.list) do if x.key == e.key then B.page = math.ceil(i / (B.per or 1)) end end
  B.draw()
  say(name ~= "" and ("Named " .. name) or "Name removed")
end

---------------------------------------------------------------- 3 auto craft
local function loadAuto()
  if not CR then
    set("auto", { emptyText = "invcraft.lua missing" })
    return
  end
  local rsList = readCraftable()
  local sig = { S.sys, CR.count() }
  for _, it in pairs(rsList) do sig[#sig + 1] = tostring(it.name) .. tostring(it.nbt) .. it.sys end
  sig = table.concat(sig, ",")
  if sig == S.autoSig then return end
  local list, rs, from = {}, {}, {}        -- from = the system that has the pattern
  -- the value is the pattern's item hash. Keep the plain one if a pattern makes several kinds
  for _, it in pairs(rsList) do if rs[it.name] == nil or it.nbt == nil and rs[it.name] ~= "" then rs[it.name], from[it.name] = it.nbt or "", it.sys end end
  for _, it in ipairs(CR.merge(rsList)) do
    list[#list + 1] = { name = it.name, components = it.components, nbt = it.nbt, count = 0, isCraftable = true }
  end
  T.setItems("auto", list)
  S.autoSig, S.rsPattern, S.patSys = sig, rs, from
  set("auto", { emptyText = #list == 0 and (CR.hasApi() and "No recipes" or "cc_recipes not loaded") or NIL })
end

local function stock(fresh)
  if fresh or not S.stock or os.clock() - S.stockAt > 5 then
    local l = readItems()
    if not l then return S.stock or {} end
    S.stock, S.stockAt = CR.stockFrom(l), os.clock()
  end
  return S.stock
end

local function showPlan()
  local a, p = S.sel, S.plan
  if not a then return end
  local nm = wrap(a.label, 96, 2)
  set("aicon", { visible = true, item = a.name })
  set("aname1", { text = nm[1] or "" }); set("aname2", { text = nm[2] or "" })
  local cells = {}
  local missing = 0
  if p then
    -- what has to come out of storage: everything the steps eat, minus what they make themselves
    local net = {}
    for _, s in ipairs(p.steps or {}) do
      for _, id in pairs(s.grid) do net[id] = (net[id] or 0) + s.batches end
      if s.out ~= a.name then net[s.out] = (net[s.out] or 0) - s.batches * s.count end
    end
    for id in pairs(p.missing or {}) do missing = missing + 1; net[id] = math.max(net[id] or 0, p.missing[id]) end
    for id, n in pairs(net) do if n > 0 then cells[#cells + 1] = { id = id, n = n, miss = (p.missing or {})[id] or 0 } end end
    table.sort(cells, function(x, y)
      if (x.miss > 0) ~= (y.miss > 0) then return x.miss > 0 end
      if x.n ~= y.n then return x.n > y.n end
      return x.id < y.id
    end)
  end
  for i = 1, 12 do
    local c = cells[i]
    if c then
      local lab = clean(CR.label(c.id))
      local tip = { lab, "Needs " .. commas(c.n) }
      if c.miss > 0 then tip[3] = "Missing " .. commas(c.miss) end
      set("u" .. i, { visible = true, item = c.id, countText = short(c.n), tooltip = tip })
      set("um" .. i, { visible = c.miss > 0 })
    else
      set("u" .. i, { visible = false }); set("um" .. i, { visible = false })
    end
  end
  local have = S.stock and S.stock[a.name] or 0
  set("ainfo", { text = fit("Stored: " .. short(have), 119) })
  if a.rs then
    set("amiss", { text = "", color = C.dim })
    set("asteps", { text = "Uses " .. SYSNAME[a.sys or S.sys] .. " pattern" })
  elseif p and p.ok then
    local crafts = 0
    for _, s in ipairs(p.steps) do crafts = crafts + s.batches end
    set("amiss", { text = "Ready", color = C.good })
    set("asteps", { text = fit(#p.steps .. (#p.steps == 1 and " step, " or " steps, ") .. short(crafts) .. " crafts", 119) })
  elseif p then
    set("amiss", { text = fit(missing > 0 and ("Missing " .. missing .. (missing == 1 and " item" or " items")) or tostring(p.err or "Can't craft"), 119), color = C.bad })
    set("asteps", { text = "" })
  else
    set("amiss", { text = "Working it out...", color = C.dim }); set("asteps", { text = "" })
  end
  local can = not S.busy and (a.rs or (p and p.ok)) and true or false
  set("cmake", { enabled = can }); set("ctake", { enabled = can })
end

local function replan(fresh)
  local a = S.sel
  if not a or not CR then return end
  if a.rs then S.plan = nil; stock(fresh); return showPlan() end
  S.plan = nil; showPlan(); flush()
  local st = stock(fresh)
  local p = CR.plan(a.name, S.qty, st)
  if S.sel == a then S.plan = p; showPlan() end
end

local function pick(name, label, player)
  S.sel = { name = name, label = clean(label or (CR and CR.label(name)) or pretty(name)), rs = S.rsPattern and S.rsPattern[name] or false, sys = S.patSys and S.patSys[name] }
  if player and S.tab[player] ~= 3 then
    if viewersOn() == 1 then S.tab[player] = 3; force("tab", "selected", 3)
    else say("Open the Auto craft tab", C.warn) end
  end
  push("craft", "plan", function() replan() end)
end

local function setQty(n)
  n = math.max(1, math.min(9999, math.floor(tonumber(n) or 1)))
  if n ~= S.qty then S.qty = n; push("craft", "plan", function() replan() end) end
  return n
end

local function deliver(name, n, player, label, sys, hash)
  if S.sys == "me" then push("main", "ae", meLoad) end
  if not player then return say("Crafted " .. n .. " " .. label) end
  if sys and S.sys ~= "all" and sys ~= S.sys then return say("Crafted. " .. n .. " " .. label .. " are in " .. SYSNAME[sys]) end
  S.hold = S.hold + 1                          -- no switching or sweeping while this moves
  local ok, g = pcall(give, { name = name, nbtHash = (S.sys == "me" or S.sys == "all" and hash ~= "") and hash or nil }, n, player)
  S.hold = S.hold - 1
  if not ok then error(g, 0) end
  say(g >= n and ("Crafted " .. n .. " " .. label) or ("Crafted. " .. (n - g) .. " left in storage"), g >= n and C.good or C.warn)
end

local function startCraft(player, toPlayer)
  sleep(0.3)                                   -- let the amount box arrive if it was just typed
  setQty(tonumber(T.getText(player, "qty")) or S.qty)
  local a, n = S.sel, S.qty
  if not a then return say("Pick something first", C.warn) end
  local sys = S.sys == "all" and (a.rs and a.sys or S.home) or S.sys
  local br = P[sys]
  if not br then return say("No " .. (sys == "me" and "ME" or "RS") .. " Bridge found", C.bad) end
  if a.rs then
    local job, err = br.craftItem({ name = a.name, count = n, nbtHash = sys == "me" and a.rs or nil })      -- the one with the pattern
    if type(job) ~= "table" then return say(SYSNAME[sys] .. ": " .. tostring(err), C.bad) end
    S.jobs[#S.jobs + 1] = { job = job, name = a.name, label = a.label, n = n, player = toPlayer and player or nil, sys = sys, hash = a.rs }
    return say("Asked " .. SYSNAME[sys] .. " for " .. n .. " " .. a.label)
  end
  replan(true)
  local p = S.plan
  if not p or not p.ok then return say("Missing ingredients", C.bad) end
  S.busy = true; showPlan(); flush()
  local ok, done, err = pcall(CR.run, p, function(m) say(m, C.blue); flush() end)
  S.busy = false
  T.refresh()
  if not ok then err, done = done, false end
  if done then
    local made = p.made and p.made[a.name] or n
    deliver(a.name, toPlayer and n or math.max(n, made), toPlayer and player or nil, a.label, S.sys)
  else say(tostring(err), C.bad) end
  replan(true)
end

-- a pattern only uses what its own system has: bring the rest over from the other one, if that has it all
local function lend(j)
  if S.sys ~= "all" or j.lent then return end
  local from, to = P[j.sys == "me" and "rsName" or "meName"], P[j.sys .. "Name"]
  local need = {}
  for _, m in pairs(j.job.getMissingItems() or {}) do
    local item, n = { name = m.name, nbtHash = m.nbt }, tonumber(m.count)
    if not n or not m.name then return end
    local ok, l = pcall(T.locate, from, item)
    if not ok or l.total < n then return end
    need[#need + 1] = { item, n }
  end
  if #need == 0 then return end
  for _, x in ipairs(need) do if T.transfer(from, to, x[1], x[2]) < x[2] then return end end
  local job = P[j.sys].craftItem({ name = j.name, count = j.n, nbtHash = j.sys == "me" and j.hash or nil })
  if type(job) ~= "table" then return end
  j.job, j.lent = job, true
  F.soon()
  return true
end

local function pollJobs()
  for i = #S.jobs, 1, -1 do
    local j = S.jobs[i]
    local msg = j.job.getDebugMessage()
    if j.job.isDone() or msg == "JOB_DONE" then
      table.remove(S.jobs, i); T.refresh(); deliver(j.name, j.n, j.player, j.label, j.sys, j.hash)
    elseif j.job.isCanceled() then table.remove(S.jobs, i); say(SYSNAME[j.sys] .. " craft canceled", C.warn)
    elseif msg == "MISSING_ITEMS" and lend(j) then
      say("Took parts from " .. SYSNAME[j.sys == "me" and "rs" or "me"], C.blue)
    elseif msg == "MISSING_ITEMS" then
      table.remove(S.jobs, i)
      local parts = {}
      for _, m in pairs(j.job.getMissingItems() or {}) do parts[#parts + 1] = (m.count or "?") .. " " .. nameOf(m) end
      say("Missing " .. table.concat(parts, ", "), C.bad)
    elseif j.job.isCalculationNotSuccessful() or (j.job.hasErrorOccurred() and msg ~= "CALCULATION_STARTED") then
      table.remove(S.jobs, i); say(SYSNAME[j.sys] .. ": " .. tostring(msg), C.bad)
    end
  end
end

---------------------------------------------------------------- 4 armor and curios
local function refreshGear()
  local who = S.gearOf
  if not who then return end
  set("gname", { text = fit(who, 112) })
  local im = managerOf(who)
  local lines, tip = nil, nil
  if not im then
    lines = wrap("Curios need an Inventory Manager with your memory card.", 112, 7)
    if S.gearSig ~= "" then T.setItems("curios", {}); S.gearSig = "" end
    S.worn = {}
  else
    local cur, sizes = im.listCurios(), im.getCuriosSizes()
    local worn, sig, free, ids = {}, {}, {}, {}
    for id in pairs(sizes) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
      local n = 0
      for slot, it in pairs(cur[id] or {}) do
        n = n + 1
        worn[#worn + 1] = { id = id, slot = slot, item = it }
        sig[#sig + 1] = id .. slot .. it.name .. tostring(it.nbt)
      end
      local left = (sizes[id] or 0) - n
      if left > 0 then free[#free + 1] = id:gsub("_", " ") .. (left > 1 and (" x" .. left) or "") end
    end
    table.sort(sig)
    sig = who .. table.concat(sig, ",")
    S.worn, S.curioIds = worn, ids
    if sig ~= S.gearSig then
      local list = {}
      for _, w in ipairs(worn) do list[#list + 1] = { name = w.item.name, count = w.item.count or 1, components = D.comps(w.item), nbt = w.item.nbt } end
      T.setItems("curios", list)
      S.gearSig = sig
    end
    local text = #free > 0 and ("Free: " .. table.concat(free, ", ")) or "No free slots"
    lines, tip = wrap(text, 112, 7), wrap(text, 240)
  end
  for i = 1, 7 do set("g" .. i, { text = lines[i] or "", tooltip = tip or NIL }) end
end

-- a curio was clicked: onto the cursor (shift: into the inventory)
local function takeCurio(player, it, shift)
  if player ~= S.gearOf then S.gearOf = player; refreshGear(); return say("Now showing your curios", C.blue) end
  local im, _, reach = managerOf(player)
  if not im then return end
  refreshGear()
  local hit
  for _, w in ipairs(S.worn or {}) do
    if w.item.name == it.name and (hit == nil or (w.item.nbt or "") == (it.nbtHash or "") or same(D.comps(w.item) or {}, it.components or {})) then hit = w end
  end
  if not hit then return end
  local moved, err
  local b = reach and not shift and freeSlot(13, 19)
  if b then
    moved, err = im.exportCuriosItem(hit.id, TN, { fromSlot = hit.slot, toSlot = b, count = 64 })
    if (moved or 0) > 0 then
      local ok, g = pcall(T.giveCursor, player, b, 64)
      if not ok or g < moved then pcall(T.givePlayer, player, b, 64); back(b) end
    end
  else moved, err = im.exportCuriosItem(hit.id, "@", { fromSlot = hit.slot, count = 64 }) end
  if (moved or 0) == 0 then say(err and tostring(err) or "That one can't be taken off", C.warn) end
  refreshGear()
end

-- an item was dropped on the curios grid: it is in the buffer now
local function wearCurio(player, slot, count, it)
  local im, _, reach = managerOf(player)
  local done = 0
  if im then
    S.gearOf = player
    refreshGear()
    for _, id in ipairs(S.curioIds or {}) do
      if done >= count then break end
      local ok, m
      if reach then ok, m = pcall(im.importCuriosItem, id, TN, { fromSlot = slot, count = count - done }) end
      if ok and m then done = done + m end
    end
  end
  local left = count - done
  if left > 0 then
    -- hand it back, or put it on from the inventory if the manager can't see the terminal
    local ok, g = pcall(T.giveCursor, player, slot, left)
    if not ok or g < left then
      ok, g = pcall(T.givePlayer, player, slot, left)
      if not ok or g < left then back(slot) end
    end
  end
  if done > 0 then say("Put on " .. pretty(it.name))
  elseif not im then say("Curios need an Inventory Manager with your memory card", C.warn)
  elseif not reach then say("Your Inventory Manager must be on the terminal's cable", C.warn)
  else say("No free curio slot takes that", C.warn) end
  refreshGear()
end

---------------------------------------------------------------- tabs, clicks, ticks
local function onTabs()             -- only the storage view someone looks at is re-read twice a second
  set("store", { interval = viewersOn(1) > 0 and 10 or 200 })
  set("cstore", { interval = viewersOn(2) > 0 and 10 or 200 })
  set("chest", { interval = viewersOn(5) > 0 and 10 or 200 })
end

local function enterTab(player, tab)
  if not S.busy and viewersOn() < 2 then say("") end
  onTabs()
  if tab ~= 1 and F.text[player] and not F.each() then F.paint() end   -- a shared grid goes back to the others
  if tab == 1 then
    if not F.each() and F.text[player] then F.paint() end
    if F.each() then F.of(player); F.paint() end
    flush(); T.refresh("store"); meFeed(); meLoad(); refreshUsed()
    if F.busy() then F.load() end
  elseif tab == 2 then flush(); T.refresh("cstore"); meFeed(); meLoad()
  elseif tab == 3 then push("craft", "auto", loadAuto); push("craft", "turtle", function() if CR and CR.state ~= "ready" and CR.hasApi() then local ok, e = CR.connect(); if not ok then say(e, C.warn) end end end)
  elseif tab == 4 then S.gearOf = player; refreshGear()
  elseif tab == 5 then
    if B.of ~= player and B.sel and B.sel.kind ~= "chest" then B.sel = nil end
    B.of = player; B.refresh(); flush(); T.refresh("chest")
    if not B.im then say("No Manager has your card", C.warn) end
  end
end

local BTN = {}
BTN.sort1 = function()
  S.sort = S.sort % #SORTS + 1
  local s = SORTS[S.sort]
  set("sort1", { text = s }); set("sort2", { text = "Sort: " .. s })
  for _, id in ipairs { "store", "find", "cstore", "bag", "chest" } do set(id, { sort = s }) end
end
BTN.sort2 = BTN.sort1
BTN.dump = function(who) storeAll(who) end
BTN.bprev = function() B.page = B.page - 1; B.draw() end
BTN.bnext = function() B.page = B.page + 1; B.draw() end
BTN.bempty, BTN.bfill, BTN.bname = B.empty, B.fill, B.rename
BTN.goauto = function(who)
  if viewersOn() == 1 then S.tab[who] = 3; force("tab", "selected", 3); enterTab(who, 3)
  else say("It's the turtle tab", C.blue) end
end
BTN.stack = function() setQty(64); force("qty", "text", "64") end
local switchSys
local function newTo(sys)              -- where items go that neither system has yet
  S.home = sys
  local f = fs.open(fs.combine(DIR, "storage.new"), "w")
  if f then f.write(sys); f.close() end
  scan()
  set("craft", { source = srcOf() })
  F.paint()
  say("New items go to " .. SYSNAME[sys], C.blue)
end
local function onButton(id, who, shift)
  if (id == "sys" or id == "sys2") and S.sys == "all" then
    if shift then return newTo(S.home == "rs" and "me" or "rs") end
    local st = F.of(who)
    st.view = st.view == nil and "rs" or st.view == "rs" and "me" or nil
    if st.open and st.sec == "where" then F.where(who) end
    return F.changed(st)
  end
  if id == "sys" then return switchSys() end
  if F.click(id, who) then return end
  if id == "cmake" or id == "ctake" then
    if S.busy then return say("The turtle is busy", C.warn) end
    return push("craft", "craft", function() startCraft(who, id == "ctake") end)
  end
  local bag = id:match("^bag(%d+)$")
  if bag then return B.pick(tonumber(bag), who) end
  if BTN[id] then BTN[id](who) end
end

local function setup()
  local rows = S.rows
  build(rows)
  if S.sys == "rs" and not P.rsName then
    say(P.rsFar and "Put a wired modem on the RS Bridge" or P.meFar and "Put a wired modem on the ME Bridge" or "No RS or ME Bridge found", C.bad)
  else say("") end
  F.items, F.sent, F.craft, F.at, F.ready, F.off, F.disks, S.off, S.offKey = {}, {}, nil, -99, false, false, nil, nil, nil
  if F.each() then for who in pairs(S.tab) do F.of(who) end end
  F.paint()
  onTabs()
  S.autoSig, S.gearSig, B.sig = nil, nil, nil
  B.stray = true                               -- a move cut short by a restart may still sit in the buffer
  dirty = true; flush()
  local crKey = S.sys == "all" and P.src or S.sys
  if CR and S.crSys ~= crKey then
    -- the turtle takes from and returns to the shown storage; RS is what invcraft.lua starts with
    if S.sys == "all" and CR.setBridges then
      CR.setBridges({ "rs_bridge", "me_bridge" }, function(items)
        local names = T.homeOf(P.src, items)
        for i, n in pairs(names) do names[i] = n == P.meName and "me_bridge" or "rs_bridge" end
        return names
      end)
    elseif S.sys == "me" or S.crSys then CR.setBridge((S.sys == "me" and "me" or "rs") .. "_bridge", S.sys == "me" and P.me or P.rs) end
    S.crSys = crKey
  end
  if S.sys == "me" then
    ME.sent, ME.at, ME.craftAt = {}, -99, -99
    S.stray = true                             -- a move cut short by a restart may still sit in the buffer
    push("main", "ae", meLoad)
  elseif S.sys == "all" then push("main", "ae", health) end
  push("main", "bags", B.refresh)
  push("craft", "auto", loadAuto)
  if S.sel then push("craft", "plan", function() replan() end) end
end

switchSys = function()
  if not both() then return end
  if S.busy or S.hold > 0 then return say("Wait for the craft to finish", C.warn) end
  storeDrops()
  S.want = S.sys == "me" and "rs" or "me"
  S.sys = S.want
  local f = fs.open(fs.combine(DIR, "storage.sys"), "w")
  if f then f.write(S.want); f.close() end
  S.sel, S.plan, S.stock = nil, nil, nil
  setup()
  refreshUsed()
end

local function netSig()
  local s = tostring(TN) .. tostring(P.rsName) .. tostring(P.rsFar) .. tostring(P.meName) .. tostring(P.meFar) .. tostring(P.src) .. tostring(P.meLink)
  for i = 1, #TABLES do s = s .. "|" .. tostring(P.tables[i]) end
  return s
end

local function asking(who) local st = F.of(who); return S.tab[who] == 1 and st.open and st.sec == "where" end   -- the "Where" panel is open
local function ask(grid, who, item)
  if grid == "cstore" then return F.whereSay(who, item) end
  F.where(who, item)
  F.paint()
end

local function events()
  while true do
    local ev, a, b, c, d, e, f = os.pullEvent()
    if a == TN and ev:sub(1, 5) == "menu_" then
      if ev == "menu_open" then
        S.tab[b] = 1
        push("main", nil, function() F.heard(b, T.getText(b, "search")); enterTab(b, 1) end)
      elseif ev == "menu_close" then
        S.tab[b] = nil
        push("main", nil, function() if not S.tab[b] then F.leave(b) end onTabs() end)
      elseif ev == "menu_tab" and b == "tab" then
        S.tab[c] = d
        push("main", nil, function() enterTab(c, d) end)
      elseif ev == "menu_button" then push("main", nil, function() onButton(b, c, e) end)
      elseif ev == "menu_pick" then push("main", nil, function() ask(b, c, d) end)
      elseif ev == "menu_craft" then
        push("main", nil, function() if T.locate and b ~= "auto" and (f or asking(c)) then ask(b, c, d) else pick(d.name, nil, c) end end)
      elseif (ev == "menu_text" or ev == "menu_submit") and b == "qty" then
        if tonumber(d) then push("main", nil, function() setQty(d) end) end
      elseif (ev == "menu_text" or ev == "menu_submit") and b == "search" then
        push("main", "text" .. c, function() F.heard(c, d) end)
      elseif ev == "menu_click" and b == "curios" then push("main", nil, function() takeCurio(c, d, f) end)
      elseif ev == "menu_insert" and b == "curios" then
        S.wearing = S.wearing + 1
        push("main", nil, function()
          local ok, err = pcall(wearCurio, c, d, e, f)
          S.wearing = S.wearing - 1
          if not ok then error(err, 0) end
        end)
      elseif ev == "menu_click" and (b == "store" or b == "cstore") then push("main", nil, function() meTake(c, d, e, f) end)
      elseif ev == "menu_click" and b:find("^find") then
        push("main", nil, function() if T.locate and (e == "middle" or asking(c)) then ask(b, c, d) else F.take(c, d, e, f) end end)
      elseif ev == "menu_insert" and (b == "store" or b == "cstore" or b:find("^find")) then
        S.ins[#S.ins + 1] = { player = c, slot = d, count = e, item = f }
        push("main", "drops", storeDrops)
      elseif ev == "menu_click" and b == "bag" then push("main", nil, function() B.take(c, d, e, f) end)
      elseif ev == "menu_insert" and b == "bag" then
        S.ins[#S.ins + 1] = { player = c, slot = d, count = e, item = f, bag = B.sel or {} }
        push("main", "drops", storeDrops)
      end
    elseif ev == "peripheral" or ev == "peripheral_detach" then
      -- a table, bridge or terminal came or went: rebuild once things settle
      push("main", "scan", function()
        sleep(1)
        local before = netSig()
        if scan() and netSig() ~= before then setup() else B.refresh() end
      end)
    end
  end
end

local function ticks()
  local n = 0
  while true do
    sleep(0.5)
    n = n + 1
    if #S.jobs > 0 and n % 2 == 0 then push("main", "jobs", pollJobs) end
    if S.sys == "me" then
      if viewersOn(1) + viewersOn(2) > 0 and os.clock() - ME.at > meEvery() then push("main", "ae", meLoad) end
      if S.stray and n % 10 == 0 then push("main", "sweep", function() if ME.off then meLoad() end sweep() end) end
    elseif B.stray and n % 10 == 0 then push("main", "sweep", sweep)
    end
    if S.sys == "all" and viewersOn(1) + viewersOn(2) > 0 and os.clock() - ME.at > 3 then push("main", "ae", health) end
    -- a bridge that shows up while a program is still starting sends no event we could hear
    if n % 20 == 0 and not S.busy and S.hold == 0 then
      local names = peripheral.getNames()
      table.sort(names)
      names = table.concat(names, " ")
      if S.names and S.names ~= names then
        push("main", "scan", function() local before = netSig(); if scan() and netSig() ~= before then setup() end end)
      end
      S.names = names
    end
    if next(S.tab) then
      if os.clock() - F.at > F.every() and F.busy() then push("main", "find", F.load) end
      if viewersOn(4) > 0 and n % 4 == 0 then push("main", "gear", refreshGear) end
      if viewersOn(5) > 0 and n % 4 == 0 then push("main", "bags", B.refresh) end
      if viewersOn(1) > 0 and n % 10 == 0 then push("main", "used", refreshUsed) end
      if S.msgAt and os.clock() - S.msgAt > 12 and not S.busy then S.msgAt = nil; push("main", "msg", function() if S.msgAt then return end set("msg", { text = "", tooltip = NIL }) end) end
    end
  end
end

---------------------------------------------------------------- wall mirror
local function shownTo(id, who)
  local w = W[id:gsub("^find%d+$", "find")]
  local o = w and w.id and F.ov[who] and F.ov[who][w.id]
  if o and o.visible ~= nil then return o.visible and (S.tab[who] or 1) == w.page end
  if not w or w.visible == false then return false end
  return not w.page or w.page == (S.tab[who] or 1)
end
local function wall()
  local gpu = P.gpu
  if not gpu then while true do os.pullEvent("storage_never") end end
  local ok, mw = pcall(require, "menuwall")
  if not ok then printError("Wall mirror off: " .. tostring(mw)); while true do os.pullEvent("storage_never") end end
  -- skip reading things that are not on the shown page (each read costs a server tick)
  local view = setmetatable({
    getLayout = function()           -- one player with filters of their own: show it as they see it
      local n, who = viewersOn()
      return n == 1 and F.ov[who] and F.layout(who) or T.getLayout()
    end,
    getTab = function(who) return S.tab[who] or 1 end,
    getSlots = function(id, who) if shownTo(id, who) then return T.getSlots(id, who) end end,
    getGridView = function(id, who) if shownTo(id, who) then return T.getGridView(id, who) end end,
  }, { __index = function(_, k) return T[k] end })
  while true do
    local ok2, err = pcall(mw.run, view, gpu, { icons = "icons", interval = 0.5, split = P.wide })
    if tostring(err):find("Terminated", 1, true) then error(err, 0) end
    if not ok2 then printError("Wall: " .. tostring(err)) end
    sleep(5)
  end
end

---------------------------------------------------------------- start
print("storage " .. VERSION)
if not scan() then error("No Menu Terminal found. Put one next to this computer or on its cable.", 0) end
do
  local path = fs.combine(DIR, "storage.new")
  if fs.exists(path) then
    local f = fs.open(path, "r"); local v = f.readAll() or ""; f.close()
    if v:match("%a+") == "me" then S.home = "me"; scan() end
  end
end
do
  local path = fs.combine(DIR, "storage.sys")
  if fs.exists(path) then
    local f = fs.open(path, "r"); local v = f.readAll() or ""; f.close()
    v = v:match("%a+")
    if v == "rs" or v == "me" then S.want = v; scan() end
  end
end
do
  local path = fs.combine(DIR, "invcraft.lua")
  if fs.exists(path) then
    local ok, m = pcall(dofile, path)
    if ok and type(m) == "table" then CR = m; m.init({ rs = P.rs, isSide = isSide }) else printError("invcraft.lua: " .. tostring(m)) end
  end
end
do
  local cfg = {}
  local path = fs.combine(DIR, "storage.cfg")
  if fs.exists(path) then
    local f = fs.open(path, "r"); cfg = textutils.unserialize(f.readAll()) or {}; f.close()
  end
  P.gpu = peripheral.find("tm_gpu")
  local rows = 7
  if P.gpu then
    -- Tom's GPUs drop to 16 px a block after a restart; the menu has to fit the wall at full resolution
    pcall(P.gpu.refreshSize); sleep(0.3); pcall(P.gpu.setSize, 64)
    local w, h = P.gpu.getSize()
    P.wide = w >= 512            -- two players side by side only where both menus fit whole
    rows = math.floor((h - 102) / 18)
  end
  S.rows = math.max(5, math.min(8, math.floor(tonumber(cfg.rows) or rows)))
end
for _, who in ipairs(T.getViewers()) do S.tab[who] = T.getTab(who, "tab") or 1; push("main", nil, function() F.heard(who, T.getText(who, "search")) end) end
setup()
print("Ready. Right-click the Menu Terminal.")
print("RS Bridge: " .. tostring(P.rsName or "none"))
if P.meName then print("ME Bridge: " .. P.meName) end
print(P.gpu and "Wall mirror on" or "No wall")
parallel.waitForAny(function() worker("main") end, function() worker("craft") end, events, ticks, wall)

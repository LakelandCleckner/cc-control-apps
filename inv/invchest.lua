-- invchest.lua: chests / barrels / any inventory on the computer's cable network show up
-- in the inv app's Me tab like backpacks (view, Pick up, place, To storage, To you, Empty).
-- Items move through the RS Bridge (exportItem/importItem with the chest's peripheral name),
-- so the bridge must "see" the chest: a bridge touching the computer only sees chests that
-- touch the computer; chests on wired modems need the RS Bridge on the same cable network.
local M = {}
local ctx = {}          -- { isSide = fn, mgr = fn -> im, RS }
local names = {}        -- peripheral name -> user label
local NAMEFILE = "chests.cfg"
local detail = {}       -- name..nbt -> displayName cache
local SKIP = { "rs_bridge", "inventory_manager", "turtle", "computer" }

local function load()
  if fs.exists(NAMEFILE) then
    local f = fs.open(NAMEFILE, "r"); local t = textutils.unserialize(f.readAll()); f.close()
    if type(t) == "table" then names = t end
  end
end
local function save()
  local f = fs.open(NAMEFILE, "w"); f.write(textutils.serialize(names)); f.close()
end

function M.init(c)
  ctx = c
  NAMEFILE = fs.combine(c.dir or "", "chests.cfg")
  load()
end

local function defaultLabel(n)
  local s = n:gsub("^.*:", ""):gsub("_(%d+)$", " %1"):gsub("_", " ")
  return (s:gsub("^%l", string.upper))
end

-- all inventories the computer can see, as backpack-style entries {kind="chest", per, label}
function M.list()
  local out = {}
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "inventory") then
      local skip = false
      for _, t in ipairs(SKIP) do if peripheral.hasType(n, t) then skip = true end end
      if n:find("salvaging_table", 1, true) then skip = true end   -- the Enchant tab drives it
      if not skip then out[#out + 1] = { kind = "chest", per = n, label = names[n] or defaultLabel(n), name = n } end
    end
  end
  table.sort(out, function(a, b) return a.label < b.label end)
  local seen = {}
  for _, e in ipairs(out) do
    seen[e.label] = (seen[e.label] or 0) + 1
    if seen[e.label] > 1 then e.label = e.label .. " " .. seen[e.label] end
  end
  return out
end
function M.add(found) for _, e in ipairs(M.list()) do found[#found + 1] = e end end

function M.rename(per, label)
  label = (label or ""):gsub("^%s+", ""):gsub("%s+$", "")
  names[per] = label ~= "" and label or nil
  save()
end

-- the RS Bridge that can reach this chest
local function bridgeFor(per)
  local side = ctx.isSide and ctx.isSide(per)
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "rs_bridge") and (ctx.isSide(n) == side) then return peripheral.wrap(n) end
  end
  return nil, side and "No RS Bridge touching the computer"
    or "RS Bridge needs a wired modem on the chests' cable (right-click it)"
end

-- a backpack-like wrapper: list / exportItem(to, filter) / importItem(from, filter)
-- to/from is the RS name the manager uses, or "@" for the player.
function M.wrap(e)
  local inv = peripheral.wrap(e.per)
  if not inv then return nil, "Not connected" end
  local br, err = bridgeFor(e.per)
  if not br then return nil, err end
  local w = {}
  function w.isItemStorage() return true end
  function w.list()
    local l = inv.list()
    for slot, it in pairs(l) do
      local key = it.name .. (it.nbt or "")
      if not detail[key] then
        local d = inv.getItemDetail(slot)
        detail[key] = d and d.displayName or it.name
      end
      it.displayName = detail[key]
      -- CC's nbt hash is not AP's: "*" makes the app match these by name only
      if it.nbt then it.nbt = "*" end
    end
    return l
  end
  -- chest -> RS (or -> player, through RS)
  function w.exportItem(to, f)
    if not f or not f.fromSlot then
      local total = 0
      for slot in pairs(inv.list()) do total = total + (br.importItem({ fromSlot = slot }, e.per) or 0) end
      return total
    end
    local it = inv.getItemDetail(f.fromSlot)
    if not it then return 0 end
    local m = br.importItem({ fromSlot = f.fromSlot, count = f.count }, e.per) or 0
    if to == "@" and m > 0 then
      local im, RS = ctx.mgr()
      local g = { name = it.name, count = m }
      if not it.nbt then g.nbtHash = "" end
      return im.importItem(RS, g)
    end
    return m
  end
  -- RS -> chest (or player -> chest, through RS)
  function w.importItem(from, f)
    if from == "@" then
      local im, RS = ctx.mgr()
      local it = f and f.fromSlot and im.list()[f.fromSlot]
      if not it then return 0 end
      local m = im.exportItem(RS, f) or 0
      if m == 0 then return 0 end
      return br.exportItem({ name = it.name, nbtHash = it.nbt or "", count = m }, e.per)
    end
    return br.exportItem(f, e.per)
  end
  return w
end

return M

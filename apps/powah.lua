-- powah: watch and control Powah from a Menu Terminal (cc_menus). Right-click the terminal to open it.
--   powah                    run it
--   powah menu_terminal_1    run it on that Menu Terminal (remembered)
--   powah startup            run it, and start it whenever this computer boots
-- Needs panelkit.lua and menuwall.lua next to it. On/off, sides, redstone, orb recipes and exact numbers need the CC Machines
-- add-on 1.1.0 (cc_machines) on the server. Without it: levels, feeding, items, tanks and ender cell channels.
local VERSION = "1.0.1"
local DIR = fs.getDir(shell.getRunningProgram())
local K = require("panelkit")
local C, NIL, fit, short = K.C, K.NIL, K.fit, K.short

local SAVE = fs.combine(DIR, "powah.sys")
local cfg = K.load(SAVE, {})
if cfg.hi == nil then cfg.hi = 95 end
if cfg.lo == nil then cfg.lo = 50 end
if cfg.top == nil then cfg.top = 32 end
if cfg.chat == nil then cfg.chat = false end
for _, k in ipairs {
  "names",     -- peripheral name -> the player's own name for it
  "auto",      -- reactor or generator follows the storage rule
  "held",      -- turned off by the storage rule
  "feed",      -- machine -> { fuel = item, carbon = item, redstone = item, cold = item, tank = fluid } kept filled from storage
  "keep",      -- block with a tank -> list of { from=, to=, name= } moved again every 5 seconds
  "jobs",      -- orb -> { id=, item=, makes=, inputs=, left = crafts to go | n = keep this many in storage }
} do cfg[k] = cfg[k] or {} end
local function save()
  local t = {}
  for k, v in pairs(cfg) do t[k] = v end
  t.jobs = {}                      -- why a job waits isn't a setting
  for n, j in pairs(cfg.jobs) do t.jobs[n] = {}; for k, v in pairs(j) do if k ~= "why" then t.jobs[n][k] = v end end end
  K.save(SAVE, t)
end

local arg1 = ...
if arg1 == "startup" then
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone. Add this line to it: shell.run(\"bg powah\")")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "powah") .. '")\n'); f.close()
    print("powah will start on boot")
  end
elseif arg1 then cfg.terminal = arg1; save() end

local app = K.new { id = "powah", title = "Powah", width = 256, height = 192, terminal = cfg.terminal }
local function say(t, c) app:say(t, c) end

---------------------------------------------------------------- devices
local DEV, ORDER = {}, {}         -- by peripheral name; sorted names
local ADDON = true                -- false when Powah blocks are there but the add-on can't control them
local NEEDS = { "Needs the CC Machines add-on 1.1.0", "on the server." }
local REACTOR, GEN, STORE, ORB, SETTINGS = 2, 3, 4, 5, 6
-- the block entity's id -> kind, tab, name, item id without the tier (false: the item has no tier)
local TYPES = {
  reactor_part = { "reactor", REACTOR, "Reactor", "reactor" }, reactor = { "reactor", REACTOR, "Reactor", "reactor" },
  furnator = { "gen", GEN, "Furnator", "furnator" }, magmator = { "gen", GEN, "Magmator", "magmator" },
  thermo_gen = { "gen", GEN, "Thermo", "thermo_generator" }, solar_panel = { "gen", GEN, "Solar", "solar_panel" },
  energy_cell = { "cell", STORE, "Cell", "energy_cell" }, ender_cell = { "ender", STORE, "Ender", "ender_cell" }, ender_gate = { "ender", STORE, "Gate", "ender_gate" },
  energizing_orb = { "orb", ORB, "Orb" }, energizing_rod = { "rod", ORB, "Rod", "energizing_rod" },
  energy_discharger = { "other", ORB, "Discharger", "energy_discharger" }, energy_hopper = { "other", ORB, "Hopper", "energy_hopper" },
  player_transmitter = { "other", ORB, "Transmitter", "player_transmitter" }, energy_cable = { "cable", ORB, "Cable", "energy_cable" } }
-- buffer sizes of the pack's config, to know the tier without the add-on
local TIERS = { "starter", "basic", "hardened", "blazing", "niotic", "spirited", "nitro" }
local SMALL, BIG, CORE = { 2e4, 8e4, 2e5, 8e5, 2e6, 8e6, 4e7 }, { 1e6, 4e6, 1e7, 4e7, 1e8, 4e8, 2e9 }, { 2.5e5, 1e6, 2.5e6, 1e7, 2.5e7, 1e8, 5e8 }
local SIZES = { reactor_part = CORE, furnator = SMALL, magmator = SMALL, thermo_gen = SMALL, solar_panel = SMALL, energy_cell = BIG, energy_discharger = BIG, energy_hopper = BIG, player_transmitter = BIG,
  energizing_rod = { 4e4, 1.6e5, 4e5, 1.6e6, 4e6, 1.6e7, 8e7 } }
-- what goes in: { key, name, slot }, slots counted from 1
local INPUTS = { reactor_part = { { "fuel", "Uraninite", 2 }, { "carbon", "Coal", 3 }, { "redstone", "Redstone", 4 }, { "cold", "Ice", 5 }, { "tank", "Water" } },
  furnator = { { "fuel", "Fuel", 2 } }, magmator = { { "tank", "Lava" } }, thermo_gen = { { "tank", "Water" } } }
INPUTS.reactor = INPUTS.reactor_part
local COAL = { "minecraft:coal", "minecraft:charcoal", "minecraft:coal_block", "minecraft:blaze_rod", "minecraft:dried_kelp_block" }
local CHOICES = { fuel = { "powah:uraninite" }, carbon = COAL, redstone = { "minecraft:redstone", "minecraft:redstone_block" },
  cold = { "powah:dry_ice", "minecraft:blue_ice", "minecraft:packed_ice", "minecraft:ice", "minecraft:snow_block", "minecraft:snowball" } }
local FLUIDS = { magmator = { "minecraft:lava" }, other = { "minecraft:water" } }
local FUELSREAD = false           -- the add-on told us what this pack allows

local function call(d, fn, ...)
  local r = table.pack(pcall(peripheral.call, d.name, fn, ...))
  if not r[1] then return nil, K.err(r[2]) end
  return r[2] == nil and true or r[2]
end
local function labelOf(d) return cfg.names[d.name] or d.label end
local RMODES = { "ignored", "on", "off" }
local RNAMES = { ignored = "Always", on = "With signal", off = "No signal" }
local function pct(x) return math.floor((tonumber(x) or 0) * 100 + 0.5) .. "%" end
local function signed(n) return (n > 0 and "+" or "") .. short(n < 0 and math.ceil(n) or math.floor(n)) end
local function allDevs(kind) local o = {}; for _, n in ipairs(ORDER) do local d = DEV[n]; if not kind or d.kind == kind then o[#o + 1] = d end end return o end

---------------------------------------------------------------- reading
-- Without the add-on the same table is put together from what Advanced Peripherals and CC itself can read.
local function basic(d)
  local g, jobs, m = {}, {}, d.m
  local function ask(key, fn) if m[fn] then jobs[#jobs + 1] = function() local ok, v = pcall(peripheral.call, d.name, fn); if ok then g[key] = v end end end end
  ask("have", m.getStoredEnergy and "getStoredEnergy" or "getEnergy"); ask("max", m.getMaxEnergy and "getMaxEnergy" or "getEnergyCapacity")
  ask("list", "list"); if INPUTS[d.type] then ask("tanks", "tanks") end
  ask("on", m.isRunning and "isRunning" or "isBurning"); ask("fuel", "getFuel"); ask("carbon", "getCarbon"); ask("red", "getRedstone"); ask("temp", "getTemperature")
  ask("sky", "canSeeSky"); ask("channel", "getChannel"); ask("channels", "getMaxChannels")
  K.together(jobs)
  if #jobs > 0 and next(g) == nil then return nil end
  local s = { basic = true, items = g.list or {}, active = g.on, channel = g.channel, maxChannels = g.channels, canSeeSky = g.sky }
  if tonumber(g.have) and (tonumber(g.max) or 0) > 0 then s.energy = { stored = g.have, capacity = g.max } end
  local function part(v) if tonumber(v) and v == v then return { amount = v, max = 100 } end end      -- 0/0 before the first coal
  if d.kind == "reactor" then
    s.fuel, s.carbon, s.redstone, s.temperature = part(g.fuel), part(g.carbon), part(g.red), tonumber(g.temp) and g.temp * 10
  elseif d.type == "furnator" then s.fuel = part(g.carbon) end
  if g.tanks then
    local t = g.tanks[1]
    s.tank = { amount = t and t.amount or 0, capacity = d.kind == "reactor" and 1000 or 4000, fluid = t and t.name and { name = t.name, displayName = K.pretty(t.name) } or nil }
  end
  local sizes = SIZES[d.type]
  for i, v in ipairs(sizes or {}) do if s.energy and s.energy.capacity == v then s.tier = TIERS[i] end end
  if d.type == "energy_cell" and not s.tier and s.energy and s.energy.capacity > 1e12 then s.tier = "creative" end
  return s
end
-- Two modems on one reactor, or two ender cells on one channel: the same power, so it's counted once.
local function sameThing(a, b)
  local x, y = a.st, b.st
  if not (x and y and x.energy and y.energy) then return false end
  if a.kind == "reactor" then
    if x.pos and y.pos then return x.pos.x == y.pos.x and x.pos.y == y.pos.y and x.pos.z == y.pos.z end
    return x.energy.stored > 0 and x.energy.stored == y.energy.stored and x.energy.capacity == y.energy.capacity and x.temperature == y.temperature
      and x.fuel and y.fuel and x.fuel.amount == y.fuel.amount
  end
  return a.kind == "ender" and x.channel == y.channel and x.owner == y.owner and x.energy.capacity == y.energy.capacity and (not x.basic or x.energy.stored == y.energy.stored)
end
local function sums1(list)
  for _, kind in ipairs { "reactor", "ender" } do
    local l = allDevs(kind)
    for i, d in ipairs(l) do
      d.dup, d.shared = nil, nil      -- dup: the same reactor again; shared: another block on a channel that's already counted
      for j = 1, i - 1 do if not l[j].dup and not l[j].shared and sameThing(l[j], d) then d[kind == "ender" and "shared" or "dup"] = l[j].name; break end end
    end
  end
  for _, d in ipairs(list) do      -- net change of what's stored, over the last 10 seconds
    local e = (d.kind == "cell" or d.kind == "ender") and d.st and d.st.energy
    if e then
      local h, now = d.hist or {}, os.clock()
      d.hist = h
      local key = e.capacity .. "/" .. tostring(d.st.channel)
      if h.key ~= key then for k = #h, 1, -1 do h[k] = nil end; h.key = key end
      if #h == 0 or now - h[#h][1] >= 0.9 then h[#h + 1] = { now, e.stored } end
      while #h > 2 and now - h[2][1] >= 10 do table.remove(h, 1) end
      local a, b = h[1], h[#h]
      d.net = #h > 1 and now - a[1] < 60 and (b[2] - a[2]) / ((b[1] - a[1]) * 20) or nil
      if #h > 1 and now - a[1] >= 60 then d.hist = { h[#h], key = key } end
    end
  end
end
local function quick(list)
  local jobs = {}
  for _, d in ipairs(list) do
    jobs[#jobs + 1] = function()
      if d.m.getStatus then local s = call(d, "getStatus"); d.st = type(s) == "table" and s or nil
      else d.st = basic(d) end
      if d.st and d.st.tier then d.tier = d.st.tier end
      d.seen = true
    end
  end
  K.together(jobs, 30)
  sums1(list)
end

-- Finds everything Powah on the cable. Returns true if something changed.
local function scan()
  local seen, changed, fresh = {}, false, {}
  for _, name in ipairs(peripheral.getNames()) do
    local t = peripheral.getType(name)
    local base = t and t:match("^powah:(.+)$")
    local info = base and TYPES[base]
    if info then
      local m, n = {}, 0
      for _, fn in ipairs(peripheral.getMethods(name) or {}) do if not m[fn] then m[fn] = true; n = n + 1 end end
      seen[name] = true
      local d = DEV[name]
      if not d or d.type ~= base or d.count ~= n then
        d = { name = name, type = base, m = m, count = n, kind = info[1], tab = info[2], base = info[3] }
        DEV[name] = d
        fresh[#fresh + 1] = d
        changed = true
      end
    end
  end
  for name in pairs(DEV) do if not seen[name] then DEV[name] = nil; changed = true end end
  if not changed then return false end
  ORDER = {}
  for name in pairs(DEV) do ORDER[#ORDER + 1] = name end
  table.sort(ORDER, function(a, b)
    local na, nb = tonumber(a:match("_(%d+)$")) or 0, tonumber(b:match("_(%d+)$")) or 0
    if na ~= nb then return na < nb end
    return a < b
  end)
  quick(fresh)                     -- the tier is part of the name
  local total, count, with = {}, {}, false
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    d.full = (d.tier and K.pretty(d.tier) .. " " or "") .. d.base
    d.icon = "powah:" .. (TYPES[d.type][4] and TYPES[d.type][4] .. "_" .. (d.tier or "starter") or d.type)
    total[d.full] = (total[d.full] or 0) + 1
    if d.m.getStatus then with = true end
  end
  ADDON = with or #ORDER == 0
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    count[d.full] = (count[d.full] or 0) + 1
    d.label = d.full .. (total[d.full] > 1 and (" " .. count[d.full]) or "")
  end
  if with and not FUELSREAD then   -- what this pack burns and cools with, best first
    for _, name in ipairs(ORDER) do
      if DEV[name].m.getFuels then
        local f = call(DEV[name], "getFuels")
        if type(f) == "table" then
          FUELSREAD = true
          local function names(l, key) table.sort(l, function(a, b) return a[key] < b[key] end); local o = {}; for _, x in ipairs(l) do o[#o + 1] = x.name end return o end
          for _, x in ipairs(f.reactorFuel) do x.amount = -x.amount end
          for _, x in ipairs(f.magmatorFuel) do x.energy = -x.energy end
          if #f.reactorFuel > 0 then CHOICES.fuel = names(f.reactorFuel, "amount") end
          if #f.solidCoolant > 0 then CHOICES.cold = names(f.solidCoolant, "temperature") end
          if #f.magmatorFuel > 0 then FLUIDS.magmator = names(f.magmatorFuel, "energy") end
          if #f.coolant > 0 then FLUIDS.other = names(f.coolant, "temperature") end
        end
        break
      end
    end
  end
  return true
end

local function energyOf(d) local e = d.st and d.st.energy; if e then return tonumber(e.stored) or 0, tonumber(e.capacity) or 0 end end
local function tanksOf(d)
  local t = d.st and d.st.tank
  if not t then return {} end
  return { { name = t.fluid and t.fluid.name, amount = t.amount or 0, capacity = t.capacity, text = t.fluid and t.fluid.displayName } }
end
local function partOf(p) return p and (p.max or 0) > 0 and p.amount / p.max or 0 end
local function inSlot(d, n) local i = d.st and d.st.items and d.st.items[n]; return i and i.count or 0, i end
local function hasFuel(d)
  local s = d.st
  if d.kind == "reactor" or d.type == "furnator" then return s.fuel == nil or s.fuel.amount > 0 or inSlot(d, 2) > 0 end
  if d.type == "magmator" or d.type == "thermo_gen" then return s.tank == nil or (s.tank.amount or 0) > 0 or s.active == true end
  return true
end
local function isOff(d) return d.st ~= nil and d.st.enabled == false end
local function genOf(d) return d.st and tonumber(d.st.generation) or 0 end

-- short state of a device: text, colour, group for the overview ("on", "idle", "stuck", "off")
local function stateOf(d)
  local s = d.st
  if not d.seen then return "...", C.dim, "idle" end
  if not s then return "No answer", C.bad, "stuck" end
  if d.dup then return "Same as " .. labelOf(DEV[d.dup] or d), C.dim, "on" end
  if s.built == false then return "Not finished", C.warn, "stuck" end
  if isOff(d) then return cfg.held[d.name] and "Off, storage full" or "Off", cfg.held[d.name] and C.warn or C.dim, "off" end
  local have, max = energyOf(d)
  local fill = have and max > 0 and have / max or nil
  if d.kind == "cell" or d.kind == "ender" then
    if s.allowed == false then return "Waits for redstone", C.warn, "idle" end
    if d.tier == "creative" then return "Endless", C.good, "on" end
    if d.type == "ender_gate" and not fill then return s.channel and "Channel " .. s.channel + 1 or "Empty", C.dim, "idle" end
    if d.kind == "ender" and not fill then return "No capacity", C.warn, "idle" end
    if not fill then return "Empty", C.warn, "idle" end
    return pct(fill) .. (d.net and math.abs(d.net) >= 1 and " " .. signed(d.net) .. "/t" or ""), fill < 0.05 and C.bad or d.net and d.net < -1 and C.warn or C.good, "on"
  end
  if d.kind == "reactor" or d.kind == "gen" then
    if s.allowed == false then return "Waits for redstone", C.warn, "idle" end
    if s.active then return s.generation and "+" .. short(s.generation) .. " FE/t" or "Running", C.good, "on" end
    if d.type == "solar_panel" then
      if fill and fill >= 1 then return "Full", C.text, "idle" end
      if s.canSeeSky == false and not s.lensOfEnder then return "No sky above", C.bad, "stuck" end
      if s.daylight == false then return "Night or rain", C.dim, "idle" end
      return s.basic and "Sees the sky" or "Idle", s.basic and C.good or C.dim, s.basic and "on" or "idle"
    end
    if d.type == "thermo_gen" and s.heat == 0 then return "No heat below", C.bad, "stuck" end
    if fill and fill >= 1 then return "Full", C.text, "idle" end
    if not hasFuel(d) then return d.type == "thermo_gen" and "No water" or d.type == "magmator" and "No lava" or "No fuel", C.bad, "stuck" end
    if s.saveFuel and fill and fill > 0.7 then return "Rests until 70%", C.dim, "idle" end
    if s.basic and d.type == "thermo_gen" then return fill and pct(fill) .. " power" or "", C.text, "on" end
    return "Idle", C.dim, "idle"
  end
  if d.kind == "orb" then
    local j = cfg.jobs[d.name]
    if s.active or s.making then
      if (s.rods or 1) == 0 then return "No rods", C.bad, "stuck" end
      if not s.active and s.rodEnergy == 0 then return "Rods are empty", C.bad, "stuck" end
      return "Making " .. pct(s.progress), C.good, "on"
    end
    if j and j.why then return fit(j.why, 120), C.warn, "stuck" end
    if inSlot(d, 1) > 0 then return "Done", C.good, "on" end
    if next(s.items or {}) then return s.basic and "Items inside" or "No such recipe", s.basic and C.text or C.warn, s.basic and "on" or "idle" end
    if s.rods == 0 then return "No rods", C.bad, "stuck" end
    return j and "Waiting" or "Empty", C.dim, "idle"
  end
  if d.kind == "rod" then
    if s.linked == false then return "No orb nearby", C.warn, "stuck" end
    return fill and pct(fill) .. " power" or "Linked", fill == 0 and C.warn or C.good, "on"
  end
  if s.allowed == false then return "Waits for redstone", C.warn, "idle" end
  if d.kind == "cable" then return s.basic and "Only watching" or "On", s.basic and C.dim or C.good, "on" end
  return fill and pct(fill) .. " power" or "On", (fill or 0) > 0 and C.text or C.dim, "on"
end

---------------------------------------------------------------- on and off
local function canPower(d) return d.m.setEnabled ~= nil and d.st ~= nil and d.st.enabled ~= nil and d.st.built ~= false and not d.dup end
local function power(d, on)
  local ok, err = call(d, "setEnabled", on)
  if not ok then return false, err end
  if d.st then d.st.enabled = on; if not on then d.st.active, d.st.generation = false, 0 end end
  return true
end
local function powerMany(list, on)
  local jobs, n, bad = {}, 0, nil
  for _, d in ipairs(list) do jobs[#jobs + 1] = function() local ok, e = power(d, on); if ok then n = n + 1; cfg.held[d.name] = nil else bad = labelOf(d) .. ": " .. tostring(e) end end end
  K.together(jobs, 30)
  save()
  return n, bad
end

---------------------------------------------------------------- settings
-- { id=, text=, get(d), set(d, v), vals=, names=, bool=, step=, min=, max=, tip= }
local function setter(fn) return function(d, v) local ok, e = call(d, fn, v); return ok ~= nil, e end end
local function optionsOf(d)
  local s, out = d.st, {}
  if not s then return out end
  if s.channel and (d.m.setEnderChannel or d.m.setChannel) then
    out[#out + 1] = { id = "channel", text = "Channel", step = 1, min = 1, max = s.maxChannels or 1, get = function(x) return x.st.channel and x.st.channel + 1 end,
      set = function(x, v) local ok, e = call(x, x.m.setEnderChannel and "setEnderChannel" or "setChannel", v - 1); if ok then x.st.channel = v - 1 end return ok ~= nil, e end,
      tip = "Ender cells and gates of one owner on the same channel share their power. This one has " .. tostring(s.maxChannels) .. "." }
  end
  if canPower(d) then
    out[#out + 1] = { id = "red", text = "Runs", vals = RMODES, names = RNAMES, get = function(x) return x.st.redstoneMode end, set = setter("setRedstoneMode"), tip = "Redstone control: when it may work" }
  end
  if d.m.setSaveFuel and s.saveFuel ~= nil then
    out[#out + 1] = { id = "save", text = "Save fuel", bool = { "Yes", "No" }, get = function(x) return x.st.saveFuel end, set = setter("setSaveFuel"),
      tip = { "Powah's Auto Mode: stops when its buffer is full", "and starts again at 70%. Without it a full reactor", "burns full fuel for the little power that is used." } }
  end
  if (d.kind == "gen" or d.kind == "reactor") and canPower(d) then
    out[#out + 1] = { id = "auto", text = "Follow storage", bool = { "Yes", "No" }, get = function(x) return cfg.auto[x.name] == true end,
      set = function(x, v) cfg.auto[x.name] = v or nil; save(); if v and #allDevs("cell") + #allDevs("ender") == 0 then say("Needs an Energy Cell on the cable", C.warn) end return true end,
      tip = { "Stops when the cells are " .. cfg.hi .. "% full,", "starts again at " .. cfg.lo .. "%. Change it on the last tab." } }
  end
  return out
end

local function showOption(o, d)
  if o.run then return nil end
  local v = o.get(d)
  if v == nil then return o.str and "none" or "?" end
  if o.bool then return v and o.bool[1] or o.bool[2] end
  if o.vals then return o.names and o.names[v] or K.pretty(v) end
  if o.str then return K.pretty(v) end
  return tostring(v)
end
local function nextValue(o, d, back)
  if o.bool then return not o.get(d) end
  local v, at = o.get(d), 0
  for i, x in ipairs(o.vals) do if x == v then at = i end end
  return o.vals[(at - 1 + (back and -1 or 1)) % #o.vals + 1]
end
local function putNumber(o, d, n)
  n = math.max(o.min, math.min(o.max or n, math.floor(n + 0.5)))
  local ok, e = o.set(d, n)
  if not ok then return nil, e end
  return n
end

---------------------------------------------------------------- items and fluids
local function storages()
  local out = {}
  for _, k in ipairs { { "rs_bridge", "RS" }, { "me_bridge", "AE2" } } do
    local l = K.names(k[1])
    for i, n in ipairs(l) do out[#out + 1] = { name = n, text = k[2] .. (#l > 1 and " " .. i or "") } end
  end
  local at = 1
  for i, s in ipairs(out) do if s.name == cfg.store then at = i end end
  return out, at
end
local ERR = { NOT_CONNECTED = "The bridge isn't connected to its network", INVENTORY_NOT_FOUND = "The bridge can't reach it. Is it on the same cable?" }
local function bridge(fn, ...)
  local list, at = storages()
  if not list[at] then return nil, "No RS or ME Bridge on the cable" end
  local ok, r, err = pcall(peripheral.call, list[at].name, fn, ...)
  if not ok then return nil, K.err(r) end
  if r == nil or err ~= nil then return nil, ERR[tostring(err)] or tostring(err or "The bridge didn't answer") end
  return r
end
local function hasItems(d) return d.m.list ~= nil and d.type ~= "magmator" and d.type ~= "thermo_gen" and d.kind ~= "ender" and d.kind ~= "cable" end
local function hasTanks(d) local i = INPUTS[d.type]; return i ~= nil and i[#i][1] == "tank" end
local function send(d, item, n)
  local got, err = bridge("exportItem", d.name, { name = item.name, nbtHash = item.nbtHash or "", count = n })
  if got == 0 then return nil, "It's full, or doesn't take that" end
  return got, err
end
-- one call moves one kind, so it goes on until nothing comes
local function takeOut(d)
  local n = 0
  for _ = 1, 8 do
    local got, err = bridge("importItem", d.name, {})
    if not got then return n > 0 and n or nil, err end
    if got == 0 then break end
    n = n + got
  end
  return n
end
local function isStorage(n) return peripheral.hasType(n, "rs_bridge") or peripheral.hasType(n, "me_bridge") end
-- everything that can be on the other end of a fluid move
local function ends(d)
  local out = {}
  if app.T and app.T.moveFluid then
    for _, s in ipairs((storages())) do out[#out + 1] = { key = s.name, text = s.text, color = C.blue, tip = { s.text, s.name } } end
  end
  for _, tankFirst in ipairs { true, false } do
    for _, n in ipairs(ORDER) do
      local x = DEV[n]
      if x ~= d and hasTanks(x) and (x.kind == "tank") == tankFirst then local t, c = stateOf(x); out[#out + 1] = { key = n, text = labelOf(x), item = x.icon, color = c, tip = { labelOf(x), t, n } } end
    end
  end
  for _, n in ipairs(peripheral.getNames()) do
    if not DEV[n] and not isStorage(n) and peripheral.hasType(n, "fluid_storage") then out[#out + 1] = { key = n, text = K.pretty(n), color = C.dim, tip = { K.pretty(n), n } } end
  end
  return out
end
local function endName(key)
  if DEV[key] then return labelOf(DEV[key]) end
  for _, s in ipairs((storages())) do if s.name == key then return s.text end end
  return K.pretty(key)
end
local function moveFluid(from, to, name, n)
  local ok, r
  if app.T and app.T.moveFluid then ok, r = pcall(app.T.moveFluid, from, to, { name = name, amount = n })
  else ok, r = pcall(peripheral.call, from, "pushFluid", to, n, name) end
  if ok then return tonumber(r) or 0 end
  return nil, K.err(r)
end
-- "2500 xp juice", "10k", "water" -> amount or nil, words or nil
local function parseWant(text)
  local n, words
  for w in tostring(text or ""):lower():gsub(",", ""):gmatch("%S+") do
    local num, unit = w:match("^(%d+%.?%d*)([km]?)$")
    if num and not n then n = math.floor(tonumber(num) * (unit == "k" and 1e3 or unit == "m" and 1e6 or 1))
    else words = words and (words .. " " .. w) or w end
  end
  return n, words
end
local function findFluid(from, words)
  local names, best = {}, nil
  if DEV[from] then quick { DEV[from] }; for _, t in ipairs(tanksOf(DEV[from])) do names[#names + 1] = t.name end
  else
    local ok, l = pcall(peripheral.call, from, isStorage(from) and "getFluids" or "tanks")
    for _, x in pairs(ok and type(l) == "table" and l or {}) do if type(x) == "table" and x.name then names[#names + 1] = x.name end end
  end
  for _, id in ipairs(names) do
    local nice = K.pretty(id):lower()
    if id == words or nice == words then return id end
    if not best and (nice:find(words, 1, true) or id:find(words, 1, true)) then best = id end
  end
  return best
end
local function kept(d, dir) for i, m in ipairs(cfg.keep[d.name] or {}) do if (m.to == d.name) == (dir == "fill") then return i, m end end end
local function keepMoving()
  for name, list in pairs(cfg.keep) do if DEV[name] then for _, m in ipairs(list) do moveFluid(m.from, m.to, m.name) end end end
end
-- what the storage holds: { [id] = count }, asked again after age seconds
local STOCK, stockAt
local function stock(age)
  if STOCK and os.clock() - stockAt < (age or 20) then return STOCK end
  local l, err = bridge("getItems", {})
  if not l then return nil, err end
  STOCK, stockAt = {}, os.clock()
  for _, i in pairs(l) do if i.name then STOCK[i.name] = (STOCK[i.name] or 0) + (i.count or 0) end end
  return STOCK
end

---------------------------------------------------------------- keeping machines filled
local WHYFEED = {}                -- machine -> what storage has run out of
local function choicesFor(d, key) if key == "tank" then return FLUIDS[d.type] or FLUIDS.other end; if key == "fuel" and d.type == "furnator" then return COAL end return CHOICES[key] end
local function fluidSource(d, fluid)
  if app.T and app.T.moveFluid then
    for _, s in ipairs((storages())) do
      local ok, l = pcall(peripheral.call, s.name, "getFluids")
      for _, x in pairs(ok and type(l) == "table" and l or {}) do if type(x) == "table" and x.name == fluid and (x.count or x.amount or 0) > 0 then return s.name end end
    end
  end
  for _, n in ipairs(peripheral.getNames()) do
    if not DEV[n] and not isStorage(n) and peripheral.hasType(n, "fluid_storage") then
      local ok, l = pcall(peripheral.call, n, "tanks")
      for _, x in pairs(ok and type(l) == "table" and l or {}) do if type(x) == "table" and x.name == fluid and (x.amount or 0) > 0 then return n end end
    end
  end
end
-- tops one machine up to cfg.top per slot, and its tank
local function feedOne(d)
  local f = cfg.feed[d.name]
  if not f or not d.st or d.st.built == false or d.dup then return 0 end
  local sent, why = 0, nil
  for _, i in ipairs(INPUTS[d.type] or {}) do
    local key, want = i[1], f[i[1]]
    if want and key == "tank" then
      local t = d.st.tank
      if t and t.amount < t.capacity * 0.75 and (t.amount == 0 or t.fluid and t.fluid.name == want) then
        local from = fluidSource(d, want)
        local got = from and moveFluid(from, d.name, want, t.capacity - t.amount)
        if (got or 0) == 0 and t.amount < 100 then why = why or "no " .. K.pretty(want):lower() .. " left" end
        sent = sent + ((got or 0) > 0 and 1 or 0)
      end
    elseif want then
      local n, it = inSlot(d, i[3])
      if n < cfg.top and (n == 0 or it.name == want) then
        local got, err = bridge("exportItem", d.name, { name = want, nbtHash = "", count = cfg.top - n })
        if (got or 0) > 0 then sent = sent + got elseif n == 0 then why = why or (got == 0 and "no " .. K.pretty(want):lower() .. " left" or err) end
      end
    end
  end
  WHYFEED[d.name] = why
  return sent
end
local function feedAll()
  local list = {}
  for name in pairs(cfg.feed) do if DEV[name] then list[#list + 1] = DEV[name] end end
  if #list == 0 then return 0 end
  quick(list)
  local n = 0
  for _, d in ipairs(list) do n = n + feedOne(d) end
  return n
end
-- the best thing storage has for each input
local function bestFeed(d)
  local have, err = stock(3)
  if not have then return nil, err end
  local f, missing = {}, {}
  for _, i in ipairs(INPUTS[d.type] or {}) do
    local key = i[1]
    for _, id in ipairs(choicesFor(d, key)) do if not f[key] and (key == "tank" and fluidSource(d, id) or key ~= "tank" and (have[id] or 0) > 0) then f[key] = id end end
    if not f[key] then missing[#missing + 1] = i[2]:lower() end
  end
  return f, missing
end

---------------------------------------------------------------- the energizing orb
local function recipesOf(d, text)
  local r, err = call(d, "getRecipes", text ~= "" and text or nil)
  if type(r) ~= "table" then return {}, 0, err end
  return r.recipes, r.total
end
local function recipeName(r) return (r.output.count > 1 and r.output.count .. "x " or "") .. (r.output.displayName or K.pretty(r.output.name)) end
-- the ingredients of one craft as { {id=, n=, have=} }. Of several items that fit, the one storage has most of.
local function parts(r, have)
  local out, used = {}, {}
  for _, i in ipairs(r.inputs) do
    local best
    for _, id in ipairs(i.items or {}) do if not best or (have[id] or 0) - (used[id] or 0) > (have[best] or 0) - (used[best] or 0) then best = id end end
    if best then
      out[#out + 1] = { id = best, n = i.count or 1, have = math.max(0, (have[best] or 0) - (used[best] or 0)), many = #i.items > 1 }
      used[best] = (used[best] or 0) + (i.count or 1)
    end
  end
  return out
end
-- An orb gives back only its result, never what was put in, so nothing goes in unless storage has all of it.
local function fillOrb(d, r)
  local have, err = stock(1)
  if not have then return nil, err end
  local list, jobs, bad = parts(r, have), {}, nil
  for _, p in ipairs(list) do if p.have < p.n then return nil, "Needs " .. p.n .. " " .. K.pretty(p.id) end end
  for _, p in ipairs(list) do
    jobs[#jobs + 1] = function() local got, e = bridge("exportItem", d.name, { name = p.id, nbtHash = "", count = p.n }); if (got or 0) < p.n then bad = e or K.pretty(p.id) .. " didn't fit" end end
    have[p.id] = (have[p.id] or 0) - p.n
  end
  K.together(jobs)                 -- side by side, so it all arrives in the same tick
  if bad then return nil, bad end
  return true
end
local function jobName(j) return j.title or K.pretty(j.item) end
local function runOrbs()
  local list = {}
  for name in pairs(cfg.jobs) do if DEV[name] then list[#list + 1] = DEV[name] end end
  if #list == 0 then return end
  quick(list)
  for _, d in ipairs(list) do
    local j = cfg.jobs[d.name]
    if j and d.st then
      local was = j.why
      local out, err = inSlot(d, 1), nil
      if out > 0 then
        local got
        got, err = takeOut(d)
        if (got or 0) > 0 then d.st.items[1] = nil; if STOCK then STOCK[j.item] = (STOCK[j.item] or 0) + got end
        else err = err or "Storage is full" end
      end
      if err then j.why = err
      elseif not next(d.st.items) then
        if j.left and j.left <= 0 then
          cfg.jobs[d.name] = nil; save(); say(labelOf(d) .. " is done: " .. jobName(j))
        else
          local have = stock(5)
          if j.n and have and (have[j.item] or 0) >= j.n then j.why = nil
          else
            local ok, e = fillOrb(d, j)
            j.why = not ok and (e or "Can't fill it") or nil
            if ok and j.left then j.left = j.left - 1; save() end
          end
        end
      elseif not d.st.making and not d.st.active and d.st.recipe == nil then
        j.why = j.odd and "Wrong items inside" or was       -- only after a second look: they may still be arriving
        j.odd = true
      end
      if d.st.making or not next(d.st.items) then j.odd = nil; if d.st.making then j.why = nil end end
    end
  end
end

---------------------------------------------------------------- the details panel
local PANES = {}                  -- by tab: { pane, sel=, view="info"|"set"|"sides"|"feed"|"items"|"tanks"|"recipe", opt=, other=, rec=, recs=, asking= }
local function selected(P)
  local d = P.sel and DEV[P.sel]
  if d and d.tab == P.tab then return d end
end
local function editTarget(P)
  if P.view == "items" then return "search" elseif P.view == "tanks" then return "amount" elseif P.view == "sides" then return nil end
  if P.view == "recipe" then return P.asking or "recipes" end
  if P.view == "feed" then return P.opt and "feed" or nil end
  if P.opt then for _, o in ipairs(P.options or {}) do if o.id == P.opt then return o end end end
  if P.view == "set" then return nil end
  return "name"
end
local function currentRecipe(P) for _, r in ipairs(P.recs or {}) do if r.id == P.rec then return r end end end
local function tankLines(d, lines)
  for _, t in ipairs(tanksOf(d)) do
    local what = t.amount > 0 and (t.text or K.pretty(t.name)) or "Empty"
    local full = short(t.amount) .. (t.capacity and "/" .. short(t.capacity) or "")
    lines[#lines + 1] = { bar = t.capacity and t.capacity > 0 and t.amount / t.capacity or 0, color = 0x3E7BD6, text = fit((t.role and t.role .. " " or "") .. what, (18 - #full) * 6) .. " " .. full,
      tip = { (t.role and t.role .. ": " or "") .. what, short(t.amount) .. (t.capacity and " of " .. short(t.capacity) or "") .. " mB" } }
  end
end

-- how much of its best output a reactor gives, and what would help
local function reactorHints(d)
  local s, tip = d.st, {}
  if s.maxGeneration and s.active then tip[1] = short(s.generation) .. " of " .. short(s.maxGeneration) .. " FE/t" end
  local water, cold = s.tank and s.tank.amount > 0, partOf(s.solidCoolant) > 0 or inSlot(d, 5) > 0
  if (s.temperature or 0) > 150 and not (water and cold) then
    tip[#tip + 1] = "Heat costs power and fuel."
    tip[#tip + 1] = not cold and "Add dry ice or blue ice" .. (water and "." or " and water.") or "Add water: ice only cools with water."
  end
  if s.fuel and partOf(s.fuel) < 0.85 then tip[#tip + 1] = "More uraninite: a full core gives the most." end
  if partOf(s.redstone) == 0 and inSlot(d, 4) == 0 then tip[#tip + 1] = "Redstone: +40% power, a bit more heat." end
  if partOf(s.carbon) == 0 and inSlot(d, 3) == 0 then tip[#tip + 1] = "Coal: +20% power, a bit more heat." end
  if s.fuelPerTick and s.fuelPerTick > 0 then tip[#tip + 1] = "Burns " .. short(math.floor(s.fuelPerTick * 720 * 10) / 10) .. " uraninite an hour" end
  return tip
end
local function partLine(d, name, p, slot, tip)
  local n, it = inSlot(d, slot)
  local none = partOf(p) == 0 and n == 0
  local text = name .. ": " .. (none and "none" or n > 0 and n .. " left" or "last one")
  return { text = text, color = none and C.dim or C.text, tip = { text, it and (it.displayName or K.pretty(it.name)) or nil, partOf(p) > 0 and "The one in use is at " .. pct(partOf(p)) or nil, tip } }
end
local function infoOf(d)
  local l, s = {}, d.st
  if not s then return { { text = "Is it still there?", color = C.dim } } end
  if s.built == false then return { { text = "Not a whole reactor", color = C.warn, tip = "It builds itself when placed with 36 blocks in the inventory" } } end
  local have, max = energyOf(d)
  if have and max > 0 then
    l[#l + 1] = { bar = have / max, color = have / max < 0.1 and 0xCC4C4C or 0x57A64E, text = short(have) .. "/" .. short(max) .. " FE", tip = { short(have) .. " of " .. short(max) .. " FE stored" } }
  end
  local gen = genOf(d)
  if d.kind == "reactor" then
    local tip = reactorHints(d)
    if s.maxGeneration then
      l[#l + 1] = { bar = gen / math.max(1, s.maxGeneration), color = gen < s.maxGeneration * 0.5 and 0xD9902F or 0x57A64E, text = "Power " .. pct(gen / math.max(1, s.maxGeneration)), tip = tip }
    end
    l[#l + 1] = { bar = partOf(s.fuel), color = 0x4F9E4F, text = "Fuel " .. pct(partOf(s.fuel)) .. (inSlot(d, 2) > 0 and " +" .. inSlot(d, 2) or ""), tip = { "Uraninite in the core: " .. pct(partOf(s.fuel)), inSlot(d, 2) .. " more waiting in the slot" } }
    local t = s.temperature or 0
    l[#l + 1] = { bar = t / 1000, color = t > 500 and 0xCC4C4C or t > 150 and 0xD9902F or 0x3E7BD6, text = "Heat " .. math.floor(t) .. " C", tip = #tip > 0 and tip or "Cool, as it should be. A Powah reactor can't blow up." }
    l[#l + 1] = partLine(d, "Coal", s.carbon, 3, "Gives 20% more power")
    l[#l + 1] = partLine(d, "Redstone", s.redstone, 4, "Gives 40% more power")
    local cold, it = inSlot(d, 5)
    local water = s.tank and s.tank.amount > 0
    local using = partOf(s.solidCoolant) > 0
    l[#l + 1] = { text = water and (cold > 0 and "Ice: " .. cold .. " left" or using and "Ice: last one" or "Ice: none") or "No water inside", color = water and (cold > 0 or using) and C.text or C.warn,
      tip = { water and "Water: yes, it isn't used up" or "Without water, ice doesn't cool", "Coolant: " .. (cold > 0 and cold .. " " .. (it.displayName or K.pretty(it.name)) or using and "the last one is in use" or "none") } }
    return l
  end
  if d.tier == "creative" then return { { text = "Never runs out", color = C.good } } end
  if d.kind == "gen" then
    if s.maxGeneration then l[#l + 1] = { text = gen > 0 and "Makes " .. short(gen) .. " FE/t" or "Up to " .. short(s.maxGeneration) .. " FE/t", color = gen > 0 and C.good or C.dim, tip = { "Now " .. short(gen) .. " FE/t", d.type ~= "thermo_gen" and "At most " .. short(s.maxGeneration) .. " FE/t" or nil } } end
    if d.type == "furnator" then
      local n, it = inSlot(d, 2)
      l[#l + 1] = { bar = partOf(s.fuel), color = 0xD9902F, text = "Burning " .. pct(partOf(s.fuel)) }
      l[#l + 1] = { text = n > 0 and n .. " " .. K.pretty(it.name) or "No fuel waiting", color = n > 0 and C.text or C.warn }
    end
    tankLines(d, l)
    if d.type == "thermo_gen" and s.heat then l[#l + 1] = { text = s.heat > 0 and "Heat below: " .. s.heat or "No heat below", color = s.heat > 0 and C.text or C.bad, tip = { "Put a hot block under it:", "magma block 800, lava 1000,", "Block of Blazing Crystal 2800" } } end
    if d.type == "solar_panel" then
      l[#l + 1] = { text = s.lensOfEnder and "Has a Lens of Ender" or s.canSeeSky and "Sees the sky" or "No sky above it", color = (s.lensOfEnder or s.canSeeSky) and C.text or C.bad, tip = "With a Lens of Ender it works under a roof" }
      if s.daylight ~= nil then l[#l + 1] = { text = s.daylight and "Daylight" or "Night or rain", color = C.dim } end
    end
  elseif d.kind == "cell" or d.kind == "ender" then
    if d.net then
      local n = d.net
      l[#l + 1] = { text = math.abs(n) < 1 and "Steady" or signed(n) .. " FE/t", color = n < -1 and C.warn or C.good, tip = "In minus out, over the last 10 seconds" }
      if math.abs(n) >= 1 and (max or 0) > 0 then l[#l + 1] = { text = n > 0 and "Full in " .. K.time((max - have) / n / 20) or "Empty in " .. K.time(have / -n / 20), color = C.dim } end
    end
    if s.channel then l[#l + 1] = { text = "Channel " .. s.channel + 1 .. " of " .. tostring(s.maxChannels), color = d.shared and C.blue or nil, tip = "Everything of one owner on the same channel shares its power" } end
    if s.owner then l[#l + 1] = { text = "Owner: " .. s.owner, color = C.dim } end
    if d.kind == "ender" and (max or 0) == 0 then l[#l + 1] = { text = "Put a cell in it", color = C.warn, tip = "A channel holds nothing until you put Energy Cells into an Ender Cell" } end
  elseif d.kind == "orb" then
    if s.making then
      l[#l + 1] = { bar = s.progress or 0, color = 0x57A64E, text = pct(s.progress) .. " " .. (s.making.displayName or K.pretty(s.making.name)), tip = { "Making " .. s.making.count .. " " .. (s.making.displayName or s.making.name), "Takes " .. short(s.energyNeeded) .. " FE" } }
    end
    local n, it = inSlot(d, 1)
    if n > 0 then l[#l + 1] = { text = "Done: " .. n .. " " .. (it.displayName or K.pretty(it.name)), color = C.good } end
    local inside, tip = 0, { "Inside:" }
    for i = 2, 7 do local x, y = inSlot(d, i); if x > 0 then inside = inside + x; tip[#tip + 1] = y.displayName or K.pretty(y.name) end end
    if inside > 0 then l[#l + 1] = { text = inside .. (inside == 1 and " item inside" or " items inside"), tip = tip } end
    if s.rods then l[#l + 1] = { text = s.rods == 0 and "No rods" or s.rods .. (s.rods == 1 and " rod" or " rods"), color = s.rods == 0 and C.bad or C.text, tip = "Energizing Rods within 4 blocks give it power" } end
    if (s.rods or 0) > 0 then l[#l + 1] = { text = short(s.rodEnergy) .. " FE in rods", color = s.rodEnergy == 0 and C.bad or C.dim } end
    local j = cfg.jobs[d.name]
    if j then
      l[#l + 1] = { text = j.n and "Keeps " .. short(j.n) .. " " .. jobName(j) or j.left .. " more to make", color = C.blue, tip = { jobName(j), "Recipes, Stop ends it" } }
      if j.why then l[#l + 1] = { text = j.why, color = C.warn } end
    end
    if s.basic then l[#l + 1] = { text = "Recipes: not yet", color = C.warn, tip = NEEDS } end
  elseif d.kind == "rod" then l[#l + 1] = { text = s.linked == false and "No orb within 4" or "Powers an orb", color = s.linked == false and C.warn or C.dim }
  elseif d.type == "player_transmitter" then
    local n, it = inSlot(d, 1)
    l[#l + 1] = { text = n > 0 and (it.displayName or K.pretty(it.name)) or "No Binding Card", color = n > 0 and C.text or C.warn, tip = "Charges what the bound player carries" }
  elseif d.type == "energy_discharger" then
    local n = 0
    for i = 1, 7 do n = n + inSlot(d, i) end
    l[#l + 1] = { text = n .. " of 7 slots used", tip = "Takes the power out of charged items" }
  elseif d.type == "energy_hopper" then l[#l + 1] = { text = "Charges the chest", color = C.dim, tip = "Charges the items in the inventory it points at" }
  elseif d.kind == "cable" then l[#l + 1] = { text = "One cable block", color = C.dim, tip = "Turned off, no power enters the cable at this block" } end
  local f = cfg.feed[d.name]
  if f then l[#l + 1] = { text = WHYFEED[d.name] and K.pretty(WHYFEED[d.name]) or "Kept filled", color = WHYFEED[d.name] and C.warn or C.blue, tip = WHYFEED[d.name] and "Storage can't fill it: " .. WHYFEED[d.name] or "From your storage, see Feed" } end
  if cfg.auto[d.name] then l[#l + 1] = { text = "Follows storage", color = C.blue } end
  if s.redstoneMode == "on" or s.redstoneMode == "off" then l[#l + 1] = { text = "Runs: " .. RNAMES[s.redstoneMode], color = C.dim } end
  if #l == 0 then l[1] = { text = "Nothing to show", color = C.dim } end
  return l
end

local SIDES = { "north", "south", "east", "west", "up", "down" }
local IONAMES = { all = "In and out", extract = "Out", receive = "In", none = "Closed" }
local function drawDetail(P)
  local p, d = P.pane, selected(P)
  P.options = {}
  if not d then
    p:head(#(p.list or {}) > 0 and "Pick one" or "", ""); p:lines({}); p:editor(nil); P.acts = {}; return p:acts({})
  end
  local lines, acts = {}, {}
  local text, color = stateOf(d)
  local title = labelOf(d)
  if P.view == "sides" then
    P.modes = call(d, "getSideModes")
    if type(P.modes) ~= "table" then P.view = "info"; return drawDetail(P) end
    P.sides = {}
    for _, s in ipairs(SIDES) do if P.modes[s] then P.sides[#P.sides + 1] = s end end
    for i, s in ipairs(P.sides) do
      lines[i] = { opt = true, text = K.pretty(s) .. ": " .. (IONAMES[P.modes[s]] or P.modes[s]), tip = { "Click for the next one, shift: all sides.", "Out: gives power to the block there.", "In: takes power from there." } }
    end
    acts = { { "back", "Back" } }
  elseif P.view == "set" then
    P.options = optionsOf(d)
    for i = 1, K.LINES do
      local o = P.options[i]
      if o then
        local v = showOption(o, d)
        local tip = { o.text .. ": " .. v }
        for _, t in ipairs(type(o.tip) == "table" and o.tip or K.wrap(o.tip or "", 240)) do tip[#tip + 1] = t end
        tip[#tip + 1] = o.step and "Click, then change it below" or "Shift-click: the same for every " .. d.base
        lines[i] = { opt = true, text = (P.opt == o.id and ">" or "") .. o.text .. ": " .. v, tip = tip }
      end
    end
    if #lines == 0 then lines[1] = { text = ADDON and "Nothing to set here" or "Needs CC Machines", color = ADDON and C.dim or C.warn, tip = not ADDON and NEEDS or nil } end
    acts = { { "back", "Back" } }
  elseif P.view == "feed" then
    local f = cfg.feed[d.name] or {}
    for i, x in ipairs(INPUTS[d.type]) do
      lines[i] = { opt = true, text = (P.opt == x[1] and ">" or "") .. x[2] .. ": " .. (f[x[1]] and K.pretty(f[x[1]]) or "off"),
        tip = { x[2] .. ": " .. (f[x[1]] or "off"), "Click for the next thing storage has,", "or type an item below.", x[3] and "Kept at " .. cfg.top .. " in its slot." or "The tank is kept full.", "Shift-click: the same for every " .. d.base } }
    end
    if WHYFEED[d.name] then lines[#lines + 1] = { text = K.pretty(WHYFEED[d.name]), color = C.warn } end
    acts = { { "back", "Back" }, { "best", "Best", tip = { "Picks the best thing storage has for each,", "and keeps it filled." } }, next(f) and { "nofeed", "Stop", tip = "Stops filling it. What's inside stays" } or nil }
  elseif P.view == "items" then
    local list, at = storages()
    lines[1] = { opt = true, text = "Storage: " .. (list[at] and list[at].text or "none"), off = #list < 2, tip = list[at] and "Which storage to use" or "Needs an RS Bridge or ME Bridge on the cable" }
    local k = 0
    for i = 1, 7 do
      local n, it = inSlot(d, i)
      if n > 0 and k < 6 then k = k + 1; lines[#lines + 1] = { text = n .. " " .. (it.displayName or K.pretty(it.name)) } end
    end
    if k == 0 then lines[2] = { text = "Nothing inside", color = C.dim } end
    acts = { { "back", "Back" }, { "take", d.kind == "orb" and "Collect" or "Take out", tip = d.kind == "orb" and "Puts the result in storage" or "Everything in its slots goes back to storage" }, hasTanks(d) and { "tanks", "Tanks", tip = "Fill and empty its tank" } or nil }
  elseif P.view == "tanks" then
    tankLines(d, lines)
    for _, dir in ipairs { "fill", "empty" } do
      local _, m = kept(d, dir)
      if m then lines[#lines + 1] = { text = (dir == "fill" and "Full from " or "Empties to ") .. endName(dir == "fill" and m.from or m.to), color = C.blue, tip = { "Every 5 seconds.", "Shift-click " .. (dir == "fill" and "Fill" or "Empty") .. " to stop" } } end
    end
    local other = P.other and endName(P.other) or "?"
    acts = { { "back", "Back" }, { "fill", "Fill", tip = { "From " .. other .. " into this.", "Shift-click: keep it full, every 5 seconds" } },
      { "empty", "Empty", tip = { "From this into " .. other .. ".", "Shift-click: keep it empty, every 5 seconds" } } }
  elseif P.view == "recipe" then
    local r, j = currentRecipe(P), cfg.jobs[d.name]
    if r then
      title, text, color = recipeName(r), short(r.energy) .. " FE", C.dim
      local have = stock(20) or {}
      for _, x in ipairs(parts(r, have)) do
        lines[#lines + 1] = { text = x.n .. " " .. K.pretty(x.id), color = x.have >= x.n and C.text or C.bad, tip = { x.n .. " " .. K.pretty(x.id), "Storage has " .. short(x.have), x.many and "Other items fit too" or nil } }
      end
      lines[#lines + 1] = { text = "You have " .. short(have[r.output.name] or 0), color = C.dim, tip = "How many of the result are in storage" }
    else title, text, color = labelOf(d), P.recs and #P.recs > 0 and "Pick a recipe" or "No recipes found", C.dim end
    if j then lines[#lines + 1] = { text = j.why or j.n and "Keeps " .. short(j.n) .. " " .. jobName(j) or j.left .. " more " .. jobName(j), color = j.why and C.warn or C.blue } end
    acts = { { "back", "Back" }, r and { "craft", P.asking == "crafts" and "Search" or "Craft..", tip = "Then type how many times" } or nil,
      r and { "keepn", P.asking == "stock" and "Search" or "Keep..", tip = "Then type how many storage should always have" } or nil, j and { "stop", "Stop", tip = "The orb finishes what it's doing" } or nil }
  else
    lines = infoOf(d)
    if canPower(d) then acts[1] = { "power", isOff(d) and "Turn on" or "Turn off", tip = "Shift-click: every " .. d.base .. " at once" } end
    if INPUTS[d.type] and not d.dup and d.st and d.st.built ~= false then acts[#acts + 1] = { "feed", "Feed", tip = "Keep it filled from storage" } end
    if d.m.getRecipes then acts[#acts + 1] = { "recipe", "Recipes", tip = "Make things in the orb from storage" } end
    if hasItems(d) and #(storages()) > 0 and not d.dup and (INPUTS[d.type] or d.kind == "orb" or d.kind == "other") then acts[#acts + 1] = { "items", "Items", tip = "Put items in from storage, or take them out" }
    elseif hasTanks(d) and not d.dup and d.st and d.st.built ~= false then acts[#acts + 1] = { "tanks", "Tanks", tip = "Fill and empty its tank" } end
    local set, sides = #optionsOf(d) > 0 and not d.dup, d.st and d.m.setSideMode and d.st.built ~= false and d.kind ~= "orb" and not d.dup
    if set then acts[#acts + 1] = { "set", "Settings", tip = sides and #acts == 3 and "Redstone, rules and sides" or nil } end
    if sides and #acts < 4 then acts[#acts + 1] = { "sides", "Sides", tip = "Which side takes or gives power" } end
  end
  if P.view == "set" and d.m.setSideMode and d.kind ~= "orb" then acts[#acts + 1] = { "sides", "Sides", tip = "Which side takes or gives power" } end
  p:head(title, text, color)
  p:lines(lines)
  local a, i = {}, 0
  P.acts = {}
  for k = 1, 5 do local x = acts[k]; if x and i < 4 then i = i + 1; a[i] = { text = x[2], tip = x.tip }; P.acts[i] = x[1] end end
  p:acts(a)
  local e = editTarget(P)
  if e == "name" then p:editor { hint = "New name", tip = { "Type a name for it and press Enter.", "Empty: back to the normal name." } }
  elseif e == "search" then p:editor { hint = "Search..", ok = false, tip = "Finds items in storage. @mod works too." }
  elseif e == "amount" then p:editor { hint = "All", ok = false, tip = { "How much, in mB. Empty: as much as fits.", "Add a name to pick a fluid: 5000 water" } }
  elseif e == "recipes" then p:editor { hint = "Search..", tip = { "What it makes or needs, then Enter: steel", (P.total or 0) > #(P.recs or {}) and "Showing " .. #P.recs .. " of " .. P.total .. " recipes" or nil } }
  elseif e == "crafts" then p:editor { hint = "Times", tip = "How many times to craft it, then Enter" }
  elseif e == "stock" then p:editor { hint = "How many", tip = { "It crafts until storage has this many,", "and again whenever it drops below." } }
  elseif e == "feed" then p:editor { hint = "Item", tip = { "Another item, then Enter: charcoal", "or mod:item" } }
  elseif e then p:editor { hint = e.text, steps = true, tip = { e.text, e.min .. " to " .. e.max } }
  else p:editor(nil) end
end

local EMPTY = { [REACTOR] = "No reactors", [GEN] = "No generators", [STORE] = "No cells", [ORB] = "Nothing" }
local RANK = { orb = 1, rod = 2, other = 3, cable = 4, cell = 1, ender = 2 }
local function drawList(P)
  local list = {}
  for _, name in ipairs(ORDER) do local d = DEV[name]; if d.tab == P.tab then list[#list + 1] = d end end
  table.sort(list, function(a, b)
    local ra, rb = (RANK[a.kind] or 9) + (a.dup and 0.5 or 0), (RANK[b.kind] or 9) + (b.dup and 0.5 or 0)
    if ra ~= rb then return ra < rb end
    local x, y = labelOf(a):lower(), labelOf(b):lower()
    local xs, xn = x:match("^(.-)(%d*)$"); local ys, yn = y:match("^(.-)(%d*)$")
    if xs ~= ys then return xs < ys end
    if xn ~= yn then return (tonumber(xn) or 0) < (tonumber(yn) or 0) end
    return a.name < b.name
  end)
  if not selected(P) then P.sel = list[1] and list[1].name; P.view, P.opt, P.asking = "info", nil, nil end
  if P.view == "tanks" then
    local l, there = ends(selected(P)), false
    for _, e in ipairs(l) do if e.key == P.other then there = true end end
    if not there then P.other = l[1] and l[1].key end
    return P.pane:rows(l, P.other, "Nothing else")
  elseif P.view == "recipe" then
    local rows, have = {}, stock(20) or {}
    for _, r in ipairs(P.recs or {}) do
      local ok = true
      for _, x in ipairs(parts(r, have)) do if x.have < x.n then ok = false end end
      rows[#rows + 1] = { key = r.id, text = recipeName(r), item = r.output.name, color = ok and C.good or C.dim, tip = { recipeName(r), ok and "Storage has everything" or "Something is missing", r.id } }
    end
    return P.pane:rows(rows, P.rec, "No recipes")
  end
  local rows = {}
  for _, d in ipairs(list) do
    local t, c = stateOf(d)
    local name, no = labelOf(d):match("^(.-)( ?%d*)$")          -- keep the number when the name is cut
    local room = d.name == P.sel and 15 or 16
    if #name + #no > room then name = fit(name, (room - #no) * 6) end
    local tip = { labelOf(d), t, d.name }
    if d.st and d.st.pos then tip[4] = "at " .. d.st.pos.x .. " " .. d.st.pos.y .. " " .. d.st.pos.z end
    rows[#rows + 1] = { key = d.name, text = name .. no, item = d.icon, color = c, tip = tip }
  end
  P.pane:rows(rows, P.sel, EMPTY[P.tab])
end
local function shownDevs(P)
  local o, sel, had = {}, selected(P), false
  for _, k in ipairs(P.pane:shown()) do if DEV[k] then o[#o + 1] = DEV[k]; if DEV[k] == sel then had = true end end end
  if sel and not had then o[#o + 1] = sel end
  return o
end
local function prefill(P)
  if not selected(P) then return end
  local e, v = editTarget(P), ""
  if type(e) == "table" and e.step then v = e.get(selected(P)) or "" end
  P.pane:value(v)
end
-- the storage in the item grid; asked again every 10 seconds, or at once after moving something
local function fillGrid(P)
  if P.fedAt and os.clock() - P.fedAt < 10 then return end
  local items, err = bridge("getItems", {})
  app:flush()                      -- the grid has to be on the terminal before it can be filled
  app.T.setItems(P.pane.id .. "grid", items or {})
  P.fedAt = os.clock()
  if err then say(err, C.bad) end
end
local function redraw(P, fill)
  if not selected(P) then P.view = "info" end
  P.pane:cover(P.view == "items", #storages() == 0 and "No storage" or "Nothing found")
  drawList(P)
  quick(shownDevs(P))
  drawDetail(P)
  drawList(P)
  if P.view == "items" then fillGrid(P) else P.fedAt = nil end
  if fill then prefill(P) end
end

---------------------------------------------------------------- storage rule and alerts
local function battery()
  local have, max, net, n = 0, 0, nil, 0
  for _, kind in ipairs { "cell", "ender" } do for _, d in ipairs(allDevs(kind)) do
    local e = d.st and d.st.energy
    if e and not d.dup and not d.shared and d.tier ~= "creative" and (e.capacity or 0) > 0 then have, max, n = have + e.stored, max + e.capacity, n + 1; if d.net then net = (net or 0) + d.net end end
  end end
  if n > 0 then return { n = n, have = have, max = max, fill = have / max, net = net } end
end
local function makers() local o = allDevs("reactor"); for _, d in ipairs(allDevs("gen")) do o[#o + 1] = d end return o end
local function batteryRule()
  local want, any = {}, false
  for _, d in ipairs(makers()) do if cfg.auto[d.name] or cfg.held[d.name] then want[#want + 1] = d; any = true end end
  if not any then return end
  for _, k in ipairs { "cell", "ender" } do for _, d in ipairs(allDevs(k)) do want[#want + 1] = d end end
  quick(want)
  local b = battery()
  for _, d in ipairs(makers()) do
    local name = d.name
    local f = b and b.fill * 100
    if cfg.held[name] and d.st and not isOff(d) then cfg.held[name] = nil; save()       -- somebody turned it on by hand
    elseif cfg.held[name] and d.st and (not cfg.auto[name] or f and f <= cfg.lo) then
      if power(d, true) then cfg.held[name] = nil; save(); say(labelOf(d) .. " started" .. (f and ", storage " .. math.floor(f) .. "%" or "")) end
    elseif cfg.auto[name] and not cfg.held[name] and f and f >= cfg.hi and canPower(d) and not isOff(d) then
      if power(d, false) then cfg.held[name] = true; save(); say(labelOf(d) .. " stopped, storage " .. math.floor(f) .. "%", C.warn) end
    end
  end
end

local alerts, told, waiting = {}, {}, {}
local function findAlerts()
  local out = {}
  for _, d in ipairs(allDevs()) do
    if d.seen and not d.dup then
      local t, c, g = stateOf(d)
      if g == "stuck" then out[#out + 1] = { key = d.name .. t, text = labelOf(d) .. ": " .. t:lower(), color = c }
      elseif WHYFEED[d.name] and cfg.feed[d.name] and not isOff(d) then out[#out + 1] = { key = d.name .. "feed", text = labelOf(d) .. ": " .. WHYFEED[d.name], color = C.warn }
      elseif d.kind == "reactor" and d.st.active and (d.st.temperature or 0) > 500 then out[#out + 1] = { key = d.name .. "hot", text = labelOf(d) .. ": hot, loses power", color = C.warn } end
    end
  end
  local b = battery()
  if b and b.fill < 0.05 then table.insert(out, 1, { key = "bank", text = "Energy storage almost empty", color = C.bad }) end
  table.sort(out, function(x, y) if (x.color == C.bad) ~= (y.color == C.bad) then return x.color == C.bad end return x.text < y.text end)
  alerts = out
  app:set("count", { text = #out == 0 and "" or #out .. (#out == 1 and " alert" or " alerts"), color = #out > 0 and out[1].color or C.dim })
end
-- chat: only problems that are still there at the next look, and each once until it is solved
local function chatAlerts()
  local now, new = {}, {}
  for _, a in ipairs(alerts) do
    now[a.key] = true
    if waiting[a.key] and not told[a.key] then told[a.key] = true; new[#new + 1] = a.text end
  end
  for k in pairs(told) do if not now[k] then told[k] = nil end end
  waiting = now
  local box = K.names("chat_box")[1]
  if #new == 0 or not cfg.chat or not box then return end
  local text = #new > 3 and table.concat(new, ", ", 1, 3) .. " and " .. (#new - 3) .. " more" or table.concat(new, ", ")
  pcall(peripheral.call, box, "sendMessage", text, { prefix = "Powah" })
end

---------------------------------------------------------------- overview (tab 1) and settings (tab 6)
local GROUPS = { { "Reactors", { "reactor" } }, { "Generators", { "gen" } }, { "Storage", { "cell", "ender" } }, { "Orbs", { "orb" } }, { "Other", { "rod", "other", "cable" } } }
local ALERTS = 4
local function buildOverview()
  app:add { type = "bar", id = "o_bat", page = 1, x = 5, y = 22, w = 246, h = 13, value = 0, text = "", color = 0x57A64E }
  app:label("o_net", 1, 5, 39, 120, "", C.dim); app:label("o_time", 1, 129, 39, 122, "", C.dim)
  for i = 1, #GROUPS do
    local y = 56 + (i - 1) * 12
    app:add { type = "rect", id = "o_led" .. i, page = 1, x = 5, y = y, w = 3, h = 8, color = C.dim, visible = false }
    app:label("o_name" .. i, 1, 11, y, 62, ""); app:label("o_state" .. i, 1, 75, y, 176, "")
  end
  for i = 1, ALERTS do app:label("o_al" .. i, 1, 5, 119 + (i - 1) * 10, 246, "") end
  app:button("o_reactor", 1, 5, 161, 80, 13, "Reactors off", "Every reactor at once")
  app:button("o_gen", 1, 88, 161, 80, 13, "Gens off", "Every furnator, magmator, thermo and solar panel at once")
  app:button("o_feed", 1, 171, 161, 80, 13, "Feed now", "Fills everything that is set to be kept filled")
end
local function anyOn(kind) local n, on = 0, false; for _, d in ipairs(allDevs(kind)) do if canPower(d) then n = n + 1; if not isOff(d) then on = true end end end return on, n end
local function drawOverview()
  local b = battery()
  local made = 0
  for _, d in ipairs(makers()) do if not d.dup then made = made + genOf(d) end end
  if b then
    app:set("o_bat", { value = b.fill, text = short(b.have) .. " of " .. short(b.max) .. " FE (" .. pct(b.fill) .. ")", color = b.fill < 0.1 and 0xCC4C4C or b.fill < 0.3 and 0xD9902F or 0x57A64E })
    local n = b.net
    app:set("o_net", { text = not n and "Measuring.." or math.abs(n) < 1 and "Steady" or signed(n) .. " FE/t", color = n and n < -1 and C.warn or C.good, tooltip = "What goes into the cells minus what goes out" })
    app:set("o_time", { text = n and math.abs(n) >= 1 and (n > 0 and "Full in " .. K.time((b.max - b.have) / n / 20) or "Empty in " .. K.time(b.have / -n / 20)) or "" })
  else
    app:set("o_bat", { value = 0, text = "No Energy Cell on the cable" })
    app:set("o_net", { text = "", tooltip = NIL }); app:set("o_time", { text = "" })
  end
  local row = 0
  for _, g in ipairs(GROUPS) do
    local n, total, made2 = { on = 0, idle = 0, stuck = 0, off = 0 }, 0, 0
    for _, k in ipairs(g[2]) do for _, d in ipairs(allDevs(k)) do if not d.dup then
      local _, _, s = stateOf(d); n[s] = n[s] + 1; total = total + 1; made2 = made2 + genOf(d)
    end end end
    if total > 0 then
      row = row + 1
      local parts_ = { made2 > 0 and "+" .. short(made2) .. " FE/t" or nil }
      for _, k in ipairs { { "on", " on" }, { "stuck", " stuck" }, { "off", " off" }, { "idle", " idle" } } do if n[k[1]] > 0 then parts_[#parts_ + 1] = n[k[1]] .. k[2] end end
      local text = table.concat(parts_, ", ")
      local color = n.stuck > 0 and C.warn or n.on > 0 and C.good or C.dim
      app:set("o_led" .. row, { visible = true, color = color }); app:set("o_name" .. row, { text = g[1] }); app:set("o_state" .. row, { text = fit(text, 176), color = color, tooltip = { g[1] .. ": " .. text } })
    end
  end
  for i = row + 1, #GROUPS do app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "" }); app:set("o_state" .. i, { text = "", tooltip = NIL }) end
  local note = #ORDER == 0 and "No Powah blocks found yet. Put a wired modem on each one, right-click it so it lights red, and join it to this computer with networking cable." or nil
  local list = {}
  if note then for _, t in ipairs(K.wrap(note, 246, ALERTS)) do list[#list + 1] = { text = t, color = C.warn, tip = K.wrap(note, 240) } end
  else
    if not ADDON then list[1] = { text = "On/off and recipes: after a server restart", color = C.warn, tip = NEEDS } end
    local room = ALERTS - #list
    for i, a in ipairs(alerts) do
      if i == room and #alerts > room then list[#list + 1] = { text = "and " .. (#alerts - room + 1) .. " more", color = C.dim }; break end
      list[#list + 1] = { text = a.text, color = a.color, tip = #a.text > 40 and K.wrap(a.text, 240) or nil }
    end
    if #list == 0 then list[1] = { text = "No alerts", color = C.dim } end
  end
  for i = 1, ALERTS do local a = list[i]; app:set("o_al" .. i, { text = a and fit(a.text, 246) or "", color = a and a.color or C.dim, tooltip = a and a.tip or NIL }) end
  local rOn, rn = anyOn("reactor")
  local gOn, gn = anyOn("gen")
  app:set("o_reactor", { visible = rn > 0, text = rOn and "Reactors off" or "Reactors on" })
  app:set("o_gen", { visible = gn > 0, text = gOn and "Gens off" or "Gens on" })
  app:set("o_feed", { visible = next(cfg.feed) ~= nil })
end

local SETS = {
  { "hi", "Storage: stop at", 5, 10, 100, "%", tip = "Reactors and generators set to follow storage stop here" },
  { "lo", "Storage: start at", 5, 0, 95, "%", tip = "Reactors and generators set to follow storage start again here" },
  { "top", "Feed: fill up to", 8, 8, 64, "", tip = "How many items Feed keeps in each slot" },
  { "chat", "Chat alerts", bool = true, tip = { "Tells in chat when something gets stuck.", "Needs an Advanced Peripherals Chat Box on the cable" } },
  { "wall", "Show on the wall", bool = true, tip = "Mirrors this menu on the Tom's Peripherals wall. Only one app can use a wall." },
}
local function buildSettings()
  for i, s in ipairs(SETS) do
    local y = 22 + (i - 1) * 18
    app:add { type = "label", id = "s_l" .. i, page = SETTINGS, x = 5, y = y + 3, w = 130, h = 10, text = s[2], color = C.text, tooltip = s.tip }
    if s.bool then app:button("s_b" .. i, SETTINGS, 137, y, 114, 14, "", s.tip)
    else
      app:button("s_m" .. i, SETTINGS, 137, y, 20, 14, "-"); app:button("s_p" .. i, SETTINGS, 231, y, 20, 14, "+")
      app:add { type = "label", id = "s_v" .. i, page = SETTINGS, x = 159, y = y + 3, w = 70, h = 10, align = "center", text = "" }
    end
  end
  app:label("s_h1", SETTINGS, 5, 118, 246, "Follow storage is a switch you find under", C.dim)
  app:label("s_h2", SETTINGS, 5, 128, 246, "Settings of a reactor or generator.", C.dim)
  app:label("s_add", SETTINGS, 5, 146, 246, "")
  app:label("s_ver", SETTINGS, 5, 156, 246, "powah " .. VERSION, C.dim)
end
local function drawSettings()
  for i, s in ipairs(SETS) do
    if s.bool then
      local v = cfg[s[1]]
      if s[1] == "wall" then v = app.wallOn end
      local t = v and "On" or "Off"
      if s[1] == "chat" and v and not K.names("chat_box")[1] then t = "No Chat Box" end
      if s[1] == "wall" and v and not peripheral.find("tm_gpu") then t = "No wall found" end
      app:set("s_b" .. i, { text = t })
    else app:set("s_v" .. i, { text = cfg[s[1]] .. s[6] }) end
  end
  local found = #ORDER > 0
  app:set("s_add", { text = not found and "" or ADDON and "CC Machines add-on: working" or "CC Machines 1.1.0: missing", color = ADDON and C.good or C.warn, tooltip = not ADDON and NEEDS or NIL })
end

---------------------------------------------------------------- clicks
local armed = {}
-- true on the second click within 5 seconds
local function sure(key, text)
  if armed[key] and os.clock() - armed[key] < 5 then armed[key] = nil; return true end
  armed = { [key] = os.clock() }
  say(text, C.warn)
  return false
end
local function report(ok, err, good)
  if ok then if good then say(good) end else say(err or "That didn't work", C.bad) end
end
local function sameKind(d) local o = {}; for _, x in ipairs(allDevs()) do if x.type == d.type and not x.dup then o[#o + 1] = x end end return o end

local function sameLabel(d) return "every " .. d.base end

local function togglePower(d, shift)
  local on = isOff(d)
  if shift then
    local all = sameKind(d)
    quick(all)
    local list = {}
    for _, x in ipairs(all) do if canPower(x) and isOff(x) == on then list[#list + 1] = x end end
    local n, bad = powerMany(list, on)
    return say(bad or ((on and "Turned on " or "Turned off ") .. n .. " x " .. d.base), bad and C.warn or C.good)
  end
  local ok, err = power(d, on)
  if ok then cfg.held[d.name] = nil; if not on then cfg.auto[d.name] = nil end end      -- off by hand stays off
  save()
  report(ok, err, labelOf(d) .. (on and " turned on" or " turned off"))
end

local function setFeed(d, key, id, shift)
  for _, x in ipairs(shift and sameKind(d) or { d }) do
    local f = cfg.feed[x.name] or {}
    f[key] = id
    cfg.feed[x.name] = next(f) and f or nil
    if not next(f) then WHYFEED[x.name] = nil end
  end
  save()
  app:push("main", "feed", feedAll)
end
local function nextFeed(d, key)
  local now = cfg.feed[d.name] and cfg.feed[d.name][key]
  local have = key ~= "tank" and (stock(10) or {}) or nil
  local list, at = {}, 0
  for _, id in ipairs(choicesFor(d, key)) do if id == now or key == "tank" or (have[id] or 0) > 0 then list[#list + 1] = id end end
  for i, id in ipairs(list) do if id == now then at = i end end
  if now and at == 0 then return nil end      -- something typed in: the next one is "off"
  return list[at + 1], #list == 0
end

local function searchRecipes(P, d, text)
  local err
  P.recs, P.total, err = recipesOf(d, text)
  P.pane.at, P.rec = 1, P.recs[1] and P.recs[1].id
  if err then say(err, C.bad)
  elseif #P.recs == 0 then say("No recipe for " .. text, C.warn)
  elseif P.total > #P.recs then say("Showing " .. #P.recs .. " of " .. P.total .. ". Search for more") end
end

local function submit(P, d, text)
  local e = editTarget(P)
  if e == nil or e == "search" or e == "amount" then return end
  text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local num = tonumber((text:gsub(",", "")))
  if e == "name" then
    cfg.names[d.name] = text ~= "" and text:sub(1, 32) or nil
    save(); say(text ~= "" and "Now called " .. text or "Back to its normal name")
    P.pane:value("")
  elseif e == "recipes" then searchRecipes(P, d, text:lower())
  elseif e == "crafts" or e == "stock" then
    local r = currentRecipe(P)
    if not num or num < 1 or not r then return say("Type a number", C.warn) end
    num = math.floor(num)
    cfg.jobs[d.name] = { id = r.id, item = r.output.name, title = r.output.displayName, makes = r.output.count, inputs = r.inputs, left = e == "crafts" and num or nil, n = e == "stock" and num or nil }
    P.asking = nil
    save()
    say(e == "crafts" and (num == 1 and "Crafting it once" or "Crafting it " .. num .. " times") or "Keeps " .. short(num) .. " " .. (r.output.displayName or K.pretty(r.output.name)) .. " in storage")
    P.pane:value("")
    app:push("main", "orbs", runOrbs)
  elseif e == "feed" then
    if text == "" then return end
    local id = text:lower():gsub("%s+", "_")
    if P.opt == "tank" then id = findFluid(P.other or "", text:lower()) or id:find(":") and id or "minecraft:" .. id
    elseif not id:find(":") then
      local best
      for name in pairs(stock(5) or {}) do local short_ = name:gsub("^.*:", ""); if short_ == id or not best and short_:find(id, 1, true) then best = name; if short_ == id then break end end end
      if not best then return say("Storage has no " .. text, C.warn) end
      id = best
    end
    setFeed(d, P.opt, id)
    say("Keeps it filled with " .. K.pretty(id))
    P.pane:value("")
  else
    if not num then return say("Type a number", C.warn) end
    local v, err = putNumber(e, d, num)
    report(v, err, e.text .. " set to " .. tostring(v))
    if v then P.pane:value(v) end
  end
end

local function fillOrEmpty(P, d, dir, text, shift)
  local at = kept(d, dir)
  local fill = dir == "fill"
  if shift and at then
    table.remove(cfg.keep[d.name], at)
    if #cfg.keep[d.name] == 0 then cfg.keep[d.name] = nil end
    save()
    return say("No longer kept " .. (fill and "full" or "empty"))
  end
  if not P.other then return say("Nothing to connect it to. Put a tank or a bridge on the cable", C.warn) end
  local from, to = fill and P.other or d.name, fill and d.name or P.other
  local n, words = parseWant(text)
  local name
  if words then
    name = findFluid(from, words)
    if not name then return say(endName(from) .. " has no " .. words, C.warn) end
  elseif fill then
    for _, t in ipairs(tanksOf(d)) do if t.role ~= "Out" and t.amount > 0 then name = t.name end end
    if not name and isStorage(from) then name = choicesFor(d, "tank")[1] end
  end
  if shift then
    cfg.keep[d.name] = cfg.keep[d.name] or {}
    table.insert(cfg.keep[d.name], { from = from, to = to, name = name })
    save()
  end
  local got, err = moveFluid(from, to, name, n)
  if shift then return say(got and "Keeps it " .. (fill and "full from " or "empty into ") .. endName(P.other) or "Kept from now on, but: " .. tostring(err), got and C.good or C.warn) end
  if got == 0 then return say("Nothing moved: empty, full, or it can't take that", C.warn) end
  report(got, err, got and "Moved " .. short(got) .. " mB" .. (name and " " .. K.pretty(name) or "") .. " to " .. endName(to))
end

local function clickOption(P, d, o, shift)
  if not o then return end
  if o.step then P.opt = o.id; return redraw(P, true) end
  P.opt = nil
  local v = nextValue(o, d)
  local ok, err = o.set(d, v)
  if ok and shift then
    local n, bad = 1, nil
    local others = sameKind(d)
    quick(others)
    for _, x in ipairs(others) do if x ~= d and x.st then local ok2, e2 = o.set(x, v); if ok2 then n = n + 1 else bad = labelOf(x) .. ": " .. tostring(e2) end end end
    say(bad or "Set on " .. n .. " x " .. d.base, bad and C.warn or C.good)
  elseif not ok then say(err or "That didn't work", C.bad) end
  redraw(P, true)
end

local LISTS = { tanks = true, recipe = true }        -- views that use the list on the left for something else
local function paneClick(P, what, who, shift)
  local p, d = P.pane, selected(P)
  local row = tonumber(what:match("^row(%d)$"))
  if row then
    local r = p.list and p.list[(p.at - 1) * K.ROWS + row]
    if not r then return end
    if P.view == "tanks" then P.other = r.key; return redraw(P) end
    if P.view == "recipe" then P.rec, P.asking = r.key, nil; return redraw(P) end
    if P.sel ~= r.key then P.sel, P.view, P.opt = r.key, "info", nil end
    return redraw(P, true)
  end
  if what == "prev" then p.at = p.at - 1; return redraw(P) end
  if what == "next" then p.at = p.at + 1; return redraw(P) end
  if not d then return end
  local opt, act = tonumber(what:match("^opt(%d)$")), tonumber(what:match("^act(%d)$"))
  if opt and P.view == "set" then return clickOption(P, d, P.options[opt], shift)
  elseif opt and P.view == "sides" then
    local s = P.sides and P.sides[opt]
    local now, all = s and P.modes[s], call(d, "getSideOptions")
    if not s or type(all) ~= "table" then return end
    local at, bad = 0, nil
    for i, x in ipairs(all) do if x == now then at = i end end
    local v = shift and now or all[at % #all + 1]
    for _, side in ipairs(shift and P.sides or { s }) do local ok, e = call(d, "setSideMode", side, v); if not ok then bad = e end end
    if bad then say(bad, C.bad) elseif shift then say("All sides: " .. (IONAMES[v] or v)) end
  elseif opt and P.view == "feed" then
    local x = INPUTS[d.type][opt]
    if not x then return end
    local f = cfg.feed[d.name]
    if shift then setFeed(d, x[1], f and f[x[1]], true); say("Same for " .. sameLabel(d))
    else
      P.opt = x[1]
      local id, none = nextFeed(d, x[1])
      setFeed(d, x[1], id)
      if none then say("Storage has nothing that fits there", C.warn) end
    end
    return redraw(P, true)
  elseif opt and P.view == "items" then
    local list, at = storages()
    if #list > 1 then cfg.store = list[at % #list + 1].name; save(); P.fedAt, STOCK = nil, nil end
  elseif act then
    local a = P.acts and P.acts[act]
    if a == "power" then togglePower(d, shift)
    elseif a == "items" then
      P.view, P.opt = "items", nil
      say("Click an item: 64, right: 1, shift: fill")
      return redraw(P, true)
    elseif a == "set" or a == "sides" or a == "feed" then P.view, P.opt = a, nil; return redraw(P, true)
    elseif a == "tanks" or a == "recipe" then
      if not LISTS[P.view] then P.listAt = p.at end
      P.view, P.opt, P.asking = a, nil, nil
      p.at = 1
      if a == "tanks" then say("Pick the other end on the left") else searchRecipes(P, d, "") end
      return redraw(P, true)
    elseif a == "fill" or a == "empty" then fillOrEmpty(P, d, a, app:typed(who, p.id .. "edit"), shift)
    elseif a == "back" then
      if LISTS[P.view] then p.at = P.listAt or 1 end
      P.view, P.opt, P.asking = "info", nil, nil
      return redraw(P, true)
    elseif a == "best" then
      local f, missing = bestFeed(d)
      if not f then say(missing or "No storage", C.bad)
      elseif not next(f) then say("Storage has nothing for it", C.warn)
      else
        cfg.feed[d.name] = f; save()
        say(#missing > 0 and "Kept filled. Not in storage: " .. table.concat(missing, ", ") or "Kept filled with the best there is", #missing > 0 and C.warn or C.good)
        feedAll()
      end
    elseif a == "nofeed" then cfg.feed[d.name], WHYFEED[d.name] = nil, nil; save(); say("No longer filled")
    elseif a == "take" then
      local fed = d.kind ~= "orb" and cfg.feed[d.name] ~= nil
      if fed then cfg.feed[d.name], WHYFEED[d.name] = nil, nil; save() end
      local n, err = takeOut(d)
      report(n, err, n == 0 and "Nothing to take out" or n and "Moved " .. short(n) .. (n == 1 and " item" or " items") .. " to storage" .. (fed and ", Feed is off" or ""))
      P.fedAt, STOCK = nil, nil
    elseif a == "craft" or a == "keepn" then
      local want = a == "craft" and "crafts" or "stock"
      P.asking = P.asking ~= want and want or nil
      if P.asking then say(a == "craft" and "Type how many times and press Enter" or "Type how many to keep and press Enter") end
      redraw(P)
      return p:value("")
    elseif a == "stop" then cfg.jobs[d.name] = nil; save(); say("Stopped") end
  elseif what == "minus" or what == "plus" then
    local e = editTarget(P)
    if type(e) ~= "table" or not e.step then return end
    local v = e.get(d)
    if v == nil then return end
    local n, err = putNumber(e, d, v + (what == "plus" and 1 or -1) * e.step)
    report(n, err, e.text .. " set to " .. tostring(n))
    if n then p:value(n) end
  elseif what == "ok" then submit(P, d, app:typed(who, p.id .. "edit"))
  end
  redraw(P)
end

local PREFIX = {}
local function onButton(id, who, shift)
  local P = PREFIX[id:sub(1, 2)]
  if P then return paneClick(P, id:sub(3), who, shift) end
  if id == "o_reactor" or id == "o_gen" then
    local kind, word = id == "o_gen" and "gen" or "reactor", id == "o_gen" and "generator" or "reactor"
    quick(allDevs(kind))
    local on = not anyOn(kind)
    if not on and not sure(id, "Click again to turn off every " .. word) then return end
    local list = {}
    for _, d in ipairs(allDevs(kind)) do if canPower(d) and isOff(d) == on then list[#list + 1] = d end end
    local n, bad = powerMany(list, on)
    say(bad or ((on and "Turned on " or "Turned off ") .. n .. " " .. word .. (n == 1 and "" or "s")), bad and C.warn or C.good)
    quick(list); findAlerts(); drawOverview()
  elseif id == "o_feed" then
    local n = feedAll()
    say(n > 0 and "Filled up" or next(WHYFEED) and "Storage is missing something" or "Everything is full", n == 0 and next(WHYFEED) and C.warn or C.good)
    findAlerts(); drawOverview()
  else
    local k, i = id:match("^s_(%a)(%d)$")
    local s = i and SETS[tonumber(i)]
    if not s then return end
    if s[1] == "wall" then cfg.wall = not app.wallOn; app:setWall(cfg.wall)
    elseif s.bool then cfg[s[1]] = not cfg[s[1]]
    else
      cfg[s[1]] = math.max(s[4], math.min(s[5], cfg[s[1]] + (k == "p" and 1 or -1) * s[3]))
      if cfg.lo >= cfg.hi then if s[1] == "hi" then cfg.lo = math.max(0, cfg.hi - 5) else cfg.hi = math.min(100, cfg.lo + 5) end end
    end
    save(); drawSettings()
  end
end

-- an item in the storage grid was clicked
local function onItem(id, who, item, button, shift)
  local P = PREFIX[id:sub(1, 2)]
  local d = P and selected(P)
  if not d or P.view ~= "items" or type(item) ~= "table" or button == "middle" then return end
  local want = button == "right" and 1 or shift and 576 or 64
  if tonumber(item.count) and item.count > 0 then want = math.min(want, item.count) end
  local n, err = send(d, item, want)
  report(n, err, "Sent " .. tostring(n) .. " " .. K.pretty(item.name) .. " to " .. labelOf(d))
  P.fedAt = nil
  redraw(P)
end
-- someone dropped an item from their mouse on the grid: it sits in the terminal, hand it back
local function onInsert(id, who) for s in pairs(app.T.list()) do pcall(app.T.givePlayer, who, s) end end

---------------------------------------------------------------- refreshing
local function sums() quick(allDevs()); findAlerts() end
local function showTab(tab, fill)
  if tab == 1 then sums(); drawOverview()
  elseif tab == SETTINGS then drawSettings()
  elseif PANES[tab] then redraw(PANES[tab], fill) end
end
local function live()
  local tabs = {}
  for _, t in pairs(app.tab) do tabs[t] = true end
  if not next(tabs) and app.wallOn then tabs[1] = true end
  for t in pairs(tabs) do if t ~= SETTINGS then showTab(t) end end
end
local function ticks()
  local n = 0
  while true do
    sleep(1)
    n = n + 1
    if app.T then
      if app:viewers() > 0 and n % 2 == 0 or app.wallOn and n % 5 == 0 then app:push("main", "live", live) end
      if next(cfg.jobs) then app:push("main", "orbs", runOrbs) end
      if n % 5 == 0 then app:push("main", "battery", batteryRule) end
      if n % 10 == 0 and next(cfg.feed) then app:push("main", "feed", feedAll) end
      if n % 5 == 0 and next(cfg.keep) then app:push("main", "keep", keepMoving) end
      if n % 15 == 0 and app:viewers() > app:viewers(1) then app:push("main", "sums", sums) end
      if n % 30 == 0 and cfg.chat then app:push("main", "chat", function() sums(); chatAlerts() end) end
      if app.msgAt and os.clock() - app.msgAt > 10 then app.msgAt = nil; app:push("main", "msg", function() app:set("msg", { text = "", tooltip = NIL }) end) end
    end
    if n % 30 == 0 then app:push("main", "scan", function() if app.T and scan() then live(); drawSettings() end end) end
  end
end

---------------------------------------------------------------- start
print("powah " .. VERSION)
do
  local ok, why = app:connect()
  if not ok then error(why, 0) end
end
app:add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 26, color = 0x3F7F78, tabs = {
  { item = "minecraft:clock", tooltip = "Overview" },
  { item = "powah:reactor_nitro", tooltip = "Reactors" },
  { item = "minecraft:blaze_powder", tooltip = "Furnators, magmators, thermo generators, solar panels" },
  { item = "powah:energy_cell_nitro", tooltip = "Energy cells, ender cells and gates" },
  { item = "powah:crystal_nitro", tooltip = "Energizing orbs, rods and the rest" },
  { item = "minecraft:comparator", tooltip = "Settings" } } }
app:label("count", nil, 196, 7, 56, "")
app:label("msg", nil, 5, 178, 246, "")
app.msgPx = 246
buildOverview(); buildSettings()
for tab = REACTOR, ORB do
  local id = "p" .. tab
  local P = { tab = tab, view = "info" }
  P.pane = app:pane(id, tab)
  PANES[tab], PREFIX[id] = P, P
end
-- one app per wall: only take it unasked when this is the only Menu Terminal around
app.wallOn = cfg.wall
if app.wallOn == nil then app.wallOn = #K.names("menu_terminal") == 1 and peripheral.find("tm_gpu") ~= nil end
scan()
app:push("main", "live", function() live(); drawSettings(); showTab(1) end)

print("Ready on " .. app.TN .. ". Right-click it.")
print(#ORDER .. " Powah blocks on the cable")
if not ADDON then print("On/off and orb recipes come with the CC Machines 1.1.0 add-on.") end
print(app.wallOn and "Wall mirror on" or "Wall mirror off (last tab turns it on)")

parallel.waitForAny(
  function() app:worker("main") end,
  function() app:events {
    tab = function(who, tab, opened)
      local P = PANES[tab]
      if P and P.view ~= "info" and P.view ~= "set" and app:viewers(tab) < 2 then if LISTS[P.view] then P.pane.at = P.listAt or 1 end; P.view, P.opt, P.asking = "info", nil, nil end   -- nobody was using it
      app:flush(); if opened and app:viewers() == 1 then app:set("msg", { text = "", tooltip = NIL }) end; showTab(tab, true) end,
    button = onButton,
    click = onItem,
    insert = onInsert,
    text = function(id, who, text) local P = PREFIX[id:sub(1, 2)]; local d = P and selected(P); if d and id:sub(3) == "edit" then submit(P, d, text); redraw(P) end end,
    net = function()
      local had = app.TN
      if not app:connect() then return end
      if scan() or app.TN ~= had then live(); drawSettings() end
    end } end,
  ticks, function() app:wall() end)


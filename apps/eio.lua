-- eio: watch and control Ender IO from a Menu Terminal (cc_menus). Right-click the terminal to open it.
--   eio                    run it
--   eio menu_terminal_1    run it on that Menu Terminal (remembered)
--   eio startup            run it, and start it whenever this computer boots
-- Needs panelkit.lua and menuwall.lua next to it, and the CC Machines add-on (cc_machines) on the server for the controls.
-- Without the add-on it can only show power and contents and move items. Everything must be on the computer's cable.
local VERSION = "1.0.0"
local DIR = fs.getDir(shell.getRunningProgram())
local K = require("panelkit")
local C, NIL, fit, short = K.C, K.NIL, K.fit, K.short

local SAVE = fs.combine(DIR, "eio.sys")
local cfg = K.load(SAVE, {})
if cfg.hi == nil then cfg.hi = 95 end
if cfg.lo == nil then cfg.lo = 50 end
if cfg.chat == nil then cfg.chat = false end
cfg.names = cfg.names or {}       -- peripheral name -> the player's own name for it
cfg.off = cfg.off or {}           -- turned off here -> redstone mode to go back to
cfg.auto = cfg.auto or {}         -- generator follows the battery rule
cfg.held = cfg.held or {}         -- turned off by the battery rule
cfg.collect = cfg.collect or {}   -- machine -> its results go to storage every 10 seconds
cfg.keep = cfg.keep or {}         -- block with a tank -> list of { from=, to=, name= } moved again every 5 seconds
cfg.paused = cfg.paused or {}     -- conduit block -> list of { conduit, side, redstone mode to go back to }
local function save() K.save(SAVE, cfg) end

local arg1 = ...
if arg1 == "startup" then
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone. Add this line to it: shell.run(\"bg eio\")")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "eio") .. '")\n'); f.close()
    print("eio will start on boot")
  end
elseif arg1 then cfg.terminal = arg1; save() end

local app = K.new { id = "eio", title = "Ender IO", width = 256, height = 192, terminal = cfg.terminal }
local function say(t, c) app:say(t, c) end

---------------------------------------------------------------- devices
local DEV, ORDER = {}, {}         -- by peripheral name; sorted names
local ADDON = true                -- false when Ender IO blocks are there but the CC Machines add-on isn't
local TAB = { machine = 2, gen = 3, bank = 3, solar = 3, area = 4, conduit = 5, tank = 6, anchor = 6, other = 6 }
local NEEDS = { "Needs the CC Machines add-on", "on the server." }

local KIND = { enchanter = "other", stirling_generator = "gen", soul_engine = "gen", powered_spawner = "area", vacuum_chest = "area", xp_vacuum = "area",
  drain = "area", niard = "area", wireless_charger = "area", conduit = "conduit", fluid_tank = "tank", pressurized_fluid_tank = "tank",
  travel_anchor = "anchor", painted_travel_anchor = "anchor", creative_power = "other",
  alloy_smelter = "machine", sag_mill = "machine", slice_and_splice = "machine", soul_binder = "machine", vat = "machine", painting_machine = "machine",
  crafter = "machine", impulse_hopper = "machine", wired_charger = "machine", farming_station = "machine" }
local SKIP = { enderman_head = true, ender_skull = true, single_painted = true, double_painted = true, mind_killer = true, enderface = true }
local NAMES = { powered_spawner = "Spawner", sag_mill = "SAG Mill", slice_and_splice = "Slice'N'Splice", vat = "VAT", xp_obelisk = "XP Obelisk", xp_vacuum = "XP Vacuum",
  conduit = "Conduits", pressurized_fluid_tank = "Big Fluid Tank", energetic_photovoltaic_module = "Energetic Solar",
  pulsating_photovoltaic_module = "Pulsating Solar", vibrant_photovoltaic_module = "Vibrant Solar", basic_capacitor_bank = "Basic Bank",
  advanced_capacitor_bank = "Advanced Bank", vibrant_capacitor_bank = "Vibrant Bank", painted_travel_anchor = "Travel Anchor" }
-- item slots by role, from the machines' own slot layouts
local SLOTS = { alloy_smelter = { i = { 1, 3 }, o = { 4, 4 } }, sag_mill = { i = { 1, 1 }, o = { 2, 5 }, x = { 6, 6, "Ball" } },
  slice_and_splice = { i = { 1, 6 }, x = { 7, 8, "Tool" }, o = { 9, 9 } }, soul_binder = { i = { 1, 2 }, o = { 3, 4 } }, vat = { i = { 1, 2 } },
  painting_machine = { i = { 2, 3 }, o = { 4, 4 } }, crafter = { i = { 2, 10 }, o = { 11, 11 } }, impulse_hopper = { i = { 1, 6 }, o = { 7, 12 } },
  stirling_generator = { i = { 1, 1 } }, wired_charger = { i = { 2, 2 }, o = { 3, 3 } }, powered_spawner = { i = { 2, 2 }, o = { 3, 3 } },
  farming_station = { x = { 2, 4, "Tool" }, i = { 5, 10 }, o = { 11, 16 } }, vacuum_chest = { o = { 1, 27 } } }
local TANKED = { vat = true, soul_binder = true, soul_engine = true, xp_obelisk = true, xp_vacuum = true, weather_obelisk = true, drain = true, niard = true,
  fluid_tank = true, pressurized_fluid_tank = true }
local FIXED = { "obelisk", "vacuum", "^drain$", "^niard$", "travel_anchor" }      -- sides can't be changed on these

local function call(d, fn, ...)
  local r = table.pack(pcall(peripheral.call, d.name, fn, ...))
  if not r[1] then return nil, K.err(r[2]) end
  return r[2] == nil and true or r[2]
end
local function labelOf(d) return cfg.names[d.name] or d.anchor and d.anchor.name ~= "" and d.anchor.name or d.label end
local function readable(d) return d.m.getStatus or d.m.getConduits end
-- "never_active" -> what the player reads
local RMODES = { "always_active", "active_with_signal", "active_without_signal", "never_active" }
local RNAMES = { always_active = "Always", active_with_signal = "With signal", active_without_signal = "No signal", never_active = "Never" }

-- Finds everything Ender IO on the cable. Returns true if something changed.
local function scan()
  local seen, changed = {}, false
  for _, name in ipairs(peripheral.getNames()) do
    local t = peripheral.getType(name)
    local base = t and t:match("^enderio:(.+)$")
    if base and not SKIP[base] then
      local m, n = {}, 0
      for _, fn in ipairs(peripheral.getMethods(name) or {}) do if not m[fn] then m[fn] = true; n = n + 1 end end
      seen[name] = true
      local d = DEV[name]
      if not d or d.type ~= base or d.count ~= n or d.m.getStatus ~= m.getStatus then
        local kind = KIND[base] or base:find("capacitor_bank") and "bank" or base:find("photovoltaic") and "solar" or base:find("obelisk") and "area" or "other"
        d = { name = name, type = base, m = m, count = n, kind = kind, tab = TAB[kind], base = NAMES[base] or K.words(base), icon = "enderio:" .. (base == "conduit" and "conduit_binder" or base) }
        d.fixed = false
        for _, p in ipairs(FIXED) do if base:find(p) then d.fixed = true end end
        DEV[name] = d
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
  local total, count, any, with = {}, {}, false, false
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    total[d.base] = (total[d.base] or 0) + 1
    if d.kind ~= "solar" and d.kind ~= "other" then any = true; if readable(d) then with = true end end
  end
  ADDON = with or not any
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    count[d.base] = (count[d.base] or 0) + 1
    d.label = d.base .. (total[d.base] > 1 and (" " .. count[d.base]) or "")
  end
  return true
end

---------------------------------------------------------------- reading
local function sameBank(a, b)
  local x, y = a.st, b.st
  if not (x and y and x.energy and y.energy and x.pos and y.pos) or a.type ~= b.type or x.blocks ~= y.blocks or x.energy.capacity ~= y.energy.capacity then return false end
  if math.abs(x.pos.x - y.pos.x) + math.abs(x.pos.y - y.pos.y) + math.abs(x.pos.z - y.pos.z) >= (x.blocks or 1) then return false end
  return math.abs(x.energy.stored - y.energy.stored) <= x.energy.capacity * 0.02
end
local function bankMath()
  local list = {}
  for _, name in ipairs(ORDER) do if DEV[name].kind == "bank" then list[#list + 1] = DEV[name] end end
  for i, d in ipairs(list) do               -- two modems on one bank: count it once
    d.dup = nil
    for j = 1, i - 1 do if not list[j].dup and sameBank(list[j], d) then d.dup = list[j].name; break end end
    -- The bank's own in/out counters restart twice a second, so the change is worked out from what's stored
    if d.st and d.st.energy and d.fresh then
      d.fresh = nil
      local h = d.hist or {}
      d.hist = h
      local now, e = os.clock(), d.st.energy
      if h.cap ~= e.capacity then for k = #h, 1, -1 do h[k] = nil end; h.cap = e.capacity end
      if #h == 0 or now - h[#h][1] >= 0.9 then h[#h + 1] = { now, e.stored } end
      while #h > 2 and now - h[2][1] >= 10 do table.remove(h, 1) end
      local a, b = h[1], h[#h]
      d.net = #h > 1 and now - a[1] < 60 and (b[2] - a[2]) / ((b[1] - a[1]) * 20) or nil
      if #h > 1 and now - a[1] >= 60 then d.hist = { h[#h], cap = e.capacity } end
    end
  end
end
-- reads the state of many devices side by side
local function quick(list)
  local jobs, bank = {}, false
  local function ask(d, fn, key) jobs[#jobs + 1] = function() local ok, v = pcall(peripheral.call, d.name, fn); if ok then d[key] = v else d[key] = nil end end end
  for _, d in ipairs(list) do
    if d.m.getStatus then ask(d, "getStatus", "st"); if d.kind == "bank" then bank = true; d.fresh = true end end
    if d.m.getAnchor then ask(d, "getAnchor", "anchor") end
    if d.m.getConduits then ask(d, "getConduits", "con") end
    if not d.m.getStatus then
      if d.m.getEnergy then ask(d, "getEnergy", "fe"); ask(d, "getEnergyCapacity", "feMax") end
      if d.m.tanks and TANKED[d.type] then ask(d, "tanks", "fluids") end
    end
  end
  K.together(jobs)
  for _, d in ipairs(list) do d.seen = true end
  if bank then bankMath() end
end
local function allDevs(kind) local o = {}; for _, n in ipairs(ORDER) do local d = DEV[n]; if not kind or d.kind == kind then o[#o + 1] = d end end return o end

local function pct(x) return math.floor((tonumber(x) or 0) * 100 + 0.5) .. "%" end
local function signed(n) return (n > 0 and "+" or "") .. short(n < 0 and math.ceil(n) or math.floor(n)) end
-- stored, capacity
local function energyOf(d)
  local e = d.st and d.st.energy
  if e then return tonumber(e.stored) or 0, tonumber(e.capacity) or 0 end
  if tonumber(d.fe) and tonumber(d.feMax) then return d.fe, d.feMax end
end
-- { { role=, name=, amount=, capacity= } ... }
local function tanksOf(d)
  local out, t = {}, d.st and d.st.details or {}
  for _, k in ipairs { { "inputTank", "In" }, { "outputTank", "Out" }, { "fluidTank" }, { "tank" } } do
    local x = t[k[1]]
    if type(x) == "table" and x.capacity then out[#out + 1] = { role = k[2], name = x.fluid and x.fluid.name, amount = x.amount or 0, capacity = x.capacity, text = x.fluid and x.fluid.displayName } end
  end
  if #out == 0 and type(d.fluids) == "table" then
    for _, x in pairs(d.fluids) do if x.name then out[#out + 1] = { name = x.name, amount = x.amount or 0, capacity = x.capacity } end end
  end
  return out
end

-- Why a machine stands still. Ender IO tells it in words; the last column says if somebody has to do something.
local WHY = {
  { "capacitor", "No capacitor", C.bad, true }, { "energy storage is full", "Full", C.text }, { "energy_full", "Full", C.text },
  { "not enough power", "No power", C.bad, true }, { "no_energy", "No power", C.bad, true },
  { "room for the output", "Output full", C.warn, true }, { "output_full", "Output full", C.warn, true },
  { "source block", "No fluid under it", C.warn, true }, { "no_source", "No fluid under it", C.warn, true },
  { "tank is empty", "Tank empty", C.warn, true }, { "empty_tank", "Tank empty", C.warn, true }, { "tank is full", "Tank full", C.warn, true }, { "full_tank", "Tank full", C.warn, true },
  { "soul", "No soul", C.bad, true }, { "too many mobs", "Too many mobs", C.warn }, { "too many spawners", "Too many spawners", C.warn, true },
  { "unknown mob", "No soul", C.bad, true }, { "another mod", "Blocked by a mod", C.warn, true }, { "by config", "Mob not allowed", C.bad, true },
  { "redstone", "Waits for redstone", C.warn }, { "in the input", "No input", C.dim }, { "input_empty", "No input", C.dim } }
local function whyOf(d)
  local best, at
  for _, s in pairs(d.st and d.st.states or {}) do
    local text = tostring(s.text or ""):lower()
    for i, w in ipairs(WHY) do
      if text:find(w[1], 1, true) then
        -- the Soul Engine always claims it has no soul, and generators count as "no power" while empty
        local lie = w[2] == "No soul" and d.st.soul ~= nil or w[2] == "No power" and d.kind == "gen"
        if not lie and (not at or i < at) then best, at = w, i end
        break
      end
    end
  end
  return best
end
local function isOff(d) return d.st ~= nil and d.st.redstoneMode == "never_active" end
local CNAME = { item = "Item", enhanced_item = "Energetic item", ender_item = "Vibrant item", energy = "Energy", enhanced_energy = "Energetic energy", ender_energy = "Vibrant energy",
  fluid = "Fluid", pressurized_fluid = "Energetic fluid", ender_fluid = "Vibrant fluid", redstone = "Redstone", me = "AE2", dense_me = "Dense AE2", rs = "RS" }
local function conduitName(id) local s = tostring(id):gsub("^.*:", ""); return CNAME[s] or K.pretty(s) end
local SIDES = { "north", "south", "east", "west", "up", "down" }
local function sidesOf(c) local o = {}; for _, s in ipairs(SIDES) do local x = c.sides and c.sides[s]; if x and type(x.config) == "table" then o[#o + 1] = s end end return o end

-- short state of a device: text, colour, group for the overview ("on", "idle", "stuck", "off")
-- between two recipes Ender IO reports 0 of 0, which arrives as "not a number"
local function known(v) return type(v) == "number" and v == v end
local function stateOf(d)
  local st = d.st
  if not d.seen then return "...", C.dim, "idle" end
  if d.kind == "conduit" then
    if type(d.con) ~= "table" then return ADDON and "No answer" or "Can't see inside", C.dim, "idle" end
    if cfg.paused[d.name] then return "Paused", C.warn, "off" end
    local n = 0
    for _, c in pairs(d.con) do n = n + #sidesOf(c) end
    return n == 0 and "No blocks connected" or n .. (n == 1 and " connection" or " connections"), n == 0 and C.dim or C.good, n == 0 and "idle" or "on"
  end
  if d.kind == "anchor" and d.anchor then return d.anchor.visible and "Visible" or "Hidden", d.anchor.visible and C.good or C.dim, "on" end
  local have, max = energyOf(d)
  if not st then
    if d.m.getStatus then return "No answer", C.bad, "stuck" end
    if have and max > 0 then return pct(have / max) .. " power", have > 0 and C.text or C.dim, "on" end
    return ADDON and "" or "Only watching", C.dim, "idle"
  end
  if cfg.held[d.name] and isOff(d) then return "Off, battery full", C.warn, "off" end
  if isOff(d) then return "Off", C.dim, "off" end
  if d.kind == "bank" then
    if d.dup then return "Same bank as " .. labelOf(DEV[d.dup] or d), C.dim, "on" end
    if not have or max == 0 then return "Empty", C.warn, "idle" end
    return pct(have / max) .. (d.net and math.abs(d.net) >= 1 and " " .. signed(d.net) .. "/t" or ""), have / max < 0.05 and C.bad or d.net and d.net < -1 and C.warn or C.good, "on"
  end
  if d.kind == "tank" then
    local t = tanksOf(d)[1]
    return t and t.amount > 0 and (pct(t.amount / t.capacity) .. " " .. (t.text or K.pretty(t.name))) or "Empty", t and t.amount > 0 and C.text or C.dim, "on"
  end
  local why = whyOf(d)
  if st.active then
    if d.kind == "gen" then
      local r = d.type == "stirling_generator" and st.details and tonumber(st.details.generationRate)
      return r and ("+" .. short(r) .. " FE/t") or "Running", C.good, "on"
    end
    return "Working" .. (known(st.progress) and " " .. pct(st.progress) or ""), C.good, "on"
  end
  if why then return why[2], why[3], why[4] and "stuck" or "idle" end
  if d.kind == "area" and (d.type:find("vacuum") or d.type == "xp_obelisk" or d.type == "wireless_charger") and st.canAct then return "On", C.good, "on" end
  return "Idle", C.dim, "idle"
end

---------------------------------------------------------------- on and off
local function canPower(d) return d.st ~= nil and d.st.redstoneMode ~= nil and d.m.setRedstoneMode ~= nil and not d.dup end
local function setMode(d, mode)
  local ok, err = call(d, "setRedstoneMode", mode)
  if not ok then return false, err end
  if d.st then d.st.redstoneMode = mode end
  return true
end
-- Off is Ender IO's own "never active". On goes back to the redstone mode it had.
local function power(d, on)
  if on then
    local ok, err = setMode(d, cfg.off[d.name] or "always_active")
    if ok then cfg.off[d.name] = nil end
    return ok, err
  end
  if isOff(d) then return true end
  local was = d.st and d.st.redstoneMode
  local ok, err = setMode(d, "never_active")
  if ok then cfg.off[d.name] = was or "always_active" end
  return ok, err
end
local function powerMany(list, on)
  local jobs, n, bad = {}, 0, nil
  for _, d in ipairs(list) do jobs[#jobs + 1] = function() local ok, e = power(d, on); if ok then n = n + 1; cfg.held[d.name] = nil else bad = labelOf(d) .. ": " .. tostring(e) end end end
  K.together(jobs, 30)
  save()
  return n, bad
end

---------------------------------------------------------------- settings
-- { id=, text=, get(d), set(d, v), vals=, names=, bool=, step=, min=, max=, str=, run=, sure=, tip= }
local MODES = {
  alloy_smelter = { vals = { "all", "alloys", "furnace" }, names = { all = "Everything", alloys = "Alloys only", furnace = "Smelting only" } },
  powered_spawner = { vals = { "spawn", "capture" }, names = { spawn = "Spawn mobs", capture = "Fill vials" } } }
local function setter(fn) return function(d, v) local ok, e = call(d, fn, v); return ok ~= nil, e end end
local function optionsOf(d)
  local st, out = d.st, {}
  if not st then return out end
  if MODES[d.type] and d.m.setMode then
    out[#out + 1] = { id = "mode", text = "Mode", vals = MODES[d.type].vals, names = MODES[d.type].names, get = function(x) return x.st.details and x.st.details.mode end, set = setter("setMode") }
  end
  if canPower(d) then
    out[#out + 1] = { id = "red", text = "Runs", vals = RMODES, names = RNAMES, get = function(x) return x.st.redstoneMode end,
      set = function(x, v) local ok, e = setMode(x, v); if ok then cfg.off[x.name], cfg.held[x.name] = nil, nil; save() end return ok, e end, tip = "Redstone control: when it is allowed to run" }
  end
  if d.kind == "gen" and canPower(d) then
    out[#out + 1] = { id = "auto", text = "Follow bank", bool = { "Yes", "No" }, get = function(x) return cfg.auto[x.name] == true end,
      set = function(x, v) cfg.auto[x.name] = v or nil; save(); if v and #allDevs("bank") == 0 then say("Needs a Capacitor Bank on the cable", C.warn) end return true end,
      tip = { "Stops when the Capacitor Bank is " .. cfg.hi .. "% full,", "starts again at " .. cfg.lo .. "%. Change it on the last tab." } }
  end
  if d.m.setRange and st.range then
    out[#out + 1] = { id = "range", text = "Range", step = 1, min = 0, max = st.range.max, get = function(x) return x.st.range and x.st.range.range end, set = setter("setRange"), tip = "Up to " .. tostring(st.range.max) .. " blocks" }
    out[#out + 1] = { id = "show", text = "Show range", bool = { "Yes", "No" }, get = function(x) return x.st.range and x.st.range.visible end,
      set = function(x, v) local ok, e = call(x, "setRange", x.st.range and x.st.range.range or 0, v); return ok ~= nil, e end, tip = "Draws the area in the world" }
  end
  if d.m.setAnchor and d.anchor then
    out[#out + 1] = { id = "vis", text = "Visible", bool = { "Yes", "No" }, get = function(x) return x.anchor and x.anchor.visible end, set = function(x, v) local ok, e = call(x, "setAnchor", { visible = v }); return ok ~= nil, e end }
    out[#out + 1] = { id = "icon", text = "Icon", str = true, get = function(x) local v = x.anchor and x.anchor.icon; return v ~= "minecraft:air" and v or nil end,
      set = function(x, v)
        v = v:lower():gsub(" ", "_")
        local ok, e = call(x, "setAnchor", { icon = v:find(":") and v or "minecraft:" .. v })
        return ok ~= nil, e and e:find("nknown item") and "Nothing is called " .. v or e
      end, tip = { "Click, then type an item below:", "diamond, or enderio:travel_anchor" } }
  end
  if d.m.moveToOutput then
    out[#out + 1] = { id = "move", text = "Move to output", run = "moveToOutput", done = "Moved to the output tank", tip = "The VAT's own button: input tank to output tank" }
    out[#out + 1] = { id = "dump", text = "Empty output", run = "dumpOutput", done = "Output tank emptied", sure = "Click again to throw the output away", tip = "The VAT's own button: throws the output fluid away" }
  end
  return out
end

-- one conduit connection. The names are the add-on's own setting names.
local COLORS = { "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray", "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black" }
local CNAMES = {}
for _, c in ipairs(COLORS) do CNAMES[c] = K.pretty(c) end
local FIELDS = {
  { "isInsert", "Puts in", tip = "Puts things from the conduit into the block" }, { "insertChannel", "In", color = true, tip = "Only gets what is taken out in the same colour" },
  { "isExtract", "Takes out", tip = "Takes things out of the block into the conduit" }, { "extractChannel", "Out", color = true, tip = "Goes to blocks that take in the same colour" },
  { "extractRedstoneControl", "When", tip = "Redstone control for taking out" }, { "extractRedstoneChannel", "Signal", color = true, tip = "Colour of the redstone conduit signal it listens to" },
  { "priority", "Priority", num = true, tip = "Higher is filled first" }, { "insertPriority", "Priority", num = true, tip = "Higher is filled first" },
  { "isRoundRobin", "Round robin", tip = "Shares evenly between the places it can go" }, { "isSelfFeed", "Self feed", tip = "May put things back where it took them" },
  { "isStrongOutputSignal", "Strong signal" } }
local function conduitOptions(d, conduit, side, conf)
  local out = {}
  local function change(t) local ok, e = call(d, "setConduitConfig", conduit, side, t); if ok and type(ok) == "table" then for k, v in pairs(ok) do conf[k] = v end end return ok ~= nil, e end
  for _, f in ipairs(FIELDS) do
    local key, v = f[1], conf[f[1]]
    if v ~= nil then
      local o = { id = key, text = f[2], tip = f.tip, get = function() return conf[key] end, set = function(_, x) return change { [key] = x } end }
      if f.color then o.vals, o.names = COLORS, CNAMES
      elseif key == "extractRedstoneControl" then o.vals, o.names = RMODES, RNAMES
      elseif f.num then o.step, o.min, o.max = 1, -9999, 9999
      elseif key == "isExtract" then
        -- a new conduit is set to "take out, never": that reads as off, and turning it on makes it really start
        local red = conf.extractRedstoneControl ~= nil
        o.bool = { "Yes", "No" }
        o.get = function() return conf.isExtract and conf.extractRedstoneControl ~= "never_active" end
        o.set = function(_, x)
          if x then return change { isExtract = true, extractRedstoneControl = red and conf.extractRedstoneControl == "never_active" and "always_active" or nil } end
          if conf.isInsert or not red then return change { isExtract = false } end
          return change { extractRedstoneControl = "never_active" }
        end
      else o.bool = { "Yes", "No" } end
      out[#out + 1] = o
    end
  end
  return out
end
local function pauseConduits(d, on)
  if type(d.con) ~= "table" then return nil, "The conduits don't answer" end
  local n, bad = 0, nil
  if on then
    local was = {}
    for _, c in pairs(d.con) do for _, s in ipairs(sidesOf(c)) do
      local conf = c.sides[s].config
      if conf.isExtract and conf.extractRedstoneControl and conf.extractRedstoneControl ~= "never_active" then
        local ok, e = call(d, "setConduitConfig", c.name, s, { extractRedstoneControl = "never_active" })
        if ok then was[#was + 1] = { c.name, s, conf.extractRedstoneControl }; n = n + 1 else bad = e end
      end
    end end
    if n > 0 then cfg.paused[d.name] = was; save() end
    if n == 0 and not bad then return nil, "Nothing is taken out here to pause" end
  else
    for _, w in ipairs(cfg.paused[d.name] or {}) do
      local ok, e = call(d, "setConduitConfig", w[1], w[2], { extractRedstoneControl = w[3] })
      if ok then n = n + 1 elseif not tostring(e):find("connected") and not tostring(e):find("no conduit") then bad = e end
    end
    if not bad then cfg.paused[d.name] = nil; save() end
  end
  if bad then return nil, bad end
  return n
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
-- Ender IO lets others put things in input slots and take them from output slots only, so the bridges can work on it directly.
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
local function hasItems(d) return SLOTS[d.type] ~= nil or d.m.list ~= nil and d.kind ~= "other" end
local function hasTanks(d) return TANKED[d.type] == true end
local function send(d, item, n)
  local got, err = bridge("exportItem", d.name, { name = item.name, nbtHash = item.nbtHash or "", count = n })
  if got == 0 then return nil, "It's full, or doesn't take that" end
  return got, err
end
local function collect(d) return bridge("importItem", d.name, {}) end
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
local function autoCollect()
  if #storages() == 0 then return end
  for name in pairs(cfg.collect) do if DEV[name] then collect(DEV[name]) end end
end

---------------------------------------------------------------- the details panel
local PANES = {}                  -- by tab: { pane, sel=, view="info"|"set"|"sides"|"items"|"tanks", from=, opt=, con=, side= }
local function selected(P)
  local d = P.sel and DEV[P.sel]
  if d and d.tab == P.tab then return d end
end
local function editTarget(P)
  if P.view == "items" then return "search" elseif P.view == "tanks" then return "amount" end
  if P.view == "sides" then return nil end
  if P.opt then for _, o in ipairs(P.options or {}) do if o.id == P.opt then return o end end end
  if P.view == "set" and P.isConduit then return nil end
  return "name"
end

local function stackLine(label, items, range, color)
  local n, first, kinds = 0, nil, {}
  for s = range[1], range[2] do local it = items[s]; if it then n = n + it.count; first = first or it; kinds[it.name] = true end end
  if not first then return nil end
  local k = 0
  for _ in pairs(kinds) do k = k + 1 end
  local name = K.pretty(first.name)
  local tip = { label .. ":" }
  for s = range[1], range[2] do local it = items[s]; if it and #tip < 12 then tip[#tip + 1] = it.count .. " " .. K.pretty(it.name) end end
  return { text = label .. ": " .. short(n) .. (k > 1 and " in " .. k .. " kinds" or " " .. name), color = color, tip = tip }
end
local function contents(d, lines)
  if not d.m.list then return end
  local items = call(d, "list")
  if type(items) ~= "table" then return end
  local s = SLOTS[d.type]
  if not s then return end
  for _, r in ipairs { { "i", "In" }, { "o", "Out" }, { "x" } } do
    if s[r[1]] then lines[#lines + 1] = stackLine(r[2] or s.x[3], items, s[r[1]]) end
  end
end
local function tankLines(d, lines)
  for _, t in ipairs(tanksOf(d)) do
    local what = t.amount > 0 and (t.text or K.pretty(t.name)) or "Empty"
    local full = short(t.amount) .. (t.capacity and "/" .. short(t.capacity) or "")
    lines[#lines + 1] = { bar = t.capacity and t.capacity > 0 and t.amount / t.capacity or 0, color = 0x3E7BD6, text = fit((t.role and t.role .. " " or "") .. what, (18 - #full) * 6) .. " " .. full,
      tip = { (t.role and t.role .. ": " or "") .. what, short(t.amount) .. (t.capacity and " of " .. short(t.capacity) or "") .. " mB" } }
  end
end
local function infoOf(d)
  local l, st = {}, d.st
  if d.kind == "conduit" then
    if type(d.con) ~= "table" then l[1] = { text = "Needs CC Machines", color = C.warn, tip = NEEDS }; return l end
    for _, c in ipairs(d.con) do
      local s = sidesOf(c)
      l[#l + 1] = { text = conduitName(c.name) .. (#s > 0 and ": " .. #s or ""), color = #s > 0 and C.text or C.dim, tip = { conduitName(c.name) .. " conduit", #s > 0 and "Connected to a block: " .. table.concat(s, ", ") or "Only passes through here" } }
    end
    return l
  end
  local have, max = energyOf(d)
  if have and max > 0 then
    l[#l + 1] = { bar = have / max, color = have / max < 0.1 and 0xCC4C4C or 0x57A64E, text = short(have) .. "/" .. short(max) .. " FE", tip = { K.short(have) .. " of " .. K.short(max) .. " FE stored" } }
  end
  if not st then
    if not d.m.getStatus and d.kind ~= "solar" and d.kind ~= "other" then l[#l + 1] = { text = "Needs CC Machines", color = C.warn, tip = NEEDS } end
    tankLines(d, l); contents(d, l)
    if #l == 0 then l[1] = { text = d.type == "enchanter" and "Works by hand only" or "Nothing to show", color = C.dim } end
    return l
  end
  if d.kind == "bank" then
    l[#l + 1] = { text = st.blocks == 1 and "1 block" or tostring(st.blocks or "?") .. " blocks" }
    if d.net then
      local n = d.net
      l[#l + 1] = { text = math.abs(n) < 1 and "Steady" or signed(n) .. " FE/t", color = n < -1 and C.warn or C.good, tip = "In minus out, over the last 10 seconds" }
      if math.abs(n) >= 1 and max > 0 then l[#l + 1] = { text = n > 0 and "Full in " .. K.time((max - have) / n / 20) or "Empty in " .. K.time(have / -n / 20), color = C.dim } end
    end
  end
  if known(st.progress) and st.progress > 0 then l[#l + 1] = { bar = st.progress, color = 0xD9902F, text = "Progress " .. pct(st.progress) } end
  local det = st.details or {}
  if st.soul ~= nil or d.type == "powered_spawner" or d.type == "soul_engine" then l[#l + 1] = { text = "Soul: " .. (st.soul and K.pretty(st.soul) or "none"), color = st.soul and C.text or C.warn } end
  tankLines(d, l)
  contents(d, l)
  if type(st.capacitor) == "table" then l[#l + 1] = { text = (st.capacitor.displayName or K.pretty(st.capacitor.name)), color = C.dim, tip = { "Capacitor: " .. (st.capacitor.displayName or st.capacitor.name), "Uses up to " .. short(st.energy and st.energy.maxUse or 0) .. " FE/t" } } end
  if st.range then l[#l + 1] = { text = "Range " .. tostring(st.range.range) .. " of " .. tostring(st.range.max) } end
  if tonumber(det.grindingBallDamage) and det.grindingBallDamage > 0 then l[#l + 1] = { text = "Ball " .. pct(det.grindingBallDamage) .. " left", color = C.dim } end
  if d.type == "stirling_generator" and det.generationRate then l[#l + 1] = { text = "Makes " .. short(det.generationRate) .. " FE/t", color = C.dim } end
  if MODES[d.type] and det.mode then l[#l + 1] = { text = "Mode: " .. (MODES[d.type].names[det.mode] or K.pretty(det.mode)), color = C.dim } end
  if cfg.auto[d.name] then l[#l + 1] = { text = "Follows the bank", color = C.blue } end
  if st.redstoneMode == "active_with_signal" or st.redstoneMode == "active_without_signal" then l[#l + 1] = { text = "Runs: " .. RNAMES[st.redstoneMode], color = C.dim } end
  if d.anchor then l[#l + 1] = { text = d.anchor.icon and d.anchor.icon ~= "minecraft:air" and "Icon: " .. K.pretty(d.anchor.icon) or "No icon", color = C.dim } end
  return l
end

local IONAMES = { none = "None", push = "Push", pull = "Pull", both = "Push/pull", disable = "Disabled", disabled = "Disabled" }
local IO = { "none", "push", "pull", "both", "disabled" }
local function drawDetail(P)
  local p, d = P.pane, selected(P)
  P.options = {}
  if not d then
    p:head(#(p.list or {}) > 0 and "Pick one" or "", ""); p:lines({}); p:editor(nil); P.acts = {}; return p:acts({})
  end
  P.isConduit = d.kind == "conduit"
  local lines, acts = {}, {}
  if P.view == "sides" then
    P.modes = call(d, "getSideModes")
    if type(P.modes) ~= "table" then P.view = "info"; return drawDetail(P) end
    for i, s in ipairs(SIDES) do
      lines[i] = { opt = true, text = K.pretty(s) .. ": " .. (IONAMES[P.modes[s]] or K.pretty(P.modes[s] or "?")),
        tip = { "Click for the next one, shift: all six sides.", "Push: gives its results to the block there.", "Pull: takes from the block there.", "None: only lets others in and out." } }
    end
    if d.kind == "bank" then lines[7] = { text = "Of this block only", color = C.dim, tip = "The rest of the bank keeps its own sides" } end
    acts = { { "back", "Back" } }
  elseif P.view == "set" then
    if P.isConduit then
      if type(d.con) ~= "table" or #d.con == 0 then P.view = "info"; return drawDetail(P) end
      if not d.con[P.con or 0] then P.con = 1; for i, c in ipairs(d.con) do if #sidesOf(c) > 0 then P.con = i; break end end end
      local c = d.con[P.con]
      local sides = sidesOf(c)
      local at = 1
      for i, s in ipairs(sides) do if s == P.side then at = i end end
      P.side = sides[at]
      lines[1] = { opt = true, text = conduitName(c.name), off = #d.con < 2, tip = { conduitName(c.name) .. " conduit, " .. P.con .. " of " .. #d.con, "Click for the next one" } }
      lines[2] = { opt = true, text = P.side and "Side: " .. K.pretty(P.side) or "Not connected", off = #sides < 2, tip = { P.side and "The block on the " .. P.side .. " side" or "No block touches this conduit here", "Click for the next side" } }
      P.options = P.side and conduitOptions(d, c.name, P.side, c.sides[P.side].config) or {}
      P.first = 2
    else P.options, P.first = optionsOf(d), 0 end
    local room = K.LINES - P.first
    if (P.from or 0) >= #P.options then P.from = 0 end
    for i = 1, room do
      local o = P.options[P.from + i]
      if o then
        local v = showOption(o, d)
        local text = o.text .. (v and ": " .. v or "")
        local tip = { text }
        for _, t in ipairs(type(o.tip) == "table" and o.tip or { o.tip }) do tip[#tip + 1] = t end
        if o.step then tip[#tip + 1] = "Click, then change it below"
        elseif o.vals and not P.isConduit or o.bool and not P.isConduit then tip[#tip + 1] = "Shift-click: the same for every " .. d.base end
        lines[P.first + i] = { opt = true, text = (P.opt == o.id and ">" or "") .. text, tip = tip }
      end
    end
    if #P.options == 0 then lines[#lines + 1] = { text = "Nothing to set here", color = C.dim } end
    acts = { { "back", "Back" }, #P.options > room and { "more", "More", tip = "The other settings" } or nil }
  elseif P.view == "items" then
    local list, at = storages()
    lines[1] = { opt = true, text = "Storage: " .. (list[at] and list[at].text or "none"), off = #list < 2, tip = list[at] and "Which storage to use" or "Needs an RS Bridge or ME Bridge on the cable" }
    lines[2] = { opt = true, text = "Collect: " .. (cfg.collect[d.name] and "by itself" or "by hand"), tip = "By itself: puts the results in storage every 10 seconds" }
    contents(d, lines)
    if not d.m.list then lines[#lines + 1] = { text = "Can't look inside", color = C.dim, tip = { "The side with the modem is Disabled.", "Set it to None to see the contents." } } end
    acts = { { "back", "Back" }, { "collect", "Collect", tip = "Puts the results in storage now" }, hasTanks(d) and { "tanks", "Tanks", tip = "Move fluids" } or nil }
  elseif P.view == "tanks" then
    tankLines(d, lines)
    if #lines == 0 then lines[1] = { text = "Tank empty", color = C.dim } end
    for _, dir in ipairs { "fill", "empty" } do
      local _, m = kept(d, dir)
      if m then lines[#lines + 1] = { text = (dir == "fill" and "Full from " or "Empties to ") .. endName(dir == "fill" and m.from or m.to), color = C.blue, tip = { "Every 5 seconds.", "Shift-click " .. (dir == "fill" and "Fill" or "Empty") .. " to stop" } } end
    end
    local other = P.other and endName(P.other) or "?"
    acts = { { "back", "Back" }, { "fill", "Fill", tip = { "From " .. other .. " into this.", "Shift-click: keep it full, every 5 seconds" } },
      { "empty", "Empty", tip = { "From this into " .. other .. ".", "Shift-click: keep it empty, every 5 seconds" } } }
  else
    lines = infoOf(d)
    if P.isConduit and type(d.con) == "table" then
      acts = { { "set", "Settings", tip = "What each conduit does on each side" },
        { "pause", cfg.paused[d.name] and "Resume" or "Pause", tip = { "Pause: these conduits stop taking anything out,", "power too. Resume puts it back as it was." } } }
    else
      if canPower(d) then acts[1] = { "power", isOff(d) and "Turn on" or "Turn off", tip = "Shift-click: every " .. d.base .. " at once" } end
      if #optionsOf(d) > 0 and not d.dup then acts[#acts + 1] = { "set", "Settings" } end
      if d.m.setSideMode and not d.fixed then acts[#acts + 1] = { "sides", "Sides", tip = "Which side pushes or pulls" } end
      if hasItems(d) and d.kind ~= "tank" and #storages() > 0 then acts[#acts + 1] = { "items", "Items", tip = "Send items to it from storage, and collect what it made" }
      elseif hasTanks(d) then acts[#acts + 1] = { "tanks", "Tanks", tip = "Fill and empty it" } end
    end
  end
  local text, color = stateOf(d)
  p:head(labelOf(d), text, color)
  p:lines(lines)
  local a, i = {}, 0
  P.acts = {}
  for k = 1, 4 do local x = acts[k]; if x then i = i + 1; a[i] = { text = x[2], tip = x.tip }; P.acts[i] = x[1] end end
  p:acts(a)
  local e = editTarget(P)
  if e == "name" then p:editor { hint = "New name", tip = d.anchor and "Type the anchor's name and press Enter" or { "Type a name for it and press Enter.", "Empty: back to the normal name." } }
  elseif e == "search" then p:editor { hint = "Search..", ok = false, tip = "Finds items in storage. @mod works too." }
  elseif e == "amount" then p:editor { hint = "All", ok = false, tip = { "How much, in mB. Empty: as much as fits.", "Add a name to pick a fluid: 5000 water" } }
  elseif e and e.str then p:editor { hint = e.text, tip = e.tip }
  elseif e then p:editor { hint = e.text, steps = true, tip = { e.text, "- and + change it by 1, with shift by 10" } }
  else p:editor(nil) end
end

local EMPTY = { [2] = "No machines", [3] = "No power", [4] = "None yet", [5] = "No conduits", [6] = "Nothing" }
local RANK = { bank = 1, gen = 2, solar = 3, anchor = 4, tank = 5 }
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
  if not selected(P) then P.sel = list[1] and list[1].name; P.view, P.opt, P.from, P.con, P.side = "info", nil, 0, nil, nil end
  if P.view == "tanks" then
    local l, there = ends(selected(P)), false
    for _, e in ipairs(l) do if e.key == P.other then there = true end end
    if not there then P.other = l[1] and l[1].key end
    return P.pane:rows(l, P.other, "Nothing else")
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
local function feed(P)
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
  if P.view == "items" then feed(P) else P.fedAt = nil end
  if fill then prefill(P) end
end

---------------------------------------------------------------- battery rule and alerts
local function battery()
  local have, max, net, n = 0, 0, nil, 0
  for _, d in ipairs(allDevs("bank")) do
    local e = d.st and d.st.energy
    if e and not d.dup and (e.capacity or 0) > 0 then have, max, n = have + e.stored, max + e.capacity, n + 1; if d.net then net = (net or 0) + d.net end end
  end
  if n > 0 then return { n = n, have = have, max = max, fill = have / max, net = net } end
end
local function batteryRule()
  local want, any = allDevs("bank"), false
  for _, d in ipairs(allDevs("gen")) do if cfg.auto[d.name] or cfg.held[d.name] then want[#want + 1] = d; any = true end end
  if not any then return end
  quick(want)
  local b = battery()
  if not b then return end
  local f = b.fill * 100
  for _, d in ipairs(allDevs("gen")) do
    local name = d.name
    if cfg.held[name] and not isOff(d) then cfg.held[name] = nil; save()                -- somebody turned it on by hand
    elseif cfg.held[name] and (f <= cfg.lo or not cfg.auto[name]) then
      if power(d, true) then cfg.held[name] = nil; save(); say(labelOf(d) .. " started, bank " .. math.floor(f) .. "%") end
    elseif cfg.auto[name] and not cfg.held[name] and f >= cfg.hi and canPower(d) and not isOff(d) then
      if power(d, false) then cfg.held[name] = true; save(); say(labelOf(d) .. " stopped, bank " .. math.floor(f) .. "%", C.warn) end
    end
  end
end

local alerts, told, waiting = {}, {}, {}
local function findAlerts()
  local out = {}
  for _, d in ipairs(allDevs()) do
    if d.seen and not d.dup and (d.m.getStatus or d.m.getConduits) then
      local t, c, g = stateOf(d)
      if g == "stuck" then out[#out + 1] = { key = d.name .. t, text = labelOf(d) .. ": " .. t:lower(), color = c } end
    end
  end
  local b = battery()
  if b and b.fill < 0.05 then table.insert(out, 1, { key = "bank", text = "Capacitor Bank almost empty", color = C.bad }) end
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
  pcall(peripheral.call, box, "sendMessage", text, { prefix = "Ender IO" })
end

---------------------------------------------------------------- overview (tab 1) and settings (tab 7)
local GROUPS = { { "Machines", { "machine" } }, { "Generators", { "gen" } }, { "Spawners", { "area" }, "powered_spawner" }, { "Area", { "area" }, false },
  { "Conduits", { "conduit" } }, { "Other", { "tank", "anchor" } } }
local ALERTS = 3
local function buildOverview()
  app:add { type = "bar", id = "o_bat", page = 1, x = 5, y = 22, w = 246, h = 13, value = 0, text = "", color = 0x57A64E }
  app:label("o_net", 1, 5, 39, 120, "", C.dim); app:label("o_time", 1, 129, 39, 122, "", C.dim)
  for i = 1, #GROUPS do
    local y = 56 + (i - 1) * 12
    app:add { type = "rect", id = "o_led" .. i, page = 1, x = 5, y = y, w = 3, h = 8, color = C.dim, visible = false }
    app:label("o_name" .. i, 1, 11, y, 62, ""); app:label("o_state" .. i, 1, 75, y, 176, "")
  end
  for i = 1, ALERTS do app:label("o_al" .. i, 1, 5, 130 + (i - 1) * 10, 246, "") end
  app:button("o_off", 1, 5, 161, 80, 13, "Machines off", "Click twice: turns off every machine on the Machines tab")
  app:button("o_on", 1, 88, 161, 80, 13, "Machines on", "Turns on the machines that are off")
  app:button("o_spawn", 1, 171, 161, 80, 13, "Spawners off", "Every Powered Spawner at once")
end
local function groupDevs(g)
  local out = {}
  for _, k in ipairs(g[2]) do for _, d in ipairs(allDevs(k)) do
    if g[3] == nil or g[3] == d.type or g[3] == false and d.type ~= "powered_spawner" then out[#out + 1] = d end
  end end
  return out
end
local function drawOverview()
  local b = battery()
  if b then
    app:set("o_bat", { value = b.fill, text = short(b.have) .. " of " .. short(b.max) .. " FE (" .. pct(b.fill) .. ")", color = b.fill < 0.1 and 0xCC4C4C or b.fill < 0.3 and 0xD9902F or 0x57A64E })
    local n = b.net
    app:set("o_net", { text = not n and "Measuring.." or math.abs(n) < 1 and "Steady" or signed(n) .. " FE/t", color = n and n < -1 and C.warn or C.good, tooltip = "What goes into the banks minus what goes out" })
    app:set("o_time", { text = n and math.abs(n) >= 1 and (n > 0 and "Full in " .. K.time((b.max - b.have) / n / 20) or "Empty in " .. K.time(b.have / -n / 20)) or "" })
  else
    app:set("o_bat", { value = 0, text = ADDON and "No Capacitor Bank on the cable" or "Needs the CC Machines add-on" })
    app:set("o_net", { text = "", tooltip = NIL }); app:set("o_time", { text = "" })
  end
  local offn, onn = 0, 0
  local row = 0
  for _, g in ipairs(GROUPS) do
    local list = groupDevs(g)
    if #list > 0 then
      row = row + 1
      local n = { on = 0, idle = 0, stuck = 0, off = 0 }
      for _, d in ipairs(list) do local _, _, s = stateOf(d); n[s] = n[s] + 1; if d.kind == "machine" and canPower(d) then if s == "off" then offn = offn + 1 else onn = onn + 1 end end end
      local parts = {}
      for _, k in ipairs { { "on", g[1] == "Machines" and " working" or " on" }, { "stuck", " stuck" }, { "off", " off" }, { "idle", " idle" } } do if n[k[1]] > 0 then parts[#parts + 1] = n[k[1]] .. k[2] end end
      if not ADDON or g[2][1] == "tank" then parts = { #list .. (g[1] == "Other" and (#list == 1 and " tank or anchor" or " tanks and anchors") or " on the cable") } end
      local text = table.concat(parts, ", ")
      local color = n.stuck > 0 and C.warn or n.on > 0 and C.good or C.dim
      app:set("o_led" .. row, { visible = true, color = color }); app:set("o_name" .. row, { text = g[1] }); app:set("o_state" .. row, { text = fit(text, 176), color = color, tooltip = { g[1] .. ": " .. text } })
    end
  end
  for i = row + 1, #GROUPS do app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "" }); app:set("o_state" .. i, { text = "", tooltip = NIL }) end
  local note = #ORDER == 0 and "No Ender IO blocks found yet. Put a wired modem on each machine, right-click it so it lights red, and join it to this computer with networking cable."
    or not ADDON and "CC Machines add-on is not installed, so this only watches and moves items."
  if note then
    local t = K.wrap(note, 246, ALERTS)
    for i = 1, ALERTS do app:set("o_al" .. i, { text = t[i] or "", color = C.warn, tooltip = K.wrap(note, 240) }) end
  else
    for i = 1, ALERTS do
      local a = alerts[i]
      if i == ALERTS and #alerts > ALERTS then a = { text = "and " .. (#alerts - ALERTS + 1) .. " more", color = C.dim } end
      app:set("o_al" .. i, { text = a and fit(a.text, 246) or i == 1 and "No alerts" or "", color = a and a.color or C.dim, tooltip = a and #a.text > 40 and K.wrap(a.text, 240) or NIL })
    end
  end
  local spawn, sOn = 0, false
  for _, d in ipairs(allDevs("area")) do if d.type == "powered_spawner" and canPower(d) then spawn = spawn + 1; if not isOff(d) then sOn = true end end end
  app:set("o_off", { visible = ADDON, enabled = onn > 0 }); app:set("o_on", { visible = ADDON, enabled = offn > 0 })
  app:set("o_spawn", { visible = spawn > 0, text = sOn and "Spawners off" or "Spawners on" })
end

local SETS = {
  { "hi", "Bank: stop at", 5, 10, 100, "%", tip = "Generators set to follow the bank stop here" },
  { "lo", "Bank: start at", 5, 0, 95, "%", tip = "Generators set to follow the bank start again here" },
  { "chat", "Chat alerts", bool = true, tip = { "Tells in chat when a machine gets stuck.", "Needs an Advanced Peripherals Chat Box on the cable" } },
  { "wall", "Show on the wall", bool = true, tip = "Mirrors this menu on the Tom's Peripherals wall. Only one app can use a wall." },
}
local function buildSettings()
  for i, s in ipairs(SETS) do
    local y = 22 + (i - 1) * 18
    app:add { type = "label", id = "s_l" .. i, page = 7, x = 5, y = y + 3, w = 130, h = 10, text = s[2], color = C.text, tooltip = s.tip }
    if s.bool then app:button("s_b" .. i, 7, 137, y, 114, 14, "", s.tip)
    else
      app:button("s_m" .. i, 7, 137, y, 20, 14, "-"); app:button("s_p" .. i, 7, 231, y, 20, 14, "+")
      app:add { type = "label", id = "s_v" .. i, page = 7, x = 159, y = y + 3, w = 70, h = 10, align = "center", text = "" }
    end
  end
  app:label("s_h1", 7, 5, 100, 246, "To make a generator follow the bank:", C.dim)
  app:label("s_h2", 7, 5, 110, 246, "Power tab, Settings, Follow bank.", C.dim)
  app:label("s_add", 7, 5, 128, 246, "")
  app:label("s_ver", 7, 5, 138, 246, "eio " .. VERSION, C.dim)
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
  app:set("s_add", { text = not found and "" or ADDON and "CC Machines add-on: working" or "CC Machines add-on: not installed", color = ADDON and C.good or C.bad, tooltip = not ADDON and NEEDS or NIL })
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

local function submit(P, d, text)
  local e = editTarget(P)
  if e == nil or e == "search" or e == "amount" then return end
  text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if e == "name" then
    if d.m.setAnchor then
      local ok, err = call(d, "setAnchor", { name = text:sub(1, 32) })
      report(ok, err, text ~= "" and "Anchor is now called " .. text or "Name removed")
    else
      cfg.names[d.name] = text ~= "" and text:sub(1, 32) or nil
      save(); say(text ~= "" and "Now called " .. text or "Back to its normal name")
    end
    P.pane:value("")
  elseif e.str then
    if text == "" then return end
    local ok, err = e.set(d, text)
    report(ok, err, e.text .. " changed")
    if ok then P.pane:value("") end
  else
    local n = tonumber((text:gsub(",", "")))
    if not n then return say("Type a number", C.warn) end
    local v, err = putNumber(e, d, n)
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
    if not name and isStorage(from) then return say("Type what to put in, for example: 5000 water", C.warn) end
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
  if o.step or o.str then P.opt = o.id; return redraw(P, true) end
  P.opt = nil
  if o.run then
    if o.sure and not sure(o.id .. d.name, o.sure) then return redraw(P) end
    local ok, err = call(d, o.run)
    report(ok, err, o.done)
  else
    local v = nextValue(o, d, shift and P.isConduit)
    local ok, err = o.set(d, v)
    if ok and shift and not P.isConduit then
      local n, bad = 1, nil
      local others = sameKind(d)
      quick(others)
      for _, x in ipairs(others) do if x ~= d and x.st then local ok2, e2 = o.set(x, v); if ok2 then n = n + 1 else bad = labelOf(x) .. ": " .. tostring(e2) end end end
      say(bad or "Set on " .. n .. " x " .. d.base, bad and C.warn or C.good)
    elseif not ok then say(tostring(err):find("disconnect") and "Must put in or take out, or use Pause" or err or "That didn't work", C.bad) end
  end
  redraw(P, true)
end

local function paneClick(P, what, who, shift)
  local p, d = P.pane, selected(P)
  local row = tonumber(what:match("^row(%d)$"))
  if row then
    local r = p.list and p.list[(p.at - 1) * K.ROWS + row]
    if not r then return end
    if P.view == "tanks" then P.other = r.key; return redraw(P) end
    if P.sel ~= r.key then P.sel, P.view, P.opt, P.from, P.con, P.side = r.key, "info", nil, 0, nil, nil end
    return redraw(P, true)
  end
  if what == "prev" then p.at = p.at - 1; return redraw(P) end
  if what == "next" then p.at = p.at + 1; return redraw(P) end
  if not d then return end
  local opt, act = tonumber(what:match("^opt(%d)$")), tonumber(what:match("^act(%d)$"))
  if opt and P.view == "set" then
    if P.isConduit and opt == 1 then P.con = P.con % #d.con + 1; P.side, P.opt, P.from = nil, nil, 0; return redraw(P, true) end
    if P.isConduit and opt == 2 then
      local s, at = sidesOf(d.con[P.con] or {}), 0
      for i, x in ipairs(s) do if x == P.side then at = i end end
      P.side, P.opt = s[at % math.max(1, #s) + 1], nil
      return redraw(P, true)
    end
    return clickOption(P, d, P.options[(P.from or 0) + opt - (P.first or 0)], shift)
  elseif opt and P.view == "sides" then
    local s = SIDES[opt]
    local now = P.modes and P.modes[s]
    if now == "disable" then now = "disabled" end
    local at, bad = 0, nil
    for i, x in ipairs(IO) do if x == now then at = i end end
    local v = IO[at % #IO + 1]
    if shift then v = now end
    for _, side in ipairs(shift and SIDES or { s }) do local ok, e = call(d, "setSideMode", side, v); if not ok then bad = e end end
    if bad then say(bad, C.bad) elseif shift then say("All sides: " .. IONAMES[v]) end
  elseif opt and P.view == "items" then
    if opt == 1 then
      local list, at = storages()
      if #list > 1 then cfg.store = list[at % #list + 1].name; save(); P.fedAt = nil end
    elseif opt == 2 then cfg.collect[d.name] = not cfg.collect[d.name] or nil; save() end
  elseif act then
    local a = P.acts and P.acts[act]
    if a == "power" then togglePower(d, shift)
    elseif a == "pause" then
      local on = not cfg.paused[d.name]
      local n, err = pauseConduits(d, on)
      report(n, err, on and "Paused, " .. tostring(n) .. (n == 1 and " side" or " sides") or "Running again as before")
    elseif a == "items" then
      P.view, P.opt, P.from = "items", nil, 0
      say("Click an item: 64, right: 1, shift: fill")
      return redraw(P, true)
    elseif a == "set" or a == "sides" then P.view, P.opt, P.from = a, nil, 0; return redraw(P, true)
    elseif a == "tanks" then
      P.view, P.opt, P.from, P.listAt = "tanks", nil, 0, p.at
      p.at = 1
      say("Pick the other end on the left")
      return redraw(P, true)
    elseif a == "fill" or a == "empty" then fillOrEmpty(P, d, a, app:typed(who, p.id .. "edit"), shift)
    elseif a == "back" then
      if P.view == "tanks" then p.at = P.listAt or 1 end
      P.view, P.opt, P.from = "info", nil, 0
      return redraw(P, true)
    elseif a == "more" then P.from = (P.from or 0) + K.LINES - (P.first or 0); P.opt = nil
    elseif a == "collect" then
      local n, err = collect(d)
      report(n, err, n == 0 and "Nothing to collect" or n and "Collected " .. short(n) .. (n == 1 and " item" or " items"))
      P.fedAt = nil
    end
  elseif what == "minus" or what == "plus" then
    local e = editTarget(P)
    if type(e) ~= "table" or not e.step then return end
    local v = e.get(d)
    if v == nil then return end
    local n, err = putNumber(e, d, v + (what == "plus" and 1 or -1) * e.step * (shift and 10 or 1))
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
  if id == "o_off" or id == "o_on" then
    local on, list = id == "o_on", {}
    if not on and not sure("alloff", "Click again to turn off every machine") then return end
    local all = allDevs("machine")
    quick(all)
    for _, d in ipairs(all) do if canPower(d) and isOff(d) == on then list[#list + 1] = d end end
    local n, bad = powerMany(list, on)
    say(bad or ((on and "Turned on " or "Turned off ") .. n .. (n == 1 and " machine" or " machines")), bad and C.warn or C.good)
    quick(list); findAlerts(); drawOverview()
  elseif id == "o_spawn" then
    local list, any = {}, false
    for _, d in ipairs(allDevs("area")) do if d.type == "powered_spawner" then list[#list + 1] = d end end
    quick(list)
    for _, d in ipairs(list) do if canPower(d) and not isOff(d) then any = true end end
    local todo = {}
    for _, d in ipairs(list) do if canPower(d) and isOff(d) == not any then todo[#todo + 1] = d end end
    local n, bad = powerMany(todo, not any)
    say(bad or ((any and "Turned off " or "Turned on ") .. n .. (n == 1 and " spawner" or " spawners")), bad and C.warn or C.good)
    quick(list); findAlerts(); drawOverview()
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
  elseif tab == 7 then drawSettings()
  elseif PANES[tab] then redraw(PANES[tab], fill) end
end
local function live()
  local tabs = {}
  for _, t in pairs(app.tab) do tabs[t] = true end
  if not next(tabs) and app.wallOn then tabs[1] = true end
  for t in pairs(tabs) do if t ~= 7 then showTab(t) end end
end
local function ticks()
  local n = 0
  while true do
    sleep(1)
    n = n + 1
    if app.T then
      if app:viewers() > 0 and n % 2 == 0 or app.wallOn and n % 5 == 0 then app:push("main", "live", live) end
      if n % 5 == 0 then app:push("main", "battery", batteryRule) end
      if n % 10 == 0 and next(cfg.collect) then app:push("main", "collect", autoCollect) end
      if n % 5 == 0 and next(cfg.keep) then app:push("main", "keep", keepMoving) end
      if n % 15 == 0 and app:viewers() > app:viewers(1) then app:push("main", "sums", sums) end
      if n % 30 == 0 and cfg.chat then app:push("main", "chat", function() sums(); chatAlerts() end) end
      if app.msgAt and os.clock() - app.msgAt > 10 then app.msgAt = nil; app:push("main", "msg", function() app:set("msg", { text = "", tooltip = NIL }) end) end
    end
    if n % 30 == 0 then app:push("main", "scan", function() if app.T and scan() then live(); drawSettings() end end) end
  end
end

---------------------------------------------------------------- start
print("eio " .. VERSION)
do
  local ok, why = app:connect()
  if not ok then error(why, 0) end
end
app:add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 26, color = 0x3F7F78, tabs = {
  { item = "minecraft:clock", tooltip = "Overview" },
  { item = "enderio:alloy_smelter", tooltip = "Machines" },
  { item = "enderio:vibrant_capacitor_bank", tooltip = "Capacitor Banks and generators" },
  { item = "enderio:powered_spawner", tooltip = "Spawners, vacuums, obelisks and chargers" },
  { item = "enderio:yeta_wrench", tooltip = "Conduits" },
  { item = "enderio:travel_anchor", tooltip = "Travel Anchors, tanks and the rest" },
  { item = "minecraft:comparator", tooltip = "Settings" } } }
app:label("count", nil, 196, 7, 56, "")
app:label("msg", nil, 5, 178, 246, "")
app.msgPx = 246
buildOverview(); buildSettings()
for tab = 2, 6 do
  local id = "p" .. tab
  local P = { tab = tab, view = "info", from = 0 }
  P.pane = app:pane(id, tab)
  PANES[tab], PREFIX[id] = P, P
end
-- one app per wall: only take it unasked when this is the only Menu Terminal around
app.wallOn = cfg.wall
if app.wallOn == nil then app.wallOn = #K.names("menu_terminal") == 1 and peripheral.find("tm_gpu") ~= nil end
scan()
app:push("main", "live", function() live(); drawSettings(); showTab(1) end)

print("Ready on " .. app.TN .. ". Right-click it.")
print(#ORDER .. " Ender IO blocks on the cable")
if not ADDON then printError("The CC Machines add-on isn't on the server, so this can only watch and move items.") end
print(app.wallOn and "Wall mirror on" or "Wall mirror off (last tab turns it on)")

parallel.waitForAny(
  function() app:worker("main") end,
  function() app:events {
    tab = function(who, tab, opened)
      local P = PANES[tab]
      if P and (P.view == "items" or P.view == "tanks") and app:viewers(tab) < 2 then P.view = "info" end   -- nobody was using it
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

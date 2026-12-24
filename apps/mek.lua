-- mek: watch and control Mekanism from a Menu Terminal (cc_menus). Right-click the terminal to open it.
--   mek                    run it
--   mek menu_terminal_1    run it on that Menu Terminal (remembered)
--   mek startup            run it, and start it whenever this computer boots
-- Needs panelkit.lua and menuwall.lua next to it. Everything it controls must be on the computer's cable
-- (wired modem on the machine, right-clicked). Covers Mekanism, Generators and More Machine (mekmm).
local VERSION = "1.2.0"
local DIR = fs.getDir(shell.getRunningProgram())
local K = require("panelkit")
local C, NIL, fit, short = K.C, K.NIL, K.fit, K.short

local SAVE = fs.combine(DIR, "mek.sys")
local cfg = K.load(SAVE, {})
local DEF = { scram = true, heat = 1000, coolant = 15, waste = 90, hi = 95, lo = 50, chat = true }
for k, v in pairs(DEF) do if cfg[k] == nil then cfg[k] = v end end
cfg.names = cfg.names or {}       -- peripheral name -> the player's own name for it
cfg.off = cfg.off or {}           -- turned off here -> redstone mode to go back to
cfg.auto = cfg.auto or {}         -- follows the battery rule
cfg.held = cfg.held or {}         -- turned off by the battery rule
cfg.trips = cfg.trips or {}       -- reactor -> why auto-scram stopped it
cfg.keep = cfg.keep or {}         -- machine -> list of { from=, to=, kind=, name=, tank= } moved again every 5 seconds
cfg.io = cfg.io or {}             -- machine -> { inp=, out= inventory that feeds / empties it, auto= collect by itself }
local function save() K.save(SAVE, cfg) end

local arg1 = ...
if arg1 == "startup" then
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone. Add this line to it: shell.run(\"bg mek\")")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "mek") .. '")\n'); f.close()
    print("mek will start on boot")
  end
elseif arg1 then cfg.terminal = arg1; save() end

local app = K.new { id = "mek", title = "Mekanism", width = 256, height = 192, terminal = cfg.terminal }
local function say(t, c) app:say(t, c) end

-- Mekanism counts in Joules, everyone else in FE
local RATE = 0.4
do
  local h = _G.mekanismEnergyHelper or mekanismEnergyHelper
  if h then local ok, v = pcall(h.joulesToFE, 1000000); if ok and tonumber(v) and v > 0 then RATE = v / 1000000 end end
end
local function fe(j) return short((tonumber(j) or 0) * RATE) end

---------------------------------------------------------------- devices
local DEV, ORDER = {}, {}         -- by peripheral name; sorted names
local TAB = { multi = 2, machine = 3, power = 4, store = 5, miner = 6 }

-- which multiblock (or thing) a peripheral is, told by its methods, so add-on machines work too
local KINDS = {
  { "fission", "scram", tab = "multi", name = "Fission Reactor", rank = 1 },
  { "fusion", "getInjectionRate", tab = "multi", name = "Fusion Reactor", rank = 2 },
  { "turbine", "getBlades", tab = "multi", name = "Turbine", rank = 3 },
  { "boiler", "getBoilRate", tab = "multi", name = "Boiler", rank = 4 },
  { "matrix", "getInstalledCells", tab = "multi", name = "Induction Matrix", rank = 5 },
  { "sps", "getProcessRate", tab = "multi", name = "SPS", rank = 6 },
  { "evap", "getActiveSolars", tab = "multi", name = "Evaporation Plant", rank = 7 },
  { "tank", "getTankCapacity", tab = "multi", name = "Dynamic Tank", rank = 8 },
  { "miner", "getToMine", tab = "miner" },
  { "gen", "getMaxOutput", tab = "power" },
  { "cube", "getDischargeItem", tab = "power" },
  { "qio", "getFrequencyItemCapacity", tab = "store" },
  { "machine", "getEnergyUsage", tab = "machine" },
  { "machine", "getRecipeProgress", tab = "machine" },
}
local UNFORMED = { boilerValve = "Boiler", inductionPort = "Induction Matrix", turbineValve = "Turbine", dynamicValve = "Dynamic Tank",
  spsPort = "SPS", fissionReactorLogicAdapter = "Fission Reactor", fusionReactorLogicAdapter = "Fusion Reactor",
  thermalEvaporationController = "Evaporation Plant", thermalEvaporationValve = "Evaporation Plant" }
local PORTS = { fissionReactorPort = "Fission Port", fusionReactorPort = "Fusion Port" }

-- item id for a peripheral type (for icons)
local GEN = { "fission", "fusion", "turbine", "^heat_gen", "^bio_gen", "solar_gen", "^wind_gen", "^gas_burn" }
local MORE = { "^large_", "^cnc_", "^presser", "replicat", "recycl", "plant", "ambient", "^wireless", "^solar_heat", "_mid_", "_max_" }
local BASEF = { smelting = 1, enriching = 1, crushing = 1, compressing = 1, combining = 1, purifying = 1, injecting = 1, infusing = 1, sawing = 1 }
local function iconOf(ptype)
  local s = K.snake(ptype)
  if s == "item_replicator" then s = "replicator" end
  for _, m in ipairs(MORE) do if s:find(m) then return "mekmm:" .. s end end
  for _, m in ipairs(GEN) do if s:find(m) then return "mekanismgenerators:" .. s end end
  local f = s:match("^%a+_(.+)_factory$")
  if f and not BASEF[f] then return "mekmm:" .. s end
  return "mekanism:" .. s
end

local function call(d, fn, ...)
  local r = table.pack(pcall(peripheral.call, d.name, fn, ...))
  if not r[1] then return nil, K.err(r[2]) end
  return r[2] == nil and true or r[2]
end
-- Reads many methods of many devices side by side. want = { {device, {"getEnergy", ...}}, ... } -> device.v[method]
local function read(want)
  local jobs = {}
  for _, w in ipairs(want) do
    local d = w[1]
    for _, fn in ipairs(w[2]) do
      if d.m[fn] then jobs[#jobs + 1] = function()
        local ok, v = pcall(peripheral.call, d.name, fn)
        if ok then d.v[fn] = v else d.v[fn] = nil end
      end end
    end
  end
  K.together(jobs)
end

local stateOf
local function labelOf(d) return cfg.names[d.name] or d.label end

local function nice(t) return (K.words(t):gsub("Qio", "QIO"):gsub("Cnc", "CNC")) end
local function classify(d)
  local t, m = d.type, d.m
  for _, k in ipairs(KINDS) do
    if m[k[2]] then d.kind, d.tab, d.base, d.rank = k[1], TAB[k.tab], k.name or nice(t), k.rank or 50; break end
  end
  if not d.kind then
    if PORTS[t] then d.kind, d.tab, d.base, d.rank = "port", TAB.multi, PORTS[t], 20
    elseif m.isFormed then d.kind, d.tab, d.base, d.rank = "unformed", TAB.multi, UNFORMED[t] or nice(t), 15
    else d.kind, d.tab, d.base, d.rank = "other", TAB.store, nice(t), 50 end
  end
  -- tanks: every getXFilledPercentage that comes with getX and getXCapacity
  d.tanks = {}
  for fn in pairs(m) do
    local x = fn:match("^get(.*)FilledPercentage$")
    if x and x ~= "Energy" and (m["get" .. x] or x == "" and (m.getStored or m.getBuffer)) then d.tanks[#d.tanks + 1] = x end
  end
  table.sort(d.tanks)
end

-- Finds everything Mekanism on the cable. Returns true if something changed.
local function scan()
  local seen, changed = {}, false
  for _, name in ipairs(peripheral.getNames()) do
    local t = peripheral.getType(name)
    local list = t and not K.isSide(name) and peripheral.getMethods(name) or t and t ~= "modem" and peripheral.getMethods(name) or nil
    if list then
      local m, n = {}, 0
      for _, fn in ipairs(list) do if not m[fn] then m[fn] = true; n = n + 1 end end
      -- every Mekanism block has help() plus one of these
      if m.help and (m.getDirection or m.getComparatorLevel or m.getSecurityMode or m.isFormed or m.getEnergy or m.getBuffer or m.getStored) then
        seen[name] = true
        local d = DEV[name]
        if not d or d.type ~= t or d.count ~= n or d.m.scram ~= m.scram or d.m.getEnergyUsage ~= m.getEnergyUsage then
          d = { name = name, type = t, m = m, count = n, v = {}, icon = iconOf(t) }
          classify(d)
          DEV[name] = d
          changed = true
        end
      end
    end
  end
  for name in pairs(DEV) do if not seen[name] then DEV[name] = nil; changed = true end end
  if not changed then return false end
  -- several valves of one multiblock: the first speaks for it, the others only show their own port mode
  local want = {}
  for _, d in pairs(DEV) do d.dup = nil; if d.m.getMinPos then want[#want + 1] = { d, { "getMinPos" } } end end
  read(want)
  ORDER = {}
  for name in pairs(DEV) do ORDER[#ORDER + 1] = name end
  table.sort(ORDER, function(a, b)
    local na, nb = tonumber(a:match("_(%d+)$")) or 0, tonumber(b:match("_(%d+)$")) or 0
    if na ~= nb then return na < nb end
    return a < b
  end)
  local first, count, total = {}, {}, {}
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    local p = d.v.getMinPos
    if type(p) == "table" then
      local key = d.kind .. " " .. tostring(p.x) .. " " .. tostring(p.y) .. " " .. tostring(p.z)
      if first[key] then d.dup = first[key]; d.rank = 20 else first[key] = name end
    end
    d.group = d.base .. (d.dup and " valve" or "")
    total[d.group] = (total[d.group] or 0) + 1
  end
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    count[d.group] = (count[d.group] or 0) + 1
    d.label = d.group .. (total[d.group] > 1 and (" " .. count[d.group]) or "")
  end
  return true
end

---------------------------------------------------------------- what each kind reads
local QUICK = {
  fission = { "getStatus", "getTemperature", "getDamagePercent", "getActualBurnRate", "getBurnRate", "getCoolantFilledPercentage", "getWasteFilledPercentage",
    "getHeatedCoolantFilledPercentage", "getFuelFilledPercentage", "isForceDisabled" },
  fusion = { "isIgnited", "getPlasmaTemperature", "getCaseTemperature", "getInjectionRate", "getProductionRate" },
  turbine = { "getProductionRate", "getMaxProduction", "getFlowRate", "getMaxFlowRate", "getSteamFilledPercentage" },
  boiler = { "getBoilRate", "getMaxBoilRate", "getTemperature", "getWaterFilledPercentage" },
  matrix = { "getEnergy", "getMaxEnergy", "getLastInput", "getLastOutput", "getTransferCap" },
  sps = { "getProcessRate" }, evap = { "getProductionAmount", "getTemperature" }, tank = { "getFilledPercentage", "getStored" },
  miner = { "isRunning", "getState", "getToMine", "getEnergyUsage" },
  gen = { "getProductionRate", "getMaxOutput", "getRedstoneMode" }, cube = { "getEnergy", "getMaxEnergy" },
  qio = { "getFrequencyItemPercentage" },
  machine = { "getEnergyUsage", "getEnergyFilledPercentage", "getRedstoneMode" },
  port = { "getMode" }, unformed = { "isFormed" },
  other = { "getFilledPercentage", "getStored", "getRedstoneMode", "getStatus", "isVibrating", "isRunning" },
}
local function quick(list)
  local want = {}
  for _, d in ipairs(list) do want[#want + 1] = { d, QUICK[d.kind] } end
  read(want)
  for _, d in ipairs(list) do d.seen = true end
end

local function pct(x) return math.floor((tonumber(x) or 0) * 100 + 0.5) .. "%" end
local function temp(x) return x and (short(math.floor(x)) .. " K") or "?" end
local function amount(s) return type(s) == "table" and (s.amount or s.count) or tonumber(s) or 0 end
local function stackName(s)
  if type(s) ~= "table" or not s.name or amount(s) == 0 or s.name:find("empty") or s.name == "minecraft:air" then return nil end
  return K.pretty(s.name)
end

-- short state of a device: text, colour, is it running
function stateOf(d)
  local v, k = d.v, d.kind
  if not d.seen then return "...", C.dim, false end
  if cfg.trips[d.name] and not v.getStatus then return "Auto-scram: " .. cfg.trips[d.name], C.bad, false end
  if k == "fission" then
    if v.getStatus == nil then return "No answer", C.bad, false end
    if v.isForceDisabled then return "Locked, too damaged", C.bad, false end
    if v.getStatus then
      local hot = (v.getTemperature or 0) >= cfg.heat or (v.getDamagePercent or 0) > 0
      return "Burning " .. short(v.getActualBurnRate) .. " mB/t", hot and C.bad or C.good, true
    end
    return "Stopped", C.dim, false
  elseif k == "fusion" then
    if v.isIgnited then return "Ignited " .. fe(v.getProductionRate) .. "/t", C.good, true end
    return "Not ignited", C.dim, false
  elseif k == "turbine" then
    local on = (v.getProductionRate or 0) > 0
    return on and (fe(v.getProductionRate) .. " FE/t") or "No steam", on and C.good or C.dim, on
  elseif k == "boiler" then
    local on = (v.getBoilRate or 0) > 0
    return on and (short(v.getBoilRate) .. " mB/t steam") or "Not boiling", on and C.good or C.dim, on
  elseif k == "matrix" then
    local e, m = v.getEnergy or 0, v.getMaxEnergy or 0
    local net = (v.getLastInput or 0) - (v.getLastOutput or 0)
    return (m > 0 and pct(e / m) or "Empty") .. (net ~= 0 and ((net > 0 and " +" or " ") .. fe(net) .. "/t") or ""), net < 0 and C.warn or C.good, true
  elseif k == "sps" then
    local on = (v.getProcessRate or 0) > 0
    return on and (short(v.getProcessRate) .. " mB/t") or "Idle", on and C.good or C.dim, on
  elseif k == "evap" then
    local on = (v.getProductionAmount or 0) > 0
    return on and (short(v.getProductionAmount) .. " mB/t") or "Idle", on and C.good or C.dim, on
  elseif k == "tank" then return pct(v.getFilledPercentage) .. " full", C.text, true
  elseif k == "miner" then
    if v.isRunning and v.getState == "SEARCHING" then return "Searching, " .. short(v.getToMine), C.warn, true end
    if v.isRunning then
      if (v.getToMine or 0) == 0 then return "Done", C.good, true end
      return short(v.getToMine) .. " left", C.good, true
    end
    return v.getState == "IDLE" and "Ready" or "Stopped", C.dim, false
  elseif k == "port" then
    local m = v.getMode
    if type(m) == "boolean" then m = m and "Output" or "Input" end
    return m and K.pretty(tostring(m):lower()) or "?", C.text, true
  elseif k == "unformed" then return "Not built right", C.warn, false
  elseif k == "cube" then
    local m = v.getMaxEnergy or 0
    return m > 0 and pct((v.getEnergy or 0) / m) or "?", C.text, true
  elseif k == "qio" then
    if v.getFrequencyItemPercentage == nil then return "No frequency", C.warn, false end
    return pct(v.getFrequencyItemPercentage) .. " full", C.text, true
  elseif k == "gen" then
    if cfg.held[d.name] then return "Off, battery full", C.warn, false end
    if cfg.off[d.name] then return "Off", C.dim, false end
    local on = (v.getProductionRate or 0) > 0
    return on and (fe(v.getProductionRate) .. " FE/t") or "Idle", on and C.good or C.dim, on
  end
  if cfg.off[d.name] then return "Off", C.dim, false end
  if k == "machine" then
    if (v.getEnergyUsage or 0) > 0 then return "Working", C.good, true end
    if d.m.getEnergyFilledPercentage and (v.getEnergyFilledPercentage or 1) <= 0.001 then return "No power", C.bad, false end
    if v.getRedstoneMode == "HIGH" then return "Waits for redstone", C.warn, false end
    return "Idle", C.dim, false
  end
  if type(v.getStatus) == "string" then return K.pretty(v.getStatus), C.text, true end
  if v.isVibrating ~= nil then return v.isVibrating and "Running" or "Idle", C.text, v.isVibrating end
  if d.type:find("Bin$") then local s = v.getStored; return stackName(s) and (short(amount(s)) .. " " .. stackName(s)) or "Empty", C.text, true end
  if v.getFilledPercentage then return pct(v.getFilledPercentage) .. " full", C.text, true end
  return "", C.dim, true
end

---------------------------------------------------------------- turning things on and off
local function plain(err)
  err = tostring(err)
  if err:find("security") then return "It's private. Set its security to Public first." end
  if err:find("stopped and reset") then return "Press Reset first, then change it" end
  return err
end
local function canPower(d)
  if d.dup then return false end
  return d.kind == "fission" or d.kind == "miner" or (d.m.setRedstoneMode and d.kind ~= "fusion" and d.kind ~= "unformed") or false
end
local function isOn(d)
  if d.kind == "fission" then return d.v.getStatus == true end
  if d.kind == "miner" then return d.v.isRunning == true end
  return cfg.off[d.name] == nil
end
-- Mekanism machines have no off switch for computers. Off = "only with a redstone signal", or the reverse if it has one.
local function power(d, on)
  local ok, err
  if d.kind == "fission" then
    ok, err = call(d, on and "activate" or "scram")
    if ok and on then cfg.trips[d.name] = nil end
  elseif d.kind == "miner" then ok, err = call(d, on and "start" or "stop")
  elseif on then
    ok, err = call(d, "setRedstoneMode", cfg.off[d.name] or "DISABLED")
    if ok then cfg.off[d.name] = nil end
  else
    if cfg.off[d.name] then return true end
    local was = call(d, "getRedstoneMode")
    ok, err = call(d, "setRedstoneMode", "HIGH")
    if ok then
      cfg.off[d.name] = type(was) == "string" and was ~= "HIGH" and was or "DISABLED"
      local fn = d.m.getEnergyUsage and "getEnergyUsage" or d.m.getProductionRate and "getProductionRate"
      if fn then
        sleep(0.25)
        if (tonumber(call(d, fn)) or 0) > 0 then call(d, "setRedstoneMode", "LOW") end   -- it has a signal: reverse it
      end
    end
  end
  if not ok then return false, plain(err) end
  return true
end
local function powerMany(list, on)
  local jobs, n, bad = {}, 0, nil
  for _, d in ipairs(list) do jobs[#jobs + 1] = function() local ok, e = power(d, on); if ok then n = n + 1 else bad = labelOf(d) .. ": " .. tostring(e) end end end
  K.together(jobs, 30)
  save()
  return n, bad
end

---------------------------------------------------------------- settings a player can change, found by method
local RS = { DISABLED = "Ignored", HIGH = "Needs signal", LOW = "Stops on signal", PULSE = "Pulse" }
local GAS = { "IDLE", "DUMPING_EXCESS", "DUMPING" }
local GASN = { IDLE = "No", DUMPING_EXCESS = "Excess", DUMPING = "Everything" }
local function B(text, get, set, a, b, tip) return { text = text, get = get, set = set, bool = { a or "On", b or "Off" }, tip = tip } end
local function V(text, get, set, vals, names, tip) return { text = text, get = get, set = set, vals = vals, names = names, tip = tip } end
local function N(text, get, set, step, o) o = o or {}; o.text, o.get, o.set, o.step = text, get, set, step; return o end
local OPTIONS = {
  N("Burn rate", "getBurnRate", "setBurnRate", 1, { unit = "mB/t", min = 0, maxFn = "getMaxBurnRate", dec = true }),
  N("Injection", "getInjectionRate", "setInjectionRate", 2, { unit = "mB/t", min = 0, max = 98, tip = "Even numbers, 0 to 98" }),
  N("Radius", "getRadius", "setRadius", 1, { min = 0, maxFn = "getMaxRadius" }),
  N("Min Y", "getMinY", "setMinY", 1), N("Max Y", "getMaxY", "setMaxY", 1),
  B("Silk touch", "getSilkTouch", "setSilkTouch"), B("Auto eject", "getAutoEject", "setAutoEject"), B("Auto pull", "getAutoPull", "setAutoPull"),
  B("Inverse", "getInverseMode", "setInverseMode", nil, nil, "Mines everything except the filters"),
  B("Must replace", "getInverseModeRequiresReplacement", "setInverseModeRequiresReplacement"),
  V("Redstone", "getRedstoneMode", "setRedstoneMode", { "DISABLED", "HIGH", "LOW", "PULSE" }, RS),
  B("Auto sort", "isAutoSortEnabled", "setAutoSort"),
  B("Auto craft", "getAutoMode", "setAutoMode"), B("Stock control", "getStockControl", "setStockControl"),
  B("Direction", "isCondensentrating", "setCondensentrating", "Gas to fluid", "Fluid to gas"),
  V("Dump", "getDumpingMode", "setDumpingMode", GAS, GASN, "Throws the contents away"),
  V("Dump left", "getLeftOutputDumpingMode", "setLeftOutputDumpingMode", GAS, GASN), V("Dump right", "getRightOutputDumpingMode", "setRightOutputDumpingMode", GAS, GASN),
  V("Items", "getContainerEditMode", "setContainerEditMode", { "BOTH", "FILL", "EMPTY" }, { BOTH = "Fill + empty", FILL = "Fill", EMPTY = "Empty" }, "What it does with buckets and tanks put in it"),
  N("Heater use", "getEnergyUsage", "setEnergyUsage", 1000, { unit = "FE/t", joules = true, min = 0 }),
  N("Min charge", "getMinThreshold", "setMinThreshold", 1000000, { unit = "FE", joules = true, min = 0 }),
  N("Max charge", "getMaxThreshold", "setMaxThreshold", 1000000, { unit = "FE", joules = true, min = 0 }),
  N("Delay", "getDelay", "setDelay", 5, { unit = "ticks", min = 0 }),
  V("Signal", "getRedstoneOutputMode", "setRedstoneOutputMode", { "OFF", "ENTITY_DETECTION", "ENERGY_CONTENTS" }),
  B("Round robin", "isRoundRobin", "setRoundRobin"), B("Single items", "isSingle", "setSingle"),
  B("No filter", "getExportWithoutFilter", "setExportsWithoutFilter", "Exports", "Stops"), B("No filter", "getImportWithoutFilter", "setImportsWithoutFilter", "Imports", "Stops"),
  B("Fuzzy", "getFuzzyMode", "setFuzzyMode"), B("Inverted", "isInverted", "setSignalInverted"),
  N("Trigger at", "getTriggerAmount", "setTriggerAmount", 64, { min = 0 }),
  B("Active cooled", "isActiveCooledLogic", "setActiveCooledLogic"),
  B("Strict input", "hasStrictInput", "setStrictInput", nil, nil, "Only takes items of the set colour"),
}
local LOGIC = {
  fissionReactorLogicAdapter = V("Signal", "getLogicMode", "setLogicMode", { "DISABLED", "ACTIVATION", "TEMPERATURE", "CRITICAL_WASTE_LEVEL", "DAMAGED", "DEPLETED" },
    { DISABLED = "None", ACTIVATION = "Runs it", TEMPERATURE = "Too hot", CRITICAL_WASTE_LEVEL = "Waste full", DAMAGED = "Damaged", DEPLETED = "No fuel" }, "What the Logic Adapter does with redstone"),
  fusionReactorLogicAdapter = V("Signal", "getLogicMode", "setLogicMode", { "DISABLED", "READY", "CAPACITY", "DEPLETED" },
    { DISABLED = "None", READY = "Can ignite", CAPACITY = "Max heat", DEPLETED = "No fuel" }, "When the Logic Adapter gives a redstone signal"),
}
local MODE = {
  boilerValve = V("Valve", "getMode", "setMode", { "INPUT", "OUTPUT_STEAM", "OUTPUT_COOLANT" }, { INPUT = "Input", OUTPUT_STEAM = "Steam out", OUTPUT_COOLANT = "Coolant out" }),
  fissionReactorPort = V("Port", "getMode", "setMode", { "INPUT", "OUTPUT_WASTE", "OUTPUT_COOLANT" }, { INPUT = "Input", OUTPUT_WASTE = "Waste out", OUTPUT_COOLANT = "Coolant out" }),
  inductionPort = B("Port", "getMode", "setMode", "Output", "Input"), fusionReactorPort = B("Port", "getMode", "setMode", "Output", "Input"),
  spsPort = B("Port", "getMode", "setMode", "Output", "Input"),
}
local FREQ = { text = "Frequency", freq = true, get = "getFrequency", set = "setFrequency", tip = "Click for the next public frequency" }
local LOCK = { text = "Locked", lock = true, get = "isLocked", set = "lock", tip = { "Keeps this item type when empty.", "Mekanism only lets a computer lock,", "unlock it by hand." } }

local function optionsOf(d)
  if d.options then return d.options end
  local out = {}
  if MODE[d.type] and d.m.setMode then out[#out + 1] = MODE[d.type] end
  if not d.dup then
    for _, o in ipairs(OPTIONS) do if d.m[o.get] and d.m[o.set] then out[#out + 1] = o end end
    if d.m.getFrequencies and d.m.setFrequency then table.insert(out, 1, FREQ) end
    if d.m.isLocked and d.m.lock then out[#out + 1] = LOCK end
  end
  if LOGIC[d.type] and d.m.setLogicMode then out[#out + 1] = LOGIC[d.type] end
  d.options = out
  return out
end
local function getOption(d, o)
  local ok, v = pcall(peripheral.call, d.name, o.get)
  if not ok or v == nil then return nil end
  if o.freq then return type(v) == "table" and v.key or nil end
  if o.joules then v = math.floor(v * RATE + 0.5) end
  return v
end
local function showOption(o, v)
  if o.freq then return v or "none" end
  if v == nil then return "?" end
  if o.lock then return v and "Yes" or "No" end
  if o.bool then return v and o.bool[1] or o.bool[2] end
  if o.vals then return o.names and o.names[v] or K.pretty(tostring(v):lower()) end
  return (o.joules and short(v) or tostring(v)) .. (o.unit and (" " .. o.unit) or "")
end
-- one click on an option: next value. Numbers go through the edit row.
local function nextOption(d, o)
  local v = getOption(d, o)
  if o.lock then
    if v then return false, "Unlock it by hand, computers can't" end
    local ok, e = call(d, "lock"); return ok ~= nil, plain(e)
  end
  if o.freq then
    local list = call(d, "getFrequencies")
    local names = {}
    for _, f in pairs(type(list) == "table" and list or {}) do if f.key then names[#names + 1] = f.key end end
    table.sort(names)
    if #names == 0 then return false, "No public frequencies yet. Type a name to make one." end
    local at = 0
    for i, n in ipairs(names) do if n == v then at = i end end
    local ok, e = call(d, "setFrequency", names[at % #names + 1])
    return ok ~= nil, plain(e)
  end
  if o.bool then local ok, e = call(d, o.set, not v); return ok ~= nil, plain(e) end
  local at = 0
  for i, x in ipairs(o.vals) do if x == v then at = i end end
  local err
  for k = 1, #o.vals - 1 do                    -- skip modes this block doesn't have
    local ok, e = call(d, o.set, o.vals[(at + k - 1) % #o.vals + 1])
    if ok then
      if o.get == "getRedstoneMode" then cfg.off[d.name] = nil; cfg.held[d.name] = nil; save() end
      return true
    end
    err = e
    if not tostring(e):find("nsupported") then break end
  end
  return false, plain(err)
end
local function putNumber(d, o, n)
  local hi = o.max
  if o.maxFn then hi = tonumber((call(d, o.maxFn))) or hi end
  if not o.dec then n = math.floor(n + 0.5) else n = math.floor(n * 100 + 0.5) / 100 end
  if o.min then n = math.max(o.min, n) end
  if hi then n = math.min(hi, n) end
  if o.set == "setInjectionRate" then n = n - n % 2 end
  local ok, e = call(d, o.set, o.joules and math.floor(n / RATE + 0.5) or n)
  if not ok then return nil, plain(e) end
  return n
end

---------------------------------------------------------------- items in and out
-- A Mekanism block shows other mods a read-only inventory unless they name a side, and neither CC nor the bridges can.
-- So items go through an inventory that touches the machine (a hopper with a wired modem on it), or straight in when the
-- Menu Terminal can do it itself (cc_menus 1.3.0, told by its moveItems function). Fluids and chemicals need that version.
local DIRECT = "direct"
local function canDirect() return app.T ~= nil and app.T.moveItems ~= nil end
local function takesItems(d)
  if d.kind == "fusion" or d.kind == "evap" then return canDirect() and not d.dup end
  return not d.dup and (d.kind == "machine" or d.m.lock ~= nil or d.kind == "gen" and (d.type:find("^bio") or d.type:find("^heat")) ~= nil)
end
local function ioOf(d)
  local io = cfg.io[d.name] or {}
  local function way(role)
    local w = io[role]
    if w == DIRECT and not canDirect() then w = nil end
    return w or canDirect() and DIRECT or nil
  end
  return { inp = way("inp"), out = way("out"), auto = io.auto }
end
local function setIo(d, key, v)
  local io = cfg.io[d.name] or {}
  io[key] = v
  cfg.io[d.name] = next(io) and io or nil
  save()
end
local function invName(n) return n == nil and "not set" or n == DIRECT and "direct" or K.pretty(n) end
-- the storages on the cable: { {name=, text=} }, and the one in use
local function storages()
  local out = {}
  for _, k in ipairs { { "rs_bridge", "RS" }, { "me_bridge", "AE2" } } do
    local l = K.names(k[1])
    for i, n in ipairs(l) do if not K.isSide(n) then out[#out + 1] = { name = n, text = k[2] .. (#l > 1 and " " .. i or "") } end end
  end
  local at = 1
  for i, s in ipairs(out) do if s.name == cfg.store then at = i end end
  return out, at
end
-- Next inventory for one role of a machine. Hoppers first, and never one that feeds another machine.
local function nextInv(d, role, back)
  local now, list = ioOf(d)[role], {}
  if canDirect() then list[1] = DIRECT end
  local taken = {}
  for name, io in pairs(cfg.io) do
    if name ~= d.name and io.inp then taken[io.inp] = true end
    if name ~= d.name and io.out and role == "inp" then taken[io.out] = true end
  end
  local mine = ioOf(d)[role == "inp" and "out" or "inp"]
  local found = {}
  for _, n in ipairs(peripheral.getNames()) do
    if not DEV[n] and not K.isSide(n) and not taken[n] and n ~= mine and peripheral.hasType(n, "inventory") then found[#found + 1] = n end
  end
  table.sort(found, function(a, b)
    local ha, hb = a:find("hopper") ~= nil, b:find("hopper") ~= nil
    if ha ~= hb then return ha end
    local as, an = a:match("^(.-)(%d*)$"); local bs, bn = b:match("^(.-)(%d*)$")
    if as ~= bs then return as < bs end
    return (tonumber(an) or 0) < (tonumber(bn) or 0)
  end)
  for _, n in ipairs(found) do list[#list + 1] = n end
  if #list == 0 then return nil end
  local at = back and 1 or 0
  for i, n in ipairs(list) do if n == now then at = i end end
  return list[(at - 1 + (back and -1 or 1)) % #list + 1]
end

local ERR = { NOT_CONNECTED = "The bridge isn't connected to its network", INVENTORY_NOT_FOUND = "The bridge can't reach it. Is it on the cable?" }
local function bridge(fn, ...)
  local list, at = storages()
  if not list[at] then return nil, "No RS or ME Bridge on the cable" end
  local ok, r, err = pcall(peripheral.call, list[at].name, fn, ...)
  if not ok then return nil, K.err(r) end
  if r == nil or err ~= nil then return nil, ERR[tostring(err)] or tostring(err or "The bridge didn't answer") end
  return r
end
-- one move by the terminal itself. kind = "Items", "Fluid" or "Chemical"
local function direct(kind, from, to, opts)
  local ok, n = pcall(app.T["move" .. kind], from, to, opts)
  if ok then return n end
  n = K.err(n)
  if n:find("not public") then n = "It's private. Set its security to Public" elseif n:find("not connected") then n = ERR.NOT_CONNECTED end
  return nil, n
end
-- storage -> machine. Returns how many arrived, or nil and why.
local function send(d, item, n)
  local io = ioOf(d)
  if not io.inp then return nil, "Click In first and pick the hopper that points into it" end
  local filter = { name = item.name, nbtHash = item.nbtHash or "", count = n }
  if io.inp ~= DIRECT then
    local got, err = bridge("exportItem", io.inp, filter)
    if got == 0 then return nil, invName(io.inp) .. " is full" end
    return got, err
  end
  local list, at = storages()
  if not list[at] then return bridge() end
  local got, err = direct("Items", list[at].name, d.name, filter)
  if got == 0 then return nil, labelOf(d) .. " is full or doesn't take that" end
  return got, err
end
-- machine -> storage. Returns how many, or nil and why.
local function collect(d)
  local io = ioOf(d)
  if not io.out then return nil, "Click Out first and pick the hopper or chest under it" end
  if io.out ~= DIRECT then return bridge("importItem", io.out, {}) end
  local list, at = storages()
  if not list[at] then return bridge() end
  return direct("Items", d.name, list[at].name, {})
end
-- every 10 seconds, for machines set to collect by themselves
local function autoCollect()
  local jobs = {}
  for name, io in pairs(cfg.io) do
    local d = DEV[name]
    if d and io.auto then jobs[#jobs + 1] = function() collect(d) end end
  end
  K.together(jobs)
end

---------------------------------------------------------------- fluids and chemicals in and out (needs cc_menus 1.3.0)
-- what the tanks of a multiblock are for, in the order listTanks gives them: { name, what fills it }
local ROLES = {
  fission = { fluid = { { "Water", "minecraft:water" } }, chemical = { { "Fuel", "mekanism:fissile_fuel" }, { "Hot coolant" }, { "Waste" }, { "Sodium", "mekanism:sodium" } } },
  fusion = { fluid = { { "Water", "minecraft:water" } }, chemical = { { "Deuterium", "mekanismgenerators:deuterium" }, { "Tritium", "mekanismgenerators:tritium" }, { "D-T fuel", "mekanismgenerators:fusion_fuel" }, { "Steam" } } },
  turbine = { fluid = { { "Water out" } }, chemical = { { "Steam", "mekanism:steam" } } },
  boiler = { fluid = { { "Water", "minecraft:water" } }, chemical = { { "Steam" }, { "Hot coolant", "mekanism:superheated_sodium" }, { "Cool coolant" } } },
  sps = { chemical = { { "Polonium", "mekanism:polonium" }, { "Antimatter" } } },
  evap = { fluid = { { "Input" }, { "Output" } } },
}
local function hasTanks(d) return canDirect() and not d.dup and not d.m.getBuffer and (#d.tanks > 0 or ROLES[d.kind] ~= nil or d.kind == "boiler" or d.kind == "tank") end
local function roleOf(d, t)
  local list = ROLES[d.kind] and ROLES[d.kind][t.kind]
  return list and list[t.tank] or {}
end
local function tanksOf(name)
  local ok, l = pcall(app.T.listTanks, name)
  return ok and l or {}
end
-- everything that can be on the other end: storages, then every other block with tanks
local function ends(d)
  local out = {}
  for _, s in ipairs((storages())) do out[#out + 1] = { key = s.name, text = s.text, color = C.blue, tip = { s.text, s.name }, store = true } end
  local more = {}
  for _, name in ipairs(ORDER) do
    local x = DEV[name]
    if x ~= d and name ~= d.name and hasTanks(x) and d.dup ~= name then
      local t, c = stateOf(x)
      more[#more + 1] = { key = name, text = labelOf(x), item = x.icon, color = c, tip = { labelOf(x), t, name } }
    end
  end
  table.sort(more, function(a, b)
    local ta, tb = a.key:lower():find("tank") or a.key:lower():find("barrel"), b.key:lower():find("tank") or b.key:lower():find("barrel")
    if (ta ~= nil) ~= (tb ~= nil) then return ta ~= nil end
    return a.text < b.text
  end)
  for _, m in ipairs(more) do out[#out + 1] = m end
  for _, n in ipairs(peripheral.getNames()) do
    if not DEV[n] and not K.isSide(n) and peripheral.hasType(n, "fluid_storage") then out[#out + 1] = { key = n, text = K.pretty(n), color = C.dim, tip = { K.pretty(n), n } } end
  end
  return out
end
local function endName(key)
  if DEV[key] then return labelOf(DEV[key]) end
  for _, s in ipairs((storages())) do if s.name == key then return s.text end end
  return K.pretty(key)
end
-- "2500 hydrogen", "10k", "water" -> amount or nil, words or nil
local function parseWant(text)
  local n, words
  for w in tostring(text or ""):lower():gsub(",", ""):gmatch("%S+") do
    local num, unit = w:match("^(%d+%.?%d*)([kmb]?)$")
    if num and not n then n = math.floor(tonumber(num) * (unit == "k" and 1e3 or unit == "m" and 1e6 or unit == "b" and 1e3 or 1))
    else words = words and (words .. " " .. w) or w end
  end
  return n, words
end
-- finds what the player means in the other end: returns kind, id
local function findStuff(from, words)
  local best
  local function try(kind, id)
    local nice = K.pretty(id):lower()
    if id == words or nice == words then best = { kind, id, 1 }
    elseif (nice:find(words, 1, true) or id:find(words, 1, true)) and not best then best = { kind, id, 2 } end
  end
  if DEV[from] or not peripheral.hasType(from, "storage_bridge") then
    for _, t in ipairs(tanksOf(from)) do if t.name then try(t.kind, t.name) end end
  else
    for _, k in ipairs { { "getFluids", "fluid" }, { "getChemicals", "chemical" } } do
      local ok, l = pcall(peripheral.call, from, k[1])
      for _, x in pairs(ok and type(l) == "table" and l or {}) do if type(x) == "table" and x.name and not (best and best[3] == 1) then try(k[2], x.name) end end
    end
  end
  if best then return best[1], best[2] end
end
-- Why a move would be a bad idea for a fission reactor: text, true if it is refused outright
local function reactorRisk(d, tank, filling)
  if d.kind ~= "fission" then return end
  read { { d, QUICK.fission } }
  local v = d.v
  local role = roleOf(d, tank)[1]
  if filling and role == "Fuel" then
    if v.getCoolantFilledPercentage == nil then return "The reactor doesn't answer", true end
    if v.getCoolantFilledPercentage * 100 < cfg.coolant then return "Coolant is only " .. pct(v.getCoolantFilledPercentage) end
    if (v.getWasteFilledPercentage or 0) * 100 > cfg.waste then return "Waste is " .. pct(v.getWasteFilledPercentage) .. " full" end
    if (v.getTemperature or 0) >= cfg.heat then return "It is too hot, " .. temp(v.getTemperature) end
    if (v.getDamagePercent or 0) > 0 then return "It is " .. v.getDamagePercent .. "% damaged" end
  elseif not filling and (role == "Water" or role == "Sodium") and v.getStatus ~= false then return "SCRAM it first, that is its coolant", true end
end
local function moveTank(m) return direct(m.kind == "fluid" and "Fluid" or "Chemical", m.from, m.to, { name = m.name, amount = m.amount, hand = m.hand }) end
local function kept(d, tank, dir)
  for i, m in ipairs(cfg.keep[d.name] or {}) do if m.kind == tank.kind and m.tank == tank.tank and (m.to == d.name) == (dir == "fill") then return i, m end end
end
-- every 5 seconds: the moves somebody left on. Fuel stops while the reactor is not safe.
local function keepMoving()
  if not canDirect() then return end
  for name, list in pairs(cfg.keep) do
    local d = DEV[name]
    if d then
      for _, m in ipairs(list) do
        local fill = m.to == name
        if not reactorRisk(d, m, fill) then moveTank(m) end
      end
    end
  end
end

---------------------------------------------------------------- the details panel
local TYPES = { ENERGY = "Energy", FLUID = "Fluid", CHEMICAL = "Chemical", ITEM = "Items", HEAT = "Heat" }
local SIDES = { "FRONT", "BACK", "LEFT", "RIGHT", "TOP", "BOTTOM" }
local PANES = {}                  -- by tab: { pane, sel=, view="info"|"set"|"sides"|"filters", from=, opt=, ttype= }

local function shortTank(x) return x == "" and "" or K.words(x:sub(1, 1):lower() .. x:sub(2)):gsub("Chemical", "Chem"):gsub("Coolant", "Cool") end
local function tankLines(d, lines, max)
  local want = {}
  for _, x in ipairs(d.tanks) do
    want[#want + 1] = "get" .. x .. "FilledPercentage"
    want[#want + 1] = x == "" and (d.m.getStored and "getStored" or "getBuffer") or "get" .. x
  end
  read { { d, want } }
  for _, x in ipairs(d.tanks) do
    if #lines >= max then return end
    local f, s = d.v["get" .. x .. "FilledPercentage"], d.v[x == "" and (d.m.getStored and "getStored" or "getBuffer") or "get" .. x]
    if f then
      local what, name = stackName(s), shortTank(x)
      local isJ = type(s) == "number"
      local text = isJ and (fe(s) .. " FE") or what and (what .. " " .. short(amount(s))) or (name ~= "" and (name .. ": empty") or "Empty")
      lines[#lines + 1] = { bar = f, text = text, color = 0x2F8F6B, tip = { name ~= "" and name or "Contents", (what or (isJ and "Energy" or "Empty")) .. ", " .. (isJ and (fe(s) .. " FE") or (short(amount(s)) .. (s and s.count and "" or " mB"))), pct(f) .. " full" } }
    end
  end
end
local function heatColor(t, max) return t >= max and 0xCC4C4C or t >= max * 0.8 and 0xD9902F or 0x57A64E end

local INFO = {}
function INFO.fission(d, l)
  read { { d, QUICK.fission }, { d, { "getMaxBurnRate", "getHeatingRate", "getBoilEfficiency", "getCoolant", "getFuel", "getWaste", "getHeatedCoolant" } } }
  local v = d.v
  local t = v.getTemperature or 0
  l[#l + 1] = { bar = t / 1200, text = "Heat " .. temp(t), color = heatColor(t, cfg.heat), tip = { "Damage starts at 1200 K", cfg.scram and ("Auto-scram at " .. cfg.heat .. " K") or "Auto-scram is OFF" } }
  local function tank(name, x, color, low)
    local f = v["get" .. x .. "FilledPercentage"] or 0
    l[#l + 1] = { bar = f, text = name .. " " .. pct(f), color = color, tip = { stackName(v["get" .. x]) or "Empty", short(amount(v["get" .. x])) .. " mB", low } }
  end
  tank("Coolant", "Coolant", 0x3366CC, "Auto-scram below " .. cfg.coolant .. "%")
  tank("Fuel", "Fuel", 0x7F9A2E); tank("Waste", "Waste", 0x8A5A2B, "Auto-scram above " .. cfg.waste .. "%"); tank("Hot coolant", "HeatedCoolant", 0xB9605A)
  l[#l + 1] = { text = "Damage " .. (v.getDamagePercent or 0) .. "%", color = (v.getDamagePercent or 0) > 0 and C.bad or C.good }
  l[#l + 1] = { text = "Set " .. short(v.getBurnRate) .. " of " .. short(v.getMaxBurnRate), color = C.dim, tip = { "Burn rate in mB/t: set " .. short(v.getBurnRate) .. ", most " .. short(v.getMaxBurnRate),
    "Really burning " .. short(v.getActualBurnRate), "Steam/hot coolant made: " .. short(v.getHeatingRate) .. " mB/t", "Boil efficiency " .. pct(v.getBoilEfficiency) } }
end
function INFO.fusion(d, l)
  read { { d, QUICK.fusion }, { d, { "getDeuterium", "getTritium", "getDTFuel", "getDeuteriumFilledPercentage", "getTritiumFilledPercentage", "getDTFuelFilledPercentage", "getWaterFilledPercentage", "getSteamFilledPercentage", "getHohlraum" } } }
  local v = d.v
  local cooled = (v.getWaterFilledPercentage or 0) > 0
  local ignite = tonumber((call(d, "getIgnitionTemperature", cooled))) or 1e8
  local p = v.getPlasmaTemperature or 0
  l[#l + 1] = { bar = p / ignite, text = "Plasma " .. temp(p), color = p >= ignite and 0x57A64E or 0xD9902F, tip = { "Ignites at " .. temp(ignite), "Case " .. temp(v.getCaseTemperature) } }
  for _, x in ipairs { { "Deuterium", 0xB9605A }, { "Tritium", 0x57A64E }, { "DTFuel", 0x8A5AA8 }, { "Water", 0x3366CC }, { "Steam", 0x999999 } } do
    local f = v["get" .. x[1] .. "FilledPercentage"] or 0
    l[#l + 1] = { bar = f, text = (x[1] == "DTFuel" and "D-T fuel" or x[1]) .. " " .. pct(f), color = x[2] }
  end
  if v.isIgnited then l[#l + 1] = { text = fe(v.getProductionRate) .. " FE/t", color = C.good }
  else l[#l + 1] = { text = stackName(v.getHohlraum) and "Hohlraum is in" or "No hohlraum", color = C.dim, tip = "Starting it still needs a laser and a filled hohlraum. A computer can't ignite it." } end
end
function INFO.turbine(d, l)
  read { { d, QUICK.turbine }, { d, { "getSteam", "getMaxWaterOutput", "getEnergyFilledPercentage", "getEnergy", "getBlades", "getCoils", "getVents", "getCondensers", "getDispersers" } } }
  local v = d.v
  local p, m = v.getProductionRate or 0, v.getMaxProduction or 0
  l[#l + 1] = { bar = m > 0 and p / m or 0, text = fe(p) .. " FE/t", color = 0x57A64E, tip = "Most it can make: " .. fe(m) .. " FE/t" }
  l[#l + 1] = { bar = (v.getMaxFlowRate or 0) > 0 and (v.getFlowRate or 0) / v.getMaxFlowRate or 0, text = "Flow " .. short(v.getFlowRate), color = 0x4C99B2, tip = { short(v.getFlowRate) .. " of " .. short(v.getMaxFlowRate) .. " mB/t" } }
  l[#l + 1] = { bar = v.getSteamFilledPercentage or 0, text = "Steam " .. pct(v.getSteamFilledPercentage), color = 0x999999, tip = short(amount(v.getSteam)) .. " mB" }
  l[#l + 1] = { bar = v.getEnergyFilledPercentage or 0, text = "Buffer " .. pct(v.getEnergyFilledPercentage), color = 0x3E7BD6, tip = fe(v.getEnergy) .. " FE. If it is full, nothing takes the power away." }
  l[#l + 1] = { text = "Blades " .. (v.getBlades or 0) .. ", coils " .. (v.getCoils or 0), color = C.dim, tip = { "Vents " .. (v.getVents or 0), "Condensers " .. (v.getCondensers or 0), "Dispersers " .. (v.getDispersers or 0), "Water back: " .. short(v.getMaxWaterOutput) .. " mB/t" } }
end
function INFO.boiler(d, l)
  read { { d, QUICK.boiler }, { d, { "getSuperheaters", "getEnvironmentalLoss" } } }
  local v = d.v
  l[#l + 1] = { bar = (v.getMaxBoilRate or 0) > 0 and (v.getBoilRate or 0) / v.getMaxBoilRate or 0, text = "Boils " .. short(v.getBoilRate), color = 0x57A64E, tip = { short(v.getBoilRate) .. " mB/t now", short(v.getMaxBoilRate) .. " mB/t at best" } }
  l[#l + 1] = { text = "Heat " .. temp(v.getTemperature), tip = "Superheaters: " .. (v.getSuperheaters or 0) }
  tankLines(d, l, K.LINES)
end
function INFO.matrix(d, l)
  read { { d, QUICK.matrix }, { d, { "getInstalledCells", "getInstalledProviders" } } }
  local v = d.v
  local e, m, i, o = v.getEnergy or 0, v.getMaxEnergy or 0, v.getLastInput or 0, v.getLastOutput or 0
  local cap = math.max(1, v.getTransferCap or 1)
  l[#l + 1] = { bar = m > 0 and e / m or 0, text = fe(e) .. " FE", color = 0x57A64E, tip = { fe(e) .. " of " .. fe(m) .. " FE", m > 0 and pct(e / m) or "" } }
  l[#l + 1] = { bar = i / cap, text = "In " .. fe(i) .. "/t", color = 0x3E7BD6, tip = "Most it can move: " .. fe(cap) .. " FE/t" }
  l[#l + 1] = { bar = o / cap, text = "Out " .. fe(o) .. "/t", color = 0xD9902F, tip = "Most it can move: " .. fe(cap) .. " FE/t" }
  if i > o then l[#l + 1] = { text = "Full in " .. K.time((m - e) / (i - o) / 20), color = C.good }
  elseif o > i then l[#l + 1] = { text = "Empty in " .. K.time(e / (o - i) / 20), color = C.warn }
  else l[#l + 1] = { text = "Steady", color = C.dim } end
  l[#l + 1] = { text = "Cells " .. (v.getInstalledCells or 0) .. ", prov. " .. (v.getInstalledProviders or 0), color = C.dim }
end
function INFO.sps(d, l)
  read { { d, QUICK.sps }, { d, { "getCoils" } } }
  l[#l + 1] = { text = short(d.v.getProcessRate) .. " mB/t antimatter" }; l[#l + 1] = { text = "Coils " .. (d.v.getCoils or 0), color = C.dim }
  tankLines(d, l, K.LINES)
end
function INFO.evap(d, l)
  read { { d, QUICK.evap }, { d, { "getActiveSolars" } } }
  l[#l + 1] = { text = short(d.v.getProductionAmount) .. " mB/t made" }; l[#l + 1] = { text = "Heat " .. temp(d.v.getTemperature) }
  l[#l + 1] = { text = "Solars " .. (d.v.getActiveSolars or 0), color = C.dim }
  tankLines(d, l, K.LINES)
end
function INFO.miner(d, l)
  read { { d, QUICK.miner }, { d, { "getEnergyFilledPercentage", "getRadius", "getMinY", "getMaxY", "getSlotCount", "getFilters" } } }
  local v = d.v
  l[#l + 1] = { text = "To mine: " .. short(v.getToMine) }
  l[#l + 1] = { bar = v.getEnergyFilledPercentage or 0, text = "Power " .. pct(v.getEnergyFilledPercentage), tip = fe(v.getEnergyUsage) .. " FE/t" }
  local used, total, slots = {}, v.getSlotCount or 0, {}
  for s = 0, total - 1 do slots[#slots + 1] = function() local it = call(d, "getItemInSlot", s); if stackName(it) then used[#used + 1] = 1 end end end
  K.together(slots)
  if total > 0 then l[#l + 1] = { bar = #used / total, text = #used .. "/" .. total .. " slots", color = #used == total and 0xCC4C4C or 0x57A64E } end
  l[#l + 1] = { text = "Radius " .. (v.getRadius or "?"), color = C.dim }
  l[#l + 1] = { text = "Y " .. (v.getMinY or "?") .. " to " .. (v.getMaxY or "?"), color = C.dim }
  local n = 0; for _ in pairs(type(v.getFilters) == "table" and v.getFilters or {}) do n = n + 1 end
  l[#l + 1] = { text = n .. (n == 1 and " filter" or " filters"), color = n == 0 and C.warn or C.dim }
  if v.getState ~= "IDLE" and not v.isRunning then l[#l + 1] = { text = "Reset to change it", color = C.dim, tip = "Radius, Y and filters can only change after Reset" } end
end
function INFO.qio(d, l)
  read { { d, QUICK.qio }, { d, { "getFrequencyItemCount", "getFrequencyItemCapacity", "getFrequencyItemTypeCount", "getFrequencyItemTypeCapacity", "getFrequencyItemTypePercentage" } } }
  local v = d.v
  if v.getFrequencyItemPercentage then
    l[#l + 1] = { bar = v.getFrequencyItemPercentage, text = short(v.getFrequencyItemCount) .. " items", tip = "Room for " .. short(v.getFrequencyItemCapacity) }
    l[#l + 1] = { bar = v.getFrequencyItemTypePercentage or 0, text = short(v.getFrequencyItemTypeCount) .. " types", tip = "Room for " .. short(v.getFrequencyItemTypeCapacity) }
  else l[#l + 1] = { text = "Pick a frequency in", color = C.dim }; l[#l + 1] = { text = "Settings", color = C.dim } end
end
function INFO.unformed(d, l)
  read { { d, QUICK.unformed } }
  for _, t in ipairs { "The structure isn't", "complete, or a chunk", "of it isn't loaded.", "Right-click a casing", "to see what's wrong." } do l[#l + 1] = { text = t, color = C.dim } end
end
function INFO.port(d, l)
  read { { d, QUICK.port } }
  for _, t in ipairs { "Ports can only change", "their own mode. For", "the reactor itself,", "put the modem on its", "Logic Adapter." } do l[#l + 1] = { text = t, color = C.dim } end
end
local TIERS = { basic = 3, advanced = 5, elite = 7, ultimate = 9 }
local SLOTS = { { "getInput", "In" }, { "getInputItem", "In" }, { "getMainInput", "In" }, { "getSecondaryInput", "With" }, { "getOutput", "Out" }, { "getOutputItem", "Out" }, { "getSecondaryOutput", "Extra" },
  { "getMoldInput", "Mold" }, { "getFuelItem", "Fuel" }, { "getFormulaItem", "Formula" }, { "getLock", "Locked to" } }
local function generic(d, l)
  read { { d, QUICK[d.kind] }, { d, { "getEnergy", "getMaxEnergy", "getEnergyFilledPercentage", "getTicksRequired", "getTemperature", "getOwnerName", "getInstalledUpgrades", "canSeeSun", "isBlacklistedDimension", "getActiveTeleporters", "getChunksLoaded", "getCapacity" } } }
  local v = d.v
  if v.getEnergyFilledPercentage then
    local use = (v.getEnergyUsage or 0) > 0 and (fe(v.getEnergyUsage) .. " FE/t used") or nil
    l[#l + 1] = { bar = v.getEnergyFilledPercentage, text = "Power " .. pct(v.getEnergyFilledPercentage), tip = { fe(v.getEnergy) .. " of " .. fe(v.getMaxEnergy) .. " FE", use } }
  end
  if d.kind == "gen" then
    l[#l + 1] = { bar = (v.getMaxOutput or 0) > 0 and (v.getProductionRate or 0) / v.getMaxOutput or 0, text = "Makes " .. fe(v.getProductionRate) .. "/t", color = 0x57A64E, tip = "Can send out " .. fe(v.getMaxOutput) .. " FE/t" }
    if v.canSeeSun == false then l[#l + 1] = { text = "Can't see the sun", color = C.warn } end
    if v.isBlacklistedDimension then l[#l + 1] = { text = "No wind here", color = C.bad } end
  elseif (v.getEnergyUsage or 0) > 0 then l[#l + 1] = { text = "Uses " .. fe(v.getEnergyUsage) .. " FE/t" } end
  if d.type:find("Factory$") then
    local need, lanes, done, best = v.getTicksRequired or 0, TIERS[d.type:match("^%l+")] or 9, {}, 0
    local jobs = {}
    for i = 0, lanes - 1 do jobs[#jobs + 1] = function() local p = call(d, "getRecipeProgress", i); if type(p) == "number" and p > 0 then done[#done + 1] = p; best = math.max(best, p) end end end
    K.together(jobs)
    l[#l + 1] = { bar = need > 0 and best / need or 0, text = #done .. "/" .. lanes .. " lanes busy", color = 0x57A64E }
  elseif d.m.getRecipeProgress and (v.getTicksRequired or 0) > 0 then
    local p = tonumber((call(d, "getRecipeProgress"))) or 0
    l[#l + 1] = { bar = p / v.getTicksRequired, text = pct(p / v.getTicksRequired) .. " done", color = 0x57A64E }
  end
  if v.getTemperature then l[#l + 1] = { text = "Heat " .. temp(v.getTemperature) } end
  tankLines(d, l, K.LINES)
  if not d.type:find("Factory$") then
    local want, seen = {}, {}
    for _, s in ipairs(SLOTS) do want[#want + 1] = s[1] end
    read { { d, want } }
    for _, s in ipairs(SLOTS) do
      local it = v[s[1]]
      if #l < K.LINES and type(it) == "table" and it.count and stackName(it) and not (d.type:find("Bin$") and s[1] == "getLock") then l[#l + 1] = { text = s[2] .. ": " .. short(it.count) .. " " .. stackName(it) } end
    end
  end
  if d.type:find("Bin$") then
    local s = v.getStored
    l[#l + 1] = { bar = (v.getCapacity or 0) > 0 and amount(s) / v.getCapacity or 0, text = short(amount(s)) .. " " .. (stackName(s) or "items"), color = 0x2F8F6B, tip = "Room for " .. short(v.getCapacity) }
  end
  if v.getChunksLoaded then l[#l + 1] = { text = v.getChunksLoaded .. " chunks loaded" } end
  if type(v.getActiveTeleporters) == "table" then l[#l + 1] = { text = #v.getActiveTeleporters .. " linked" } end
  local up = {}
  for u, n in pairs(type(v.getInstalledUpgrades) == "table" and v.getInstalledUpgrades or {}) do up[#up + 1] = K.pretty(tostring(u):lower()) .. " x" .. tostring(n) end
  table.sort(up)
  if #up > 0 and #l < K.LINES then l[#l + 1] = { text = table.concat(up, ", "), color = C.dim, tip = up } end
end

local FILTER = { digitalMiner = "MINER", logisticalSorter = "SORTER", qioImporter = "QIO", qioExporter = "QIO" }
local function filterName(f)
  local n = f.item or f.tag and ("#" .. f.tag) or f.modid and ("@" .. f.modid) or f.target or "?"
  return n:gsub("^minecraft:", "")
end

local function infoOf(d)
  local l = {}
  if d.dup then
    read { { d, { "getMode" } } }
    l[1] = { text = "Another valve of", color = C.dim }; l[2] = { text = DEV[d.dup] and labelOf(DEV[d.dup]) or "?", color = C.dim }
    return l
  end
  (INFO[d.kind] or generic)(d, l)
  return l
end

local function selected(P)
  local d = P.sel and DEV[P.sel]
  if d and d.tab == P.tab then return d end
end
-- what the edit row changes: a number setting, a new filter, a new frequency, or else the name
local function editTarget(P, d)
  if P.view == "filters" then return "filter" end
  if P.view == "items" then return "search" end
  if P.view == "tanks" then return "amount" end
  if P.opt then return P.opt end
  if P.view == "info" and not d.dup then
    if d.kind == "fission" then return OPTIONS[1] end
    if d.kind == "fusion" then return OPTIONS[2] end
  end
  return "name"
end

local DUMP = { "dump", "Empty", tip = "Click twice: throws away the chemical inside" }
local function dumps(d) return d.m.dumpChemical ~= nil or d.m.dumpInfuseType ~= nil end
local function drawDetail(P)
  local p, d = P.pane, selected(P)
  if not d then
    p:head(#(p.list or {}) > 0 and "Pick one" or "", ""); p:lines({}); p:editor(nil); return p:acts({})
  end
  d.seen = true
  local lines, acts = {}, {}
  if P.view == "sides" then
    local types = call(d, "getConfigurableTypes")
    if type(types) ~= "table" or #types == 0 then P.view = "info"; return drawDetail(P) end
    local has = false
    for _, t in ipairs(types) do if t == P.ttype then has = true end end
    if not has then P.ttype = types[1]; for _, t in ipairs(types) do if t == "ITEM" then P.ttype = t end end end
    P.types = types
    local modes, eject, can = {}, nil, nil
    local jobs = { function() can = call(d, "canEject", P.ttype); if can == true then eject = call(d, "isEjecting", P.ttype) end end }
    for i, s in ipairs(SIDES) do jobs[#jobs + 1] = function() modes[i] = call(d, "getMode", P.ttype, s) end end
    K.together(jobs)
    lines[1] = { opt = true, text = "For: " .. (TYPES[P.ttype] or P.ttype), off = #types < 2, tip = "Click for the next kind" }
    for i, s in ipairs(SIDES) do lines[i + 1] = { opt = true, text = K.pretty(s:lower()) .. ": " .. K.pretty(tostring(modes[i] or "?"):lower()), tip = { "Click for the next mode, shift for the one before.", "Sides as seen from the machine's front." } } end
    P.eject = eject
    acts = { { "back", "Back" }, can == true and { "eject", "Eject " .. (eject and "on" or "off"), tip = "Pushes its output out by itself" } or nil }
  elseif P.view == "filters" then
    local list = call(d, "getFilters")
    P.filters = {}
    for _, f in pairs(type(list) == "table" and list or {}) do P.filters[#P.filters + 1] = f end
    table.sort(P.filters, function(a, b) return filterName(a) < filterName(b) end)
    P.from = P.from or 0
    if P.from >= #P.filters then P.from = 0 end
    for i = 1, K.LINES do local f = P.filters[P.from + i]; if f then lines[i] = { opt = true, text = filterName(f), tip = { filterName(f), "Click twice to remove" } } end end
    if #P.filters == 0 then lines[1] = { text = "No filters yet. Type", color = C.dim }; lines[2] = { text = "one below:", color = C.dim }
      lines[3] = { text = "diamond_ore", color = C.dim }; lines[4] = { text = "#c:ores/diamond", color = C.dim }; lines[5] = { text = "@mekanism", color = C.dim } end
    acts = { { "back", "Back" }, #P.filters > K.LINES and { "more", "More" } or nil }
  elseif P.view == "set" then
    local opts, vals, jobs = optionsOf(d), {}, {}
    P.from = P.from or 0
    if P.from >= #opts then P.from = 0 end
    for i = 1, K.LINES do local o = opts[P.from + i]; if o then jobs[#jobs + 1] = function() vals[i] = getOption(d, o) end end end
    K.together(jobs)
    for i = 1, K.LINES do
      local o = opts[P.from + i]
      if o then
        local text = o.text .. ": " .. showOption(o, vals[i])
        local tip = { text }
        for _, t in ipairs(type(o.tip) == "table" and o.tip or { o.tip }) do tip[#tip + 1] = t end
        if o.step then tip[#tip + 1] = "Click, then change it below" end
        lines[i] = { opt = true, text = (P.opt == o and ">" or "") .. text, tip = tip }
      end
    end
    if #opts == 0 then lines[1] = { text = "Nothing to set here", color = C.dim } end
    acts = { { "back", "Back" } }
    if #opts > K.LINES then acts[2] = { "more", "More" } end
    if (takesItems(d) or hasTanks(d)) and dumps(d) then acts[#acts + 1] = DUMP end
  elseif P.view == "items" then
    local io, list, at = ioOf(d), storages()
    lines[1] = { opt = true, text = "Storage: " .. (list[at] and list[at].text or "none"), off = #list < 2, tip = list[at] and "Which storage to use" or "Needs an RS Bridge or ME Bridge on the cable" }
    lines[2] = { opt = true, text = "In: " .. invName(io.inp), tip = io.inp == DIRECT and "Items go straight into the machine" or
      { "The hopper that feeds this machine: pointing into it,", "with a wired modem on it, on the same cable.", "Click for the next one, shift for the one before." } }
    lines[3] = { opt = true, text = "Out: " .. invName(io.out), tip = io.out == DIRECT and "Results come straight out of the machine" or
      { "The hopper under this machine, or the chest it ejects into,", "with a wired modem on it.", "Click for the next one, shift for the one before." } }
    lines[4] = { opt = true, text = "Collect: " .. (io.auto and "by itself" or "by hand"), tip = "By itself: puts what's in Out in storage every 10 seconds" }
    for _, l in ipairs(infoOf(d)) do if #lines < 6 and l.text and (l.text:find("^In: ") or l.text:find("^Out: ")) then lines[#lines + 1] = l end end
    if io.inp and io.inp ~= DIRECT then
      local ok, l = pcall(peripheral.call, io.inp, "list")
      local n = 0
      for _, it in pairs(ok and l or {}) do n = n + it.count end
      local open = not d.m.getConfigurableTypes        -- a new machine has every side closed
      if ok and not open then
        local jobs = {}
        for _, side in ipairs(SIDES) do jobs[#jobs + 1] = function() local m = call(d, "getMode", "ITEM", side); if m and m ~= "NONE" and m ~= "OUTPUT" and m ~= "ENERGY" then open = true end end end
        K.together(jobs)
      end
      lines[#lines + 1] = not ok and { text = invName(io.inp) .. " is gone", color = C.bad }
        or not open and { text = "No side is open", color = C.warn, tip = { "The hopper can't put anything in yet.", "Back, then Sides: set the hopper's side to Input." } }
        or { text = short(n) .. " waiting to go in", color = C.dim }
    end
    acts = { { "back", "Back" }, { "collect", "Collect", tip = "Puts what's in Out in storage now" } }
    if hasTanks(d) then acts[3] = { "tanks", "Tanks", tip = "Move fluids and chemicals" } end
  elseif P.view == "tanks" then
    P.own = tanksOf(d.name)
    if not P.own[P.tank or 0] then P.tank = 1 end
    for i, t in ipairs(P.own) do
      if i > K.LINES then break end
      local role = roleOf(d, t)
      local mark = kept(d, t, "fill") and "+" or kept(d, t, "empty") and "-" or ""
      local what = t.name and K.pretty(t.name) or role[1] or "Tank " .. i
      local full = short(t.amount) .. "/" .. short(t.capacity)
      lines[i] = { opt = true, text = (i == P.tank and ">" or "") .. fit(what, (18 - #full - #mark - (i == P.tank and 1 or 0)) * 6) .. mark .. " " .. full,
        tip = { role[1] and role[1] .. ": " .. what or what, short(t.amount) .. " of " .. short(t.capacity) .. " mB",
          mark == "+" and "Is kept full (shift-click Fill to stop)" or mark == "-" and "Is kept empty (shift-click Empty to stop)" or "Click to pick this tank" } }
    end
    if #P.own == 0 then lines[1] = { text = "No tanks to reach", color = C.warn, tip = "Its security has to be Public, and it has to be built" } end
    local other = P.other and endName(P.other) or "?"
    acts = { { "back", "Back" }, { "fill", "Fill", tip = { "From " .. other .. " into the picked tank.", "Shift-click: keep it full, every 5 seconds" } },
      takesItems(d) and { "items", "Items", tip = "Send items to it" } or nil }
    acts[#acts + 1] = { "empty", "Empty", tip = { "From the picked tank into " .. other .. ".", "Shift-click: keep it empty, every 5 seconds" } }
  else
    lines = infoOf(d)
    local on = isOn(d)
    if canPower(d) then
      local t = d.kind == "fission" and (on and "SCRAM" or "Start") or d.kind == "miner" and (on and "Stop" or "Start") or on and "Turn off" or "Turn on"
      acts[#acts + 1] = { "power", t, tip = d.kind == "fission" and "Stops or starts the burning at once" or { "Shift-click: every " .. d.base .. " at once" } }
    end
    if #optionsOf(d) > 0 then acts[#acts + 1] = { "set", "Settings" } end
    if FILTER[d.type] and d.m.getFilters then acts[#acts + 1] = { "filters", "Filters" }
    elseif d.m.getConfigurableTypes and not d.dup then acts[#acts + 1] = { "sides", "Sides", tip = "Which side takes or gives what" } end
    if d.m.reset then acts[#acts + 1] = { "reset", "Reset", tip = d.kind == "miner" and "Stops and forgets its search, so settings can change" or "Starts over" }
    elseif dumps(d) and not takesItems(d) and not hasTanks(d) then acts[#acts + 1] = DUMP
    elseif (d.kind == "gen" or d.kind == "fission") and canPower(d) then
      acts[#acts + 1] = { "auto", "Auto: " .. (cfg.auto[d.name] and "on" or "off"), tip = { "Battery rule: stops when the battery is " .. cfg.hi .. "% full,", "starts again at " .. cfg.lo .. "%. Change it on the Safety tab." } }
    end
    if hasTanks(d) and (not takesItems(d) or d.tab == TAB.multi) and #acts < 4 then acts[#acts + 1] = { "tanks", "Tanks", tip = "Fill and empty it: fluids and chemicals" }
    elseif takesItems(d) and #acts < 4 then acts[#acts + 1] = { "items", "Items", tip = "Send items to it from storage, and collect what it made" } end
  end
  local text, color = stateOf(d)
  if cfg.trips[d.name] and not isOn(d) then text, color = "Auto-scram: " .. cfg.trips[d.name], C.bad end
  p:head(labelOf(d), text, color)
  p:lines(lines)
  local a = {}
  P.acts = {}
  for i = 1, 4 do local x = acts[i]; if x then a[i] = { text = x[2], tip = x.tip }; P.acts[i] = x[1] end end
  p:acts(a)
  local e = P.view ~= "sides" and editTarget(P, d) or nil
  if e == "name" then p:editor { hint = "New name", tip = { "Type a name for it and press Enter.", "Empty: back to the normal name." } }
  elseif e == "filter" then p:editor { hint = "Add..", tip = { "Type what to add and press Enter:", "item name, #tag or @mod" } }
  elseif e == "search" then p:editor { hint = "Search..", ok = false, tip = "Finds items in storage. @mod works too." }
  elseif e == "amount" then p:editor { hint = "All", ok = false, tip = { "How much, in mB. Empty: as much as fits.", "Add a name for an empty tank: 5000 hydrogen" } }
  elseif e and e.freq then p:editor { hint = "Name", tip = "Type a public frequency to use or make" }
  elseif e then p:editor { hint = e.text, steps = true, tip = { e.text .. (e.unit and (" in " .. e.unit) or ""), "- and + change it by " .. e.step .. ", with shift by " .. e.step * 10 } }
  else p:editor(nil) end
end

local EMPTY = { [2] = "None yet", [3] = "No machines", [4] = "No generators", [5] = "Nothing", [6] = "No miners" }
local function drawList(P)
  local list = {}
  for _, name in ipairs(ORDER) do local d = DEV[name]; if d.tab == P.tab then list[#list + 1] = d end end
  table.sort(list, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    local x, y = labelOf(a):lower(), labelOf(b):lower()
    local xs, xn = x:match("^(.-)(%d*)$"); local ys, yn = y:match("^(.-)(%d*)$")
    if xs ~= ys then return xs < ys end
    if xn ~= yn then return (tonumber(xn) or 0) < (tonumber(yn) or 0) end
    return a.name < b.name
  end)
  if not selected(P) then P.sel = list[1] and list[1].name; P.view, P.opt, P.from = "info", nil, 0 end
  local rows = {}
  for _, d in ipairs(list) do
    local t, c = stateOf(d)
    -- keep the number when the name is cut: "Enrichment C.. 3"
    local name, no = labelOf(d):match("^(.-)( ?%d*)$")
    local room = d.name == P.sel and 15 or 16
    if #name + #no > room then name = fit(name, (room - #no) * 6) end
    rows[#rows + 1] = { key = d.name, text = name .. no, item = d.icon, color = c, tip = { labelOf(d), t, d.name } }
  end
  if P.view == "tanks" then
    local l, there = ends(selected(P)), false
    for _, e in ipairs(l) do if e.key == P.other then there = true end end
    if not there then
      P.other = l[1] and l[1].key
      for _, e in ipairs(l) do if e.key == cfg.store then P.other = e.key end end
    end
    return P.pane:rows(l, P.other, "Nothing else")
  end
  P.pane:rows(rows, P.sel, EMPTY[P.tab])
end
local function devs(keys) local o = {}; for _, k in ipairs(keys) do if DEV[k] then o[#o + 1] = DEV[k] end end return o end
local function prefill(P)
  local d = selected(P)
  if not d then return end
  local e = P.view ~= "sides" and editTarget(P, d)
  local v = ""
  if type(e) == "table" and e.step then v = getOption(d, e) or "" end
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
  if P.view == "tanks" and not canDirect() then P.view = "info" end
  P.pane:cover(P.view == "items", #storages() == 0 and "No storage" or "Nothing found")
  drawList(P)
  quick(devs(P.pane:shown()))
  drawDetail(P)
  drawList(P)
  if P.view == "items" then feed(P) else P.fedAt = nil end
  if fill then prefill(P) end
end

---------------------------------------------------------------- alerts, battery and reactor safety
local alerts, alertKey = {}, ""
local function chat(text)
  if not cfg.chat then return end
  local n = K.names("chat_box")[1]
  if n then pcall(peripheral.call, n, "sendMessage", text, { prefix = "Mekanism" }) end
end
local function battery()
  local have, max, inn, out, n = 0, 0, 0, 0, 0
  for _, kind in ipairs { "matrix", "cube" } do
    for _, d in pairs(DEV) do
      if d.kind == kind and not d.dup and (d.v.getMaxEnergy or 0) > 0 and not d.type:find("^creative") then
        have, max, n = have + (d.v.getEnergy or 0), max + d.v.getMaxEnergy, n + 1
        inn, out = inn + (d.v.getLastInput or 0), out + (d.v.getLastOutput or 0)
      end
    end
    if n > 0 then return { kind = kind, n = n, have = have, max = max, fill = have / max, inn = inn, out = out } end
  end
end

-- Runs twice a second in its own coroutine, menu open or not.
local lost = {}
local function guardOnce()
  local want, list = {}, {}
  for _, d in pairs(DEV) do
    if d.kind == "fission" and not d.dup then list[#list + 1] = d; want[#want + 1] = { d, QUICK.fission } end
  end
  if #list == 0 then return end
  read(want)
  for _, d in ipairs(list) do
    local v = d.v
    d.seen = true
    if v.getStatus == nil then
      if not lost[d.name] and lost[d.name] ~= nil then chat("Lost contact with " .. labelOf(d)) end
      lost[d.name] = true
    else lost[d.name] = false end
    if v.getStatus then
      local why
      if (v.getDamagePercent or 0) >= 10 then why = "damage"
      elseif (v.getTemperature or 0) >= cfg.heat then why = "too hot"
      elseif (v.getCoolantFilledPercentage or 1) * 100 < cfg.coolant then why = "low coolant"
      elseif (v.getWasteFilledPercentage or 0) * 100 > cfg.waste then why = "waste full"
      elseif (v.getHeatedCoolantFilledPercentage or 0) >= 0.95 then why = "hot coolant full" end
      if why and cfg.scram then
        local ok = call(d, "scram")
        if ok then
          v.getStatus = false
          cfg.trips[d.name] = why; save()
          say(labelOf(d) .. " stopped: " .. why, C.bad)
          chat(labelOf(d) .. " was stopped by auto-scram: " .. why)
          app:push("main", "guard", function() end)
        end
      elseif not why and cfg.trips[d.name] then cfg.trips[d.name] = nil; save() end
    end
  end
end

local function batteryRule()
  local any = false
  for name in pairs(cfg.auto) do if DEV[name] then any = true end end
  for name in pairs(cfg.held) do if DEV[name] then any = true end end
  if not any then return end
  local want = {}
  for _, d in pairs(DEV) do if d.kind == "matrix" or d.kind == "cube" or cfg.auto[d.name] then want[#want + 1] = d end end
  quick(want)
  local b = battery()
  if not b then return end
  local f = b.fill * 100
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    if cfg.held[name] and (f <= cfg.lo or not cfg.auto[name]) then
      if cfg.trips[name] then cfg.held[name] = nil
      elseif power(d, true) then cfg.held[name] = nil; say(labelOf(d) .. " started, battery " .. math.floor(f) .. "%") end
      save()
    elseif cfg.auto[name] and not cfg.held[name] and f >= cfg.hi and isOn(d) then
      if power(d, false) then cfg.held[name] = true; save(); say(labelOf(d) .. " stopped, battery " .. math.floor(f) .. "%", C.warn) end
    end
  end
end

local function findAlerts()
  local out = {}
  local function add(d, text, color) out[#out + 1] = { text = labelOf(d) .. ": " .. text, color = color } end
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    local v = d.v
    if d.seen and not d.dup then
      if d.kind == "fission" then
        if cfg.trips[name] and not v.getStatus then add(d, "auto-scram, " .. cfg.trips[name], C.bad) end
        if (v.getDamagePercent or 0) > 0 then add(d, "damage " .. v.getDamagePercent .. "%", C.bad) end
        if not cfg.scram and (v.getTemperature or 0) >= cfg.heat then add(d, "hot, " .. temp(v.getTemperature), C.bad) end
        if v.getStatus and (v.getFuelFilledPercentage or 1) < 0.02 then add(d, "almost no fuel", C.warn) end
      elseif d.kind == "unformed" then add(d, "not built right", C.warn)
      elseif d.kind == "turbine" and (v.getSteamFilledPercentage or 0) > 0.98 and (v.getFlowRate or 0) > 0 then add(d, "steam is full", C.warn)
      elseif d.kind == "machine" and not cfg.off[name] and d.m.getEnergyFilledPercentage and v.getEnergyFilledPercentage and v.getEnergyFilledPercentage <= 0.001 then add(d, "no power", C.warn) end
    end
  end
  local b = battery()
  if b and b.fill < 0.05 then table.insert(out, 1, { text = "Battery almost empty", color = C.bad }) end
  table.sort(out, function(x, y) return x.color == C.bad and y.color ~= C.bad end)
  alerts = out
  app:set("count", { text = #out == 0 and "" or #out .. (#out == 1 and " alert" or " alerts"), color = #out > 0 and out[1].color or C.dim })
end

---------------------------------------------------------------- overview (tab 1) and safety (tab 7)
local MULTI, ALERTS = 6, 3
local function buildOverview()
  app:add { type = "bar", id = "o_bat", page = 1, x = 5, y = 22, w = 246, h = 13, value = 0, text = "", color = 0x57A64E }
  app:label("o_in", 1, 5, 38, 82, "", C.dim); app:label("o_out", 1, 88, 38, 82, "", C.dim); app:label("o_time", 1, 171, 38, 80, "", C.dim)
  app:label("o_gen", 1, 5, 49, 122, "", C.dim); app:label("o_use", 1, 129, 49, 122, "", C.dim)
  for i = 1, MULTI do
    local y = 63 + (i - 1) * 11
    app:add { type = "rect", id = "o_led" .. i, page = 1, x = 5, y = y, w = 3, h = 8, color = C.dim, visible = false }
    app:label("o_name" .. i, 1, 11, y, 114, ""); app:label("o_state" .. i, 1, 129, y, 122, "")
  end
  for i = 1, ALERTS do app:label("o_al" .. i, 1, 5, 130 + (i - 1) * 10, 246, "") end
  app:button("o_scram", 1, 5, 160, 74, 13, "SCRAM all", "Stops every fission reactor now").visible = false
  app:button("o_off", 1, 82, 160, 83, 13, "Machines off", "Click twice: turns off every machine on the Machines tab")
  app:button("o_on", 1, 168, 160, 83, 13, "Machines on", "Turns on the machines that were turned off here")
end
local function drawOverview()
  local gen, use, busy, machines, offn = 0, 0, 0, 0, 0
  for _, d in pairs(DEV) do
    if not d.dup then
      if d.kind == "gen" or d.kind == "turbine" or d.kind == "fusion" and d.v.isIgnited then gen = gen + (d.v.getProductionRate or 0) end
      if d.m.getEnergyUsage then use = use + (d.v.getEnergyUsage or 0) end
      if d.kind == "machine" then
        machines = machines + 1
        if (d.v.getEnergyUsage or 0) > 0 then busy = busy + 1 end
        if cfg.off[d.name] then offn = offn + 1 end
      end
    end
  end
  local b = battery()
  if b then
    local net = b.inn - b.out
    app:set("o_bat", { value = b.fill, text = fe(b.have) .. " of " .. fe(b.max) .. " FE (" .. pct(b.fill) .. ")", color = b.fill < 0.1 and 0xCC4C4C or b.fill < 0.3 and 0xD9902F or 0x57A64E })
    if b.kind == "matrix" then
      app:set("o_in", { text = "In " .. fe(b.inn) .. "/t" }); app:set("o_out", { text = "Out " .. fe(b.out) .. "/t" })
      app:set("o_time", { text = net > 0 and "Full " .. K.time((b.max - b.have) / net / 20) or net < 0 and "Empty " .. K.time(b.have / -net / 20) or "Steady", color = net < 0 and C.warn or C.good })
    else app:set("o_in", { text = b.n .. (b.n == 1 and " cube" or " cubes") }); app:set("o_out", { text = "" }); app:set("o_time", { text = "" }) end
  else
    app:set("o_bat", { value = 0, text = "No Induction Matrix or cube on the cable" })
    for _, i in ipairs { "o_in", "o_out", "o_time" } do app:set(i, { text = "" }) end
  end
  app:set("o_gen", { text = fit("Made " .. fe(gen) .. " FE/t", 122) })
  app:set("o_use", { text = fit(machines == 0 and "" or busy .. "/" .. machines .. " busy " .. fe(use) .. "/t", 122), tooltip = { busy .. " of " .. machines .. " machines working", "using " .. fe(use) .. " FE/t", offn .. " turned off here" } })
  local list = {}
  for _, name in ipairs(ORDER) do local d = DEV[name]; if d.rank < 15 or d.kind == "unformed" then if not d.dup then list[#list + 1] = d end end end
  for _, name in ipairs(ORDER) do local d = DEV[name]; if d.kind == "miner" then list[#list + 1] = d end end
  table.sort(list, function(a, b2) if a.rank ~= b2.rank then return a.rank < b2.rank end return a.name < b2.name end)
  local fission = false
  for _, d in ipairs(list) do if d.kind == "fission" then fission = true end end
  for i = 1, MULTI do
    local d = list[i]
    if i == MULTI and #list > MULTI then
      app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "+" .. (#list - MULTI + 1) .. " more", color = C.dim }); app:set("o_state" .. i, { text = "" })
    elseif d then
      local t, c = stateOf(d)
      app:set("o_led" .. i, { visible = true, color = c }); app:set("o_name" .. i, { text = fit(labelOf(d), 114), color = C.text }); app:set("o_state" .. i, { text = fit(t, 122), color = c, tooltip = { labelOf(d), t } })
    else app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "" }); app:set("o_state" .. i, { text = "", tooltip = NIL }) end
  end
  if #ORDER == 0 then
    app:set("o_name1", { text = "", color = C.dim })
    local t = K.wrap("No Mekanism blocks found yet. Put a wired modem on each machine, right-click it so it lights red, and join it to this computer with networking cable.", 246, ALERTS)
    for i = 1, ALERTS do app:set("o_al" .. i, { text = t[i] or "", color = C.warn, tooltip = NIL }) end
  else
    for i = 1, ALERTS do
      local a = alerts[i]
      if i == ALERTS and #alerts > ALERTS then a = { text = "and " .. (#alerts - ALERTS + 1) .. " more", color = C.dim } end
      app:set("o_al" .. i, { text = a and fit(a.text, 246) or i == 1 and "No alerts" or "", color = a and a.color or C.dim, tooltip = a and #a.text > 40 and K.wrap(a.text, 240) or NIL })
    end
  end
  app:set("o_scram", { visible = fission })
  app:set("o_off", { enabled = machines > offn }); app:set("o_on", { enabled = offn > 0 })
end

local SAFE = {
  { "scram", "Auto-scram", bool = true, tip = { "Stops a fission reactor before it gets damaged.", "Checked twice a second while this computer runs,", "so keep it loaded together with the reactor." } },
  { "heat", "  at heat", 50, 400, 1190, " K", tip = "Damage starts at 1200 K" },
  { "coolant", "  if coolant below", 5, 0, 90, "%" },
  { "waste", "  if waste above", 5, 10, 99, "%", tip = "A full waste tank leaks radiation" },
  { "hi", "Battery: stop at", 5, 10, 100, "%", tip = "For reactors and generators with Auto turned on" },
  { "lo", "Battery: start at", 5, 0, 95, "%", tip = "For reactors and generators with Auto turned on" },
  { "chat", "Chat alerts", bool = true, tip = "Needs an Advanced Peripherals Chat Box on the cable" },
  { "wall", "Show on the wall", bool = true, tip = "Mirrors this menu on the Tom's Peripherals wall. Only one app can use a wall." },
}
local function buildSafety()
  for i, s in ipairs(SAFE) do
    local y = 22 + (i - 1) * 16
    app:add { type = "label", id = "s_l" .. i, page = 7, x = 5, y = y + 3, w = 130, h = 10, text = s[2], color = C.text, tooltip = s.tip }
    if s.bool then app:button("s_b" .. i, 7, 137, y, 114, 14, "", s.tip)
    else
      app:button("s_m" .. i, 7, 137, y, 20, 14, "-"); app:button("s_p" .. i, 7, 231, y, 20, 14, "+")
      app:add { type = "label", id = "s_v" .. i, page = 7, x = 159, y = y + 3, w = 70, h = 10, align = "center", text = "" }
    end
  end
  app:label("s_help1", 7, 5, 153, 246, "Turn on Auto on a reactor or generator to", C.dim)
  app:label("s_help2", 7, 5, 163, 246, "make it follow the battery.", C.dim)
end
app.wallOn = false
local function drawSafety()
  for i, s in ipairs(SAFE) do
    if s.bool then
      local v = cfg[s[1]]
      if s[1] == "wall" then v = app.wallOn end
      local t = v and "On" or "Off"
      if s[1] == "chat" and v and not K.names("chat_box")[1] then t = "No Chat Box" end
      if s[1] == "wall" and v and not peripheral.find("tm_gpu") then t = "No wall found" end
      app:set("s_b" .. i, { text = t })
    else app:set("s_v" .. i, { text = cfg[s[1]] .. s[6] }) end
  end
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

local function sumsOf() local o = {}; for _, d in pairs(DEV) do if not d.dup then o[#o + 1] = d end end return o end

local function togglePower(P, d, shift)
  local on = not isOn(d)
  if d.kind == "fission" and on and cfg.trips[d.name] then
    if not sure("start" .. d.name, "Auto-scram stopped it: " .. cfg.trips[d.name] .. ". Click again to start") then return end
  end
  if shift and d.kind ~= "fission" then
    local list = {}
    for _, x in pairs(DEV) do if x.base == d.base and x.kind == d.kind and canPower(x) and isOn(x) ~= on then list[#list + 1] = x end end
    local n, bad = powerMany(list, on)
    for _, x in ipairs(list) do cfg.held[x.name] = nil end
    save()
    return say(bad or ((on and "Turned on " or "Turned off ") .. n .. " x " .. d.base), bad and C.warn or C.good)
  end
  local ok, err = power(d, on)
  if ok then cfg.held[d.name] = nil; if not on and d.kind ~= "fission" and d.kind ~= "miner" then cfg.auto[d.name] = nil end end
  save()
  report(ok, err, labelOf(d) .. (on and " started" or " stopped"))
end

local function submit(P, d, text)
  local e = editTarget(P, d)
  if e == "search" or e == "amount" then return end
  text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if e == "name" then
    cfg.names[d.name] = text ~= "" and text:sub(1, 32) or nil
    save(); say(text ~= "" and "Now called " .. text or "Back to its normal name")
    P.pane:value("")
  elseif e == "filter" then
    if text == "" then return end
    local pre, f = FILTER[d.type], nil
    if text:sub(1, 1) == "#" then f = { type = pre .. "_TAG_FILTER", tag = text:sub(2) }
    elseif text:sub(1, 1) == "@" then f = { type = pre .. "_MODID_FILTER", modid = text:sub(2) }
    else
      text = text:lower():gsub(" ", "_")
      f = { type = pre .. "_ITEMSTACK_FILTER", item = text:find(":") and text or "minecraft:" .. text }
    end
    f.enabled = true
    local ok, err = call(d, "addFilter", f)
    if ok == false then ok, err = nil, "It already has that filter" end
    if not ok and tostring(err):find("nvalid or missing") then err = "Nothing is called " .. text end
    report(ok, plain(err), "Added " .. filterName(f))
    if ok then P.pane:value("") end
  elseif e.freq then
    if text == "" then return end
    local ok, err = call(d, "setFrequency", text)
    if not ok and tostring(err):find("found") then ok, err = call(d, "createFrequency", text) end
    report(ok, plain(err), "Frequency: " .. text)
    if ok then P.pane:value("") end
  else
    local n = tonumber((text:gsub(",", "")))
    if not n then return say("Type a number", C.warn) end
    local v, err = putNumber(d, e, n)
    report(v, err, e.text .. " set to " .. tostring(v))
    if v then P.pane:value(v) end
  end
end

local function fillOrEmpty(P, d, dir, text, shift)
  local t = P.own and P.own[P.tank or 1]
  if not t then return say("Its tanks can't be reached", C.bad) end
  if not P.other then return say("Nothing to connect it to", C.warn) end
  local at = kept(d, t, dir)
  if shift and at then
    table.remove(cfg.keep[d.name], at)
    if #cfg.keep[d.name] == 0 then cfg.keep[d.name] = nil end
    save()
    return say("No longer kept " .. (dir == "fill" and "full" or "empty"))
  end
  local n, words = parseWant(text)
  local fill = dir == "fill"
  local from, to = fill and P.other or d.name, fill and d.name or P.other
  local kind, name = t.kind, t.name or fill and roleOf(d, t)[2] or nil
  if words then
    kind, name = findStuff(from, words)
    if not kind then return say(endName(from) .. " has no " .. words, C.warn) end
  end
  if not name and not fill then return say("That tank is empty", C.warn) end
  if not name and peripheral.hasType(from, "storage_bridge") then return say("Type what to put in, for example: 5000 hydrogen", C.warn) end
  local why, never = reactorRisk(d, t, fill)
  if never then return say(why, C.bad) end
  if why and not sure("risk" .. d.name, why .. ". Click again to do it anyway") then return end
  local m = { from = from, to = to, kind = kind, name = name, hand = not fill or nil, tank = t.tank }
  if shift then
    cfg.keep[d.name] = cfg.keep[d.name] or {}
    table.insert(cfg.keep[d.name], m)
    save()
  end
  local got, err = moveTank { from = from, to = to, kind = kind, name = name, hand = m.hand, amount = n }
  local what = name and K.pretty(name) or "mB"
  if shift and not got then return say("Kept from now on, but: " .. tostring(err), C.warn) end
  if shift then return say("Keeps it " .. (fill and "full from " or "empty into ") .. endName(P.other)) end
  if got == 0 then return say("Nothing moved: " .. (fill and "full, or none of it in " .. endName(from) or endName(to) .. " can't take it"), C.warn) end
  report(got, err, "Moved " .. short(got) .. " " .. what .. " to " .. endName(to))
end

local function paneClick(P, what, who, shift)
  local p, d = P.pane, selected(P)
  local row = tonumber(what:match("^row(%d)$"))
  if row then
    local r = p.list and p.list[(p.at - 1) * K.ROWS + row]
    if r and P.view == "tanks" then P.other = r.key; return redraw(P) end
    if r then P.sel, P.view, P.opt, P.from = r.key, "info", nil, 0; return redraw(P, true) end
    return
  end
  if what == "prev" then p.at = p.at - 1; return redraw(P) end
  if what == "next" then p.at = p.at + 1; return redraw(P) end
  if not d then return end
  local opt, act = tonumber(what:match("^opt(%d)$")), tonumber(what:match("^act(%d)$"))
  if opt and P.view == "set" then
    local o = optionsOf(d)[P.from + opt]
    if not o then return end
    if o.step then P.opt = o; return redraw(P, true) end
    if o.freq then P.opt = o; P.pane:value("") end
    report(nextOption(d, o))
  elseif opt and P.view == "sides" then
    if opt == 1 then
      for i, t in ipairs(P.types or {}) do if t == P.ttype then P.ttype = P.types[i % #P.types + 1]; break end end
    else
      local ok, err = call(d, shift and "decrementMode" or "incrementMode", P.ttype, SIDES[opt - 1])
      report(ok, plain(err))
    end
  elseif opt and P.view == "tanks" then P.tank = opt
  elseif opt and P.view == "items" then
    if opt == 1 then
      local list, at = storages()
      if #list > 1 then cfg.store = list[at % #list + 1].name; save(); P.fedAt = nil end
    elseif opt == 2 or opt == 3 then
      local role = opt == 2 and "inp" or "out"
      local n = nextInv(d, role, shift)
      if n then setIo(d, role, n) else say("Put a hopper with a wired modem on it first", C.warn) end
    elseif opt == 4 then
      setIo(d, "auto", not ioOf(d).auto or nil)
      if ioOf(d).auto and not ioOf(d).out then say("Click Out too, and pick where the results end up", C.warn) end
    end
  elseif opt and P.view == "filters" then
    local f = P.filters and P.filters[P.from + opt]
    if not f or not sure("f" .. d.name .. filterName(f), "Click again to remove " .. filterName(f)) then return end
    local ok, err = call(d, "removeFilter", f)
    report(ok, plain(err), "Removed " .. filterName(f))
  elseif act then
    local a = P.acts and P.acts[act]
    if a == "power" then togglePower(P, d, shift)
    elseif a == "items" then
      P.view, P.opt, P.from = "items", nil, 0
      say("Click an item: 64, right: 1, shift: fill")
      return redraw(P, true)
    elseif a == "set" or a == "sides" or a == "filters" then P.view, P.opt, P.from = a, nil, 0; return redraw(P, true)
    elseif a == "tanks" then
      P.view, P.opt, P.from, P.tank, P.listAt = "tanks", nil, 0, 1, p.at
      p.at = 1
      say("Pick the other end on the left, then Fill or Empty")
      return redraw(P, true)
    elseif a == "fill" or a == "empty" then fillOrEmpty(P, d, a, app:typed(who, p.id .. "edit"), shift)
    elseif a == "back" and P.view == "tanks" then
      P.view, p.at = "info", P.listAt or 1
      return redraw(P, true)
    elseif a == "back" then P.view, P.opt, P.from = "info", nil, 0; return redraw(P, true)
    elseif a == "more" then P.from = P.from + K.LINES; P.opt = nil
    elseif a == "collect" then
      local n, err = collect(d)
      report(n, err, n == 0 and "Nothing to collect" or "Collected " .. short(n) .. (n == 1 and " item" or " items"))
      P.fedAt = nil
    elseif a == "eject" then local ok, err = call(d, "setEjecting", P.ttype, not P.eject); report(ok, plain(err))
    elseif a == "reset" then
      if d.kind == "miner" and d.v.getState ~= "IDLE" and not sure("reset" .. d.name, "Click again: it stops and has to search again") then return end
      local ok, err = call(d, "reset"); report(ok, plain(err), labelOf(d) .. " reset")
    elseif a == "dump" then
      if not sure("dump" .. d.name, "Click again to throw the chemical away") then return end
      local ok, err = call(d, d.m.dumpChemical and "dumpChemical" or "dumpInfuseType"); report(ok, plain(err), "Emptied")
    elseif a == "auto" then
      cfg.auto[d.name] = not cfg.auto[d.name] or nil; save()
      if cfg.auto[d.name] then
        local b = battery()
        say(b and "Follows the battery now" or "Needs an Induction Matrix or cube on the cable", b and C.good or C.warn)
      else say("No longer follows the battery") end
    end
  elseif what == "minus" or what == "plus" then
    local e = editTarget(P, d)
    if type(e) ~= "table" or not e.step then return end
    local v = getOption(d, e)
    if v == nil then return end
    local n, err = putNumber(d, e, v + (what == "plus" and 1 or -1) * e.step * (shift and 10 or 1))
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
  if id == "o_scram" then
    local list = {}
    for _, d in pairs(DEV) do if d.kind == "fission" and not d.dup then list[#list + 1] = d end end
    quick(list)
    local run = {}
    for _, d in ipairs(list) do if d.v.getStatus then run[#run + 1] = d end; cfg.held[d.name] = nil end
    local n, bad = powerMany(run, false)
    say(bad or (n == 0 and "No reactor is running" or "Stopped " .. n .. (n == 1 and " reactor" or " reactors")), bad and C.bad or C.good)
    drawOverview()
  elseif id == "o_off" or id == "o_on" then
    local on, list = id == "o_on", {}
    if not on and not sure("alloff", "Click again to turn off every machine") then return end
    for _, d in pairs(DEV) do if d.kind == "machine" and canPower(d) and isOn(d) ~= on then list[#list + 1] = d end end
    local n, bad = powerMany(list, on)
    say(bad or ((on and "Turned on " or "Turned off ") .. n .. " machines"), bad and C.warn or C.good)
    quick(list); drawOverview()
  else
    local k, i = id:match("^s_(%a)(%d)$")
    local s = i and SAFE[tonumber(i)]
    if not s then return end
    if s[1] == "wall" then cfg.wall = not app.wallOn; app:setWall(cfg.wall)
    elseif s.bool then cfg[s[1]] = not cfg[s[1]]
    else
      cfg[s[1]] = math.max(s[4], math.min(s[5], cfg[s[1]] + (k == "p" and 1 or -1) * s[3]))
      if cfg.lo >= cfg.hi then if s[1] == "hi" then cfg.lo = math.max(0, cfg.hi - 5) else cfg.hi = math.min(100, cfg.lo + 5) end end
    end
    if s[1] == "scram" then say(cfg.scram and "Reactors are watched" or "Reactors are NOT watched any more", cfg.scram and C.good or C.bad) end
    save(); drawSafety()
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
local function onInsert(id, who, slot, count)
  for s in pairs(app.T.list()) do pcall(app.T.givePlayer, who, s) end
end

---------------------------------------------------------------- refreshing
local function showTab(tab, fill)
  if tab == 1 then quick(sumsOf()); findAlerts(); drawOverview()
  elseif tab == 7 then drawSafety()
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
      if n % 10 == 0 then app:push("main", "collect", autoCollect) end
      if n % 5 == 0 and next(cfg.keep) then app:push("main", "keep", keepMoving) end
      if n % 15 == 0 and app:viewers() > app:viewers(1) then app:push("main", "sums", function() quick(sumsOf()); findAlerts() end) end
      if app.msgAt and os.clock() - app.msgAt > 10 then app.msgAt = nil; app:push("main", "msg", function() app:set("msg", { text = "", tooltip = NIL }) end) end
    end
    if n % 30 == 0 then app:push("main", "scan", function() if app.T and scan() then live() end end) end
  end
end
local function guard()
  while true do
    local ok, err = pcall(guardOnce)
    if not ok then
      if tostring(err):find("Terminated", 1, true) then error(err, 0) end
      printError("Safety: " .. tostring(err))
    end
    sleep(0.5)
  end
end

---------------------------------------------------------------- start
print("mek " .. VERSION)
do
  local ok, why = app:connect()
  if not ok then error(why, 0) end
end
app:add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 26, color = 0x4A6FA5, tabs = {
  { item = "minecraft:clock", tooltip = "Overview" },
  { item = "mekanismgenerators:fission_reactor_logic_adapter", tooltip = "Reactors, turbines, boilers, matrix" },
  { item = "mekanism:enrichment_chamber", tooltip = "Machines" },
  { item = "mekanismgenerators:wind_generator", tooltip = "Generators and energy cubes" },
  { item = "mekanism:ultimate_chemical_tank", tooltip = "Tanks, bins, QIO, teleporters and the rest" },
  { item = "mekanism:digital_miner", tooltip = "Digital Miners" },
  { item = "mekanism:industrial_alarm", tooltip = "Safety and automatic rules" } } }
app:label("count", nil, 196, 7, 56, "")
app:label("msg", nil, 5, 178, 246, "")
app.msgPx = 246
buildOverview(); buildSafety()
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
app:push("main", "live", function() live(); drawSafety(); showTab(1) end)

local kinds = 0
for _ in pairs(DEV) do kinds = kinds + 1 end
print("Ready on " .. app.TN .. ". Right-click it.")
print(kinds .. " Mekanism blocks on the cable")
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
      if scan() or app.TN ~= had then live(); drawSafety() end
    end } end,
  ticks, guard, function() app:wall() end)

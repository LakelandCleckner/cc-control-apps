-- mobfarm: run Mob Grinding Utils farms from a Menu Terminal (cc_menus). Right-click the terminal to open it.
--   mobfarm                    run it
--   mobfarm menu_terminal_1    run it on that Menu Terminal (remembered)
--   mobfarm startup            run it, and start it whenever this computer boots
-- Needs panelkit.lua and menuwall.lua next to it, and the CC Machines add-on on the server. Every block it
-- controls must be on the computer's cable (wired modem on the block, right-clicked).
local VERSION = "1.0.0"
local DIR = fs.getDir(shell.getRunningProgram())
local K = require("panelkit")
local C, NIL, fit, short = K.C, K.NIL, K.fit, K.short

local SAVE = fs.combine(DIR, "mobfarm.sys")
local cfg = K.load(SAVE, {})
if cfg.chat == nil then cfg.chat = true end
cfg.names = cfg.names or {}       -- peripheral name -> the player's own name for it
cfg.farm = cfg.farm or {}         -- peripheral name -> farm id
cfg.farms = cfg.farms or {}       -- farm id -> { name=, full=, fuel=, redstone=, runon=, tap=, held=, over=, clear= }
cfg.want = cfg.want or {}         -- fan, masher, spawner -> what this app set last
cfg.alone = cfg.alone or {}       -- left out of the farm's Start and Stop
cfg.taps = cfg.taps or {}         -- open tap -> when to close it
local function save() K.save(SAVE, cfg) end

local arg1 = ...
if arg1 == "startup" then
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone. Add this line to it: shell.run(\"bg mobfarm\")")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "mobfarm") .. '")\n'); f.close()
    print("mobfarm will start on boot")
  end
elseif arg1 then cfg.terminal = arg1; save() end

local app = K.new { id = "mobfarm", title = "Mob farms", width = 256, height = 192, terminal = cfg.terminal }
local function say(t, c) app:say(t, c) end
local function now() return os.epoch("utc") / 1000 end

---------------------------------------------------------------- blocks
local MOD = "mob_grinding_utils:"
local JELLY = MOD .. "solid_xp_baby"
local REACH = 24                  -- blocks this close to each other start out in the same farm
local NEAR_FULL, ROOM = 0.95, 0.8 -- a tank is full / has room again
local FUEL_LOW, FUEL_TO = 16, 32  -- jelly babies: refill a spawner below, and up to

-- { part of the type, kind, tab, name, icon, tank size when the add-on isn't there to tell }
local KINDS = {
  { "entity_spawner", "spawner", 2, "Spawner", "entity_spawner" },
  { "absorption_hopper", "hopper", 4, "Hopper", "absorption_hopper", 16000 },
  { "xp_?solidifier", "solid", 5, "Solidifier", "xpsolidifier", 16000 },
  { "xp_tap", "tap", 5, "XP tap", "xp_tap" },
  { "tank_sink", "tank", 5, "XP drain", "tank_sink", 32000 },
  { "jumbo_tank", "tank", 5, "Jumbo tank", "jumbo_tank", 1024000 },
  { "tank", "tank", 5, "Tank", "tank", 32000 },
  { "saw", "saw", 3, "Masher", "saw" },
  { "fan", "fan", 3, "Fan", "fan" },
}
local RANK = { spawner = 1, saw = 1, fan = 2, hopper = 1, tank = 1, solid = 2, tap = 3 }
local LEVER = { spawner = true, saw = true, fan = true }   -- the game lets redstone switch these
local DEV, ORDER = {}, {}
local addon = nil                 -- true, false (blocks are here but the add-on isn't) or nil (no blocks, can't tell)

local function call(d, fn, ...)
  local r = table.pack(pcall(peripheral.call, d.name, fn, ...))
  if not r[1] then return nil, K.err(r[2]) end
  return r[2] == nil and true or r[2]
end
local function labelOf(d) return cfg.names[d.name] or d.label end
local function count(it) return type(it) == "table" and it.count or 0 end

-- one round of status for these blocks. d.s = status table, d.err = why there is none
local function read(list)
  local jobs = {}
  for _, d in ipairs(list) do
    if d.m.getStatus then jobs[#jobs + 1] = function()
      local s, err = call(d, "getStatus")
      if type(s) == "table" then d.s, d.err = s, nil else d.err = err or "No answer" end
    end end
    if d.m.list then jobs[#jobs + 1] = function() local l = call(d, "list"); if type(l) == "table" then d.items = l end end end
    if not d.m.getStatus and d.m.tanks then jobs[#jobs + 1] = function()
      local t = call(d, "tanks")
      if type(t) == "table" then local x = t[1]; d.raw = { fluid = x and { name = x.name, amount = x.amount } or nil, amount = x and x.amount or 0, capacity = d.size or 1 } end
    end end
  end
  K.together(jobs)
  for _, d in ipairs(list) do
    if not d.m.getStatus then      -- no add-on: only what plain ComputerCraft shows
      d.s = { tank = d.raw }
      if d.kind == "spawner" then d.s.fuel = d.items and d.items[1] end
      if d.kind == "solid" then d.s.output = d.items and d.items[1] end
    end
    local s = d.s
    if d.kind == "hopper" and d.items then
      local n = 0
      for slot in pairs(d.items) do if slot > 1 then n = n + 1 end end   -- slot 1 holds the range upgrade
      d.used = n
    elseif d.kind == "spawner" and s then
      local have, t = count(s.fuel), os.clock()
      d.cycle = math.ceil(100 / (1 + (s.upgrades and s.upgrades.speed or 0))) / 20
      if d.fuel and have < d.fuel and s.enabled then
        d.spawns = d.spawns or {}
        d.spawns[#d.spawns + 1] = { t, d.fuel - have }
        d.moved = t
      end
      if not s.enabled or not s.egg or have == 0 or not d.moved then d.moved = t end
      d.fuel = have
      d.stuck = t - d.moved > math.max(20, d.cycle * 4)
    end
    d.seen = true
  end
end

-- farms: blocks near each other belong together until the player says otherwise
local function newFarm()
  local id, n = 1, 0
  while cfg.farms["f" .. id] do id = id + 1 end
  cfg.farms["f" .. id] = { name = "Farm " .. id, runon = 15, tap = 300, redstone = "undo" }
  return "f" .. id
end
local function assign()
  local wait, changed = {}, false
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    if cfg.farm[name] and not cfg.farms[cfg.farm[name]] then cfg.farm[name] = nil end
    if not cfg.farm[name] and d.s and d.s.pos then wait[#wait + 1] = d end
  end
  while #wait > 0 do
    local hit
    for i, d in ipairs(wait) do
      local best, id = REACH * REACH + 1, nil
      for _, o in pairs(DEV) do
        if cfg.farm[o.name] and o.s and o.s.pos then
          local a, b = d.s.pos, o.s.pos
          local dist = (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2
          if dist < best then best, id = dist, cfg.farm[o.name] end
        end
      end
      if id then hit = i; cfg.farm[d.name] = id; break end
    end
    if not hit then hit = 1; cfg.farm[wait[1].name] = newFarm() end
    table.remove(wait, hit)
    changed = true
  end
  if changed then save() end
end
local function farmOf(d) return cfg.farm[d.name] or "?" end
local NOFARM = { name = "Mob farm" }                       -- without the add-on nobody knows where the blocks are
local function farm(id) return cfg.farms[id] or NOFARM end
local function members(id, kind)
  local out = {}
  for _, name in ipairs(ORDER) do local d = DEV[name]; if farmOf(d) == id and (not kind or d.kind == kind) then out[#out + 1] = d end end
  return out
end
local function farmIds()
  local has, out = {}, {}
  for _, d in pairs(DEV) do has[farmOf(d)] = true end
  for id in pairs(has) do out[#out + 1] = id end
  table.sort(out, function(a, b) return (tonumber(a:match("%d+")) or 0) < (tonumber(b:match("%d+")) or 0) end)
  return out
end

-- Finds every Mob Grinding Utils block on the cable. Returns true if something changed.
local function scan()
  local seen, changed = {}, false
  for _, name in ipairs(peripheral.getNames()) do
    local mine
    for _, t in ipairs({ peripheral.getType(name) }) do if t:sub(1, #MOD) == MOD then mine = t:sub(#MOD + 1) end end
    local k
    if mine then for _, x in ipairs(KINDS) do if mine:find(x[1]) then k = x; break end end end
    if k then
      seen[name] = true
      local m, n = {}, 0
      for _, fn in ipairs(peripheral.getMethods(name) or {}) do m[fn] = true; n = n + 1 end
      local d = DEV[name]
      if not d or d.count ~= n or d.kind ~= k[2] then
        DEV[name] = { name = name, m = m, count = n, kind = k[2], tab = k[3], base = k[4], icon = MOD .. k[5], size = k[6] }
        changed = true
      end
    end
  end
  for name in pairs(DEV) do if not seen[name] then DEV[name] = nil; changed = true end end
  if not changed then return false end
  ORDER, addon = {}, nil
  for name, d in pairs(DEV) do
    ORDER[#ORDER + 1] = name
    if not d.m.getStatus then addon = false elseif addon == nil then addon = true end
  end
  table.sort(ORDER, function(a, b)
    local na, nb = tonumber(a:match("_(%d+)$")) or 0, tonumber(b:match("_(%d+)$")) or 0
    if na ~= nb then return na < nb end
    return a < b
  end)
  local total, at, list = {}, {}, {}
  for _, name in ipairs(ORDER) do local d = DEV[name]; total[d.base] = (total[d.base] or 0) + 1; list[#list + 1] = d end
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    at[d.base] = (at[d.base] or 0) + 1
    d.label = d.base .. (total[d.base] > 1 and " " .. at[d.base] or "")
  end
  read(list)
  assign()
  return true
end

---------------------------------------------------------------- numbers
local function pct(x) return math.floor(x * 100 + 0.5) .. "%" end
local function fill(t) return type(t) == "table" and (t.capacity or 0) > 0 and (t.amount or 0) / t.capacity or 0 end
local function isXp(t) local n = type(t) == "table" and type(t.fluid) == "table" and t.fluid.name; return n and (n:find("xp") or n:find("experience")) ~= nil end
-- 20 mB of fluid is 1 experience point
local function levelOf(points)
  local function total(l)
    if l <= 16 then return l * l + 6 * l elseif l <= 31 then return 2.5 * l * l - 40.5 * l + 360 end
    return 4.5 * l * l - 162.5 * l + 2220
  end
  local lo, hi = 0, 100000
  while lo < hi do local m = math.floor((lo + hi + 1) / 2); if total(m) <= points then lo = m else hi = m - 1 end end
  return lo
end
local XPC = 0x5FA83B

local function xpOf(id)
  local have, max = 0, 0
  for _, d in ipairs(members(id)) do
    local t = d.s and d.s.tank
    if t and d.kind ~= "solid" and (isXp(t) or not t.fluid) then have, max = have + (t.amount or 0), max + (t.capacity or 0) end
  end
  return have, max
end
local function canSwitch(d) return d.m.setEnabled ~= nil end
local function isOn(d) return d.s ~= nil and d.s.enabled == true end
local function inFarm(d) return not cfg.alone[d.name] end
local function running(id)
  for _, kind in ipairs { "spawner", "saw", "fan" } do
    local any, on = false, false
    for _, d in ipairs(members(id, kind)) do if inFarm(d) and canSwitch(d) then any = true; on = on or isOn(d) end end
    if any then return on end
  end
  return false
end
-- why the farm has to wait: hoppers that can't take more. room = has to be well below full again
local function isFull(id, rule, room)
  local hop = members(id, "hopper")
  if rule == "loot" or rule == "both" then for _, d in ipairs(hop) do if (d.used or 0) >= (room and 13 or 16) then return "loot is full" end end end
  if rule == "xp" or rule == "both" then
    local top = room and ROOM or NEAR_FULL
    for _, d in ipairs(hop) do if d.s and fill(d.s.tank) >= top then return "XP is full" end end
    local have, max = xpOf(id)
    if #hop == 0 and max > 0 and have / max >= top then return "XP is full" end
  end
end
local function perMinute(list, span)
  local t, n = os.clock(), 0
  for _, d in ipairs(list) do
    local s = d.spawns or {}
    while s[1] and t - s[1][1] > 60 do table.remove(s, 1) end
    for _, x in ipairs(s) do n = n + x[2] end
  end
  return n
end

local function stateOf(d)
  local s = d.s
  if d.err then return "No answer", C.bad end
  if not s then return "...", C.dim end
  if d.kind == "hopper" then
    if (d.used or 0) >= 16 then return "Loot is full", C.bad end
    if fill(s.tank) >= NEAR_FULL then return "XP is full", C.bad end
    return (d.used or 0) .. "/16 slots used", C.good
  elseif d.kind == "tank" then return pct(fill(s.tank)) .. " full", fill(s.tank) >= NEAR_FULL and C.warn or C.text end
  if not d.m.getStatus then return "Needs the add-on", C.warn end
  if d.kind == "tap" then return s.enabled and "Open" or "Closed", s.enabled and C.good or C.dim end
  local lever = LEVER[d.kind] and cfg.want[d.name] ~= nil and cfg.want[d.name] ~= s.enabled
  if not s.enabled then return lever and "Off by redstone" or "Off", lever and C.warn or C.dim end
  if d.kind == "spawner" then
    if not s.egg then return "No spawn egg", C.bad end
    if count(s.fuel) == 0 then return "No jelly babies", C.bad end
    if d.stuck then return "Nothing spawns", C.bad end
  elseif d.kind == "solid" then
    if not s.mould then return "No mould", C.bad end
    if s.output then return "Output is full", C.warn end
    if not s.active then return "Not enough XP", C.warn end
    return "Making " .. pct(s.progress or 0), C.good
  end
  return lever and "On by redstone" or "Running", lever and C.warn or C.good
end

local function farmState(id)
  local f = farm(id)
  if addon == false then return "Needs the add-on", C.warn end
  if f.held then return "Waits: " .. f.held, C.warn end
  if f.clear then return "Clearing out " .. math.max(0, math.ceil(f.clear - now())) .. "s", C.warn end
  if running(id) then return "Running", C.good end
  return "Stopped", C.dim
end

---------------------------------------------------------------- problems
local alerts, told = {}, {}
local function chat(text)
  local n = cfg.chat and K.names("chat_box")[1]
  if n then pcall(peripheral.call, n, "sendMessage", text, { prefix = "Mob farm" }) end
end
-- list of { farm=, key=, text=, color= }, worst first
local function findAlerts()
  local out = {}
  local function add(id, key, text, color) out[#out + 1] = { farm = id, key = id .. key, text = text, color = color } end
  for _, id in ipairs(farmIds()) do
    local masher, mashing, spawning = false, false, false
    for _, d in ipairs(members(id)) do
      local s = d.s or {}
      if d.err then add(id, d.name, labelOf(d) .. ": no answer", C.bad) end
      if d.kind == "saw" and canSwitch(d) then masher = true; mashing = mashing or isOn(d) end
      if d.kind == "spawner" and isOn(d) then
        spawning = true
        local t, c = stateOf(d)
        if c == C.bad then add(id, d.name .. t, labelOf(d) .. ": " .. t:gsub("^%u%l", string.lower), C.bad) end
      elseif d.kind == "hopper" then
        local t, c = stateOf(d)
        if c == C.bad and not d.err then add(id, d.name .. t, labelOf(d) .. ": " .. t:gsub("^%u%l", string.lower), C.bad) end
      elseif d.kind == "solid" and isOn(d) and not s.mould then add(id, d.name, labelOf(d) .. ": no mould", C.warn) end
    end
    if spawning and masher and not mashing then add(id, "mash", "Mobs spawn but no masher is on", C.bad) end
  end
  table.sort(out, function(a, b) if (a.color == C.bad) ~= (b.color == C.bad) then return a.color == C.bad end return a.key < b.key end)
  local t, seen = os.clock(), {}
  for _, a in ipairs(out) do
    seen[a.key] = true
    if not told[a.key] then
      if a.color == C.bad then chat(farm(a.farm).name .. ": " .. a.text) end
    end
    told[a.key] = t
  end
  for k, at in pairs(told) do if not seen[k] and t - at > 60 then told[k] = nil end end   -- a flickering problem is told once
  alerts = out
  if addon == false then app:set("count", { text = "No add-on", color = C.bad, tooltip = { "The CC Machines add-on isn't on the server." } })
  else app:set("count", { text = #out == 0 and "" or #out .. (#out == 1 and " alert" or " alerts"), color = #out > 0 and out[1].color or C.dim, tooltip = NIL }) end
end

---------------------------------------------------------------- switching
local function switch(list, on)
  local jobs, n, bad = {}, 0, nil
  for _, d in ipairs(list) do
    if canSwitch(d) then jobs[#jobs + 1] = function()
      local ok, err = call(d, "setEnabled", on)
      if ok == nil then bad = labelOf(d) .. ": " .. tostring(err); return end
      n = n + 1
      if d.s then d.s.enabled = on end
      if LEVER[d.kind] then cfg.want[d.name] = on end
    end end
  end
  K.together(jobs, 30)
  return n, bad
end
local function pick(id, ...)
  local out = {}
  for _, kind in ipairs { ... } do for _, d in ipairs(members(id, kind)) do if inFarm(d) then out[#out + 1] = d end end end
  return out
end
-- mashers and fans first, so nothing spawns into a farm that isn't killing yet
local function startFarm(id)
  local f = farm(id)
  f.held, f.clear = nil, nil
  local tools, mobs = pick(id, "saw", "fan"), pick(id, "spawner")
  local n1, bad1 = switch(tools, true)
  local n2, bad2 = switch(mobs, true)
  for _, d in ipairs(mobs) do d.moved = os.clock() end
  save()
  if bad1 or bad2 then return false, bad1 or bad2 end
  if n1 + n2 == 0 then return false, "Nothing here can be switched" end
  sleep(0.5)
  read(tools)
  local lost = 0
  for _, d in ipairs(tools) do if not isOn(d) then lost = lost + 1 end end
  if lost > 0 then return false, lost .. " of " .. #tools .. " went off again: redstone" end
  return true
end
-- spawners stop at once; mashers and fans run on to finish what is left
local function stopFarm(id, atOnce)
  local f = farm(id)
  local had = false
  for _, d in ipairs(pick(id, "spawner")) do had = had or isOn(d) end
  local _, bad = switch(pick(id, "spawner"), false)
  f.held = nil
  if had and not atOnce and (f.runon or 0) > 0 and #pick(id, "saw", "fan") > 0 then f.clear = now() + f.runon
  else
    f.clear = nil
    local _, b = switch(pick(id, "saw", "fan"), false)
    bad = bad or b
  end
  save()
  return bad == nil, bad
end
local function setTaps(list, open)
  local n, bad = switch(list, open)
  for _, d in ipairs(list) do
    local wait = farm(farmOf(d)).tap or 0
    cfg.taps[d.name] = open and wait > 0 and now() + wait or nil
  end
  save()
  return n, bad
end

---------------------------------------------------------------- rules, looked at every few seconds
local function bridges()
  local out = {}
  for _, t in ipairs { "rs_bridge", "me_bridge" } do for _, n in ipairs(K.names(t)) do out[#out + 1] = n end end
  return out
end
local fuelErr = {}                -- farm -> why no fuel arrived
local function feed(id, rule)
  local mobs, err = members(id, "spawner"), nil
  local function neediest() local b; for _, d in ipairs(mobs) do if not d.err and (not b or (d.fuel or 0) < (b.fuel or 0)) then b = d end end return b end
  local function got(d, n) d.fuel = (d.fuel or 0) + n; if d.s then d.s.fuel = { name = JELLY, count = d.fuel } end end
  if #mobs == 0 then return end
  if rule == "solid" or rule == "both" then
    for _, x in ipairs(members(id, "solid")) do
      local out = x.s and x.s.output
      local d = neediest()
      if d and out and out.name == JELLY and (d.fuel or 0) < 64 then
        local n, e = call(x, "pushItems", d.name, 1)
        if type(n) == "number" then got(d, n); if n > 0 then x.s.output = nil end else err = e end
      end
    end
  end
  if rule == "storage" or rule == "both" then
    local list = bridges()
    if #list == 0 then err = "No RS or ME Bridge on the cable" end
    for _, d in ipairs(mobs) do
      if #list > 0 and (d.fuel or 0) < FUEL_LOW and not d.err then
        local n = 0
        for _, b in ipairs(list) do
          local ok, r, e = pcall(peripheral.call, b, "exportItem", d.name, { name = JELLY, count = FUEL_TO - d.fuel })
          if ok and type(r) == "number" then n = r elseif not ok then err = K.err(r) else err = tostring(e or "The bridge didn't answer") end
          if n > 0 then err = nil; break end
        end
        if n > 0 then got(d, n) elseif d.fuel == 0 then err = err or "No jelly babies in storage" end
      end
    end
  end
  fuelErr[id] = err
end
local history = {}                -- farm -> { {time, mB}... }
local function rules()
  local dirty = false
  for _, id in ipairs(farmIds()) do
    local f = farm(id)
    local have = xpOf(id)
    local h = history[id] or {}
    history[id] = h
    h[#h + 1] = { os.clock(), have }
    while #h > 2 and os.clock() - h[1][1] > 60 do table.remove(h, 1) end
    if f.fuel then feed(id, f.fuel) else fuelErr[id] = nil end
    if addon ~= false and f ~= NOFARM then
      if f.clear and now() >= f.clear then f.clear = nil; switch(pick(id, "saw", "fan"), false); dirty = true end
      local full = isFull(id, f.full)
      if f.over and not full then f.over = nil; dirty = true end
      if f.held and not isFull(id, f.full, true) then
        local ok, err = startFarm(id)
        say(ok and f.name .. " runs again" or err, ok and C.good or C.bad); dirty = true
      elseif full and not f.held and not f.over and running(id) then
        stopFarm(id); f.held = full; dirty = true
        say(f.name .. " stopped, " .. full, C.warn)
        chat(f.name .. " stopped, " .. full)
      end
      if f.redstone == "undo" then
        for _, on in ipairs { true, false } do
          local back = {}
          for _, d in ipairs(members(id)) do if LEVER[d.kind] and not d.err and cfg.want[d.name] == on and isOn(d) ~= on then back[#back + 1] = d end end
          if #back > 0 then switch(back, on) end
        end
      end
    end
  end
  for name, at in pairs(cfg.taps) do
    if now() >= at then
      cfg.taps[name] = nil; dirty = true
      if DEV[name] and isOn(DEV[name]) then switch({ DEV[name] }, false); say(labelOf(DEV[name]) .. " closed by itself") end
    end
  end
  if dirty then save() end
end

---------------------------------------------------------------- panes: tab 1 lists farms, 2 to 5 list blocks
local PANES, PREFIX = {}, {}      -- { pane, tab, sel=, view="info"|"set"|"sides", opt=, opts= }
local function selected(P)
  if P.tab == 1 then for _, id in ipairs(farmIds()) do if id == P.sel then return id end end return nil end
  local d = P.sel and DEV[P.sel]
  if d and d.tab == P.tab then return d end
end
-- settings are { text=, tip=, off=, click=function(shift) } or, for numbers, { get=, set=, min=, max= }
local function cycle(vals, v, back)
  for i, x in ipairs(vals) do if x == v then return vals[(i - 1 + (back and -1 or 1)) % #vals + 1] end end
  return vals[1]
end
local function try(ok, err) if ok == nil or ok == false then say(err or "That didn't work", C.bad); return false end return true end

local FULL = { no = "No", loot = "Loot", xp = "XP", both = "Both" }
local FUEL = { no = "By hand", solid = "Solidifier", storage = "Storage", both = "Both" }
local function secs(n) return n == 0 and "Off" or n < 60 and n .. "s" or math.floor(n / 60) .. "m" end
local function farmOptions(id)
  local f, out = farm(id), {}
  local function pickOne(key, text, vals, names, tip)
    local v = f[key] or "no"
    out[#out + 1] = { text = text .. names[v], tip = tip, click = function(shift) local n = cycle(vals, v, shift); f[key] = n ~= "no" and n or nil; save() end }
  end
  pickOne("fuel", "Fuel: ", { "no", "solid", "storage", "both" }, FUEL, { "Where the spawners' jelly babies come from.", "Solidifier: straight from this farm's solidifiers.", "Storage: from RS or AE2 through a bridge on the cable." })
  if addon == false then return out end
  pickOne("full", "Stop if full: ", { "no", "loot", "xp", "both" }, FULL, { "Stops the farm when a hopper can't take more,", "and starts it again once there is room." })
  local undo = f.redstone == "undo"
  out[#out + 1] = { text = "Redstone: " .. (undo and "Undone" or "Wins"), tip = { "Redstone switches spawners, mashers and fans too,", "and a block placed beside one can turn it off.", "Undone: the app puts back what you set here.", "Wins: it leaves them as redstone put them." },
    click = function() f.redstone = not undo and "undo" or "wins"; save() end }
  local r = f.runon or 0
  out[#out + 1] = { text = "Run on: " .. secs(r), tip = { "After Stop, mashers and fans keep going this long", "to finish the mobs that are left." }, click = function(shift) f.runon = cycle({ 0, 15, 30, 60, 120 }, r, shift); save() end }
  local t = f.tap or 0
  out[#out + 1] = { text = "Taps shut: " .. (t == 0 and "Never" or secs(t)), tip = "XP taps opened here close by themselves after this long", click = function(shift) f.tap = cycle({ 0, 60, 300, 900 }, t, shift); save() end }
  local shows, any = {}, false
  for _, d in ipairs(members(id)) do if d.m.setShowArea then shows[#shows + 1] = d; any = any or d.s and d.s.showArea == true end end
  if #shows > 0 then out[#out + 1] = { text = "Show areas: " .. (any and "On" or "Off"), tip = "Draws the working area of every spawner, fan and hopper in the world", click = function()
    local jobs, bad = {}, nil
    for _, d in ipairs(shows) do jobs[#jobs + 1] = function() local ok, e = call(d, "setShowArea", not any); if ok == nil then bad = e elseif d.s then d.s.showArea = not any end end end
    K.together(jobs); if bad then say(bad, C.bad) end
  end } end
  return out
end

local AXES = { { "x", "X", "east", "west" }, { "y", "Y", "up", "down" }, { "z", "Z", "south", "north" } }
local function blockOptions(d)
  local out, s = {}, d.s or {}
  if cfg.farm[d.name] then
    out[1] = { text = fit("Farm: " .. farm(farmOf(d)).name, 114), tip = { farm(farmOf(d)).name, "Click: next farm. The last step makes a new one." }, click = function()
      local ids, me, at = farmIds(), farmOf(d), 1
      for i, id in ipairs(ids) do if id == me then at = i end end
      local id = ids[at + 1]
      if not id then id = #members(me) > 1 and newFarm() or ids[1] end      -- alone in the last farm: back to the first
      cfg.farm[d.name] = id; save()
      if #members(me) == 0 then cfg.farms[me] = nil; save() end
      say(labelOf(d) .. " is in " .. farm(id).name)
    end }
  end
  if LEVER[d.kind] and canSwitch(d) then
    out[#out + 1] = { text = "With farm: " .. (inFarm(d) and "Yes" or "No"), tip = "No: Start and Stop of the farm leave it alone", click = function() cfg.alone[d.name] = inFarm(d) or nil; save() end }
  end
  if d.m.setArea and s.area then
    for _, a in ipairs(AXES) do
      local max = a[1] == "y" and s.area.maxUp or s.area.maxSideways
      if d.kind == "spawner" and a[1] == "y" then max = 1 + (s.upgrades and s.upgrades.height or 0) end   -- the mod's own limit
      local v = s.area[a[1]]
      out[#out + 1] = { id = a[1], text = a[2] .. ": " .. (v == 0 and "0" or math.abs(v) .. " " .. (v > 0 and a[3] or a[4])), tip = { "Moves the area up to " .. max .. " blocks.", "Plus is " .. a[3] .. ", minus is " .. a[4] .. "." }, value = v,
        set = function(n)
          n = math.max(-max, math.min(max, n))
          local p = { x = s.area.x, y = s.area.y, z = s.area.z }
          p[a[1]] = n
          return call(d, "setArea", p.x, p.y, p.z)
        end }
    end
  end
  if d.m.setShowArea then
    out[#out + 1] = { text = "Show area: " .. (s.showArea and "On" or "Off"), tip = "Draws its working area in the world", click = function() try(call(d, "setShowArea", not s.showArea)) end }
  end
  if d.m.setOutputSide then
    out[#out + 1] = { text = "Output: " .. K.pretty(s.outputSide or "none"), tip = { "The side it pushes finished items out of.", "None is best when the farm takes them as fuel." },
      click = function(shift) try(call(d, "setOutputSide", cycle({ "none", "north", "east", "south", "west" }, s.outputSide or "none", shift))) end }
  end
  return out
end
local SIDES, SIDE = { "up", "down", "north", "south", "east", "west" }, { none = "Closed", items = "Items out", fluid = "XP out" }
local function sideOptions(d)
  local out = {}
  for _, side in ipairs(SIDES) do
    local v = d.s and d.s.sides and d.s.sides[side] or "none"
    out[#out + 1] = { text = K.pretty(side) .. ": " .. (SIDE[v] or v), tip = "Click to change what this side pushes out", click = function(shift) try(call(d, "setSideMode", side, cycle({ "none", "items", "fluid" }, v, shift))) end }
  end
  return out
end

local function tankBar(l, t, name)
  if type(t) ~= "table" then return end
  local xp = isXp(t)
  local text = (t.amount or 0) == 0 and name .. " empty" or xp and "XP " .. short(t.amount / 20) .. " (lvl " .. levelOf(t.amount / 20) .. ")" or short(t.amount) .. " mB"
  l[#l + 1] = { bar = fill(t), text = text, color = xp and XPC or nil, tip = { type(t.fluid) == "table" and (t.fluid.displayName or K.pretty(t.fluid.name)) or "Empty", short(t.amount) .. " of " .. short(t.capacity) .. " mB",
    xp and short(t.amount / 20) .. " points, enough for level " .. levelOf(t.amount / 20) .. " from zero" or nil } }
end
local function mobOf(s) return s.egg and (s.egg.displayName or K.pretty(s.egg.name)):gsub(" [Ss]pawn [Ee]gg$", "") or nil end

local function drawFarm(P, id)
  local p, f = P.pane, farm(id)
  local t, c = farmState(id)
  p:head(f.name, t, c)
  P.opts = nil
  local l, acts = {}, {}
  if P.view == "set" then
    P.opts = farmOptions(id)
    for _, o in ipairs(P.opts) do l[#l + 1] = { opt = true, text = o.text, tip = o.tip, off = o.off } end
    if fuelErr[id] then l[#l + 1] = { text = fuelErr[id], color = C.bad } end
    acts = { { "back", "Back" } }
  else
    local n, on = {}, {}
    for _, d in ipairs(members(id)) do n[d.kind] = (n[d.kind] or 0) + 1; if isOn(d) then on[d.kind] = (on[d.kind] or 0) + 1 end end
    local function onOf(kind) return addon == false and tostring(n[kind]) or (on[kind] or 0) .. "/" .. n[kind] .. " on" end
    local bad
    for _, a in ipairs(alerts) do if a.farm == id then bad = a; break end end
    if fuelErr[id] and not (bad and bad.color == C.bad) then bad = { text = fuelErr[id], color = C.bad } end
    if n.spawner then l[#l + 1] = { text = "Spawners " .. onOf("spawner") } end
    if n.saw then l[#l + 1] = { text = "Mashers  " .. onOf("saw") } end
    if n.fan then l[#l + 1] = { text = "Fans     " .. onOf("fan") } end
    local have, max = xpOf(id)
    if max > 0 then
      local h = history[id] or {}
      local a, b = h[1], h[#h]
      local rate = a and b[1] - a[1] >= 10 and (b[2] - a[2]) / 20 / (b[1] - a[1]) * 60 or nil
      l[#l + 1] = { bar = have / max, text = "XP " .. short(math.floor(have / 20)) .. " (lvl " .. levelOf(have / 20) .. ")", color = XPC, tip = { short(math.floor(have / 20)) .. " XP points stored, " .. pct(have / max) .. " full",
        rate and (rate < 0 and "Going down " or "Going up ") .. short(math.floor(math.abs(rate))) .. " points a minute" or "Measuring..." } }
    end
    if n.hopper then
      local used = 0
      for _, d in ipairs(members(id, "hopper")) do used = used + (d.used or 0) end
      l[#l + 1] = { bar = used / (n.hopper * 16), text = "Loot " .. used .. "/" .. n.hopper * 16, color = used >= n.hopper * 13 and 0xD9902F or nil, tip = "Item slots in use in the hoppers" }
    end
    if n.spawner then
      local fuel, use, mobs = 0, 0, members(id, "spawner")
      for _, d in ipairs(mobs) do fuel = fuel + (d.fuel or 0); if isOn(d) and (d.fuel or 0) > 0 and not d.stuck then use = use + 1 / d.cycle end end
      local each = perMinute(mobs)
      l[#l + 1] = { text = "Fuel " .. short(fuel) .. (use > 0 and " (" .. K.time(fuel / use) .. ")" or ""), color = fuel == 0 and C.bad or C.text, tip = { fuel .. " jelly babies in the spawners, one for each mob", use > 0 and "Lasts about " .. K.time(fuel / use) or "Nothing is using them", each .. " mobs in the last minute" } }
    end
    if bad then l[math.min(#l + 1, K.LINES)] = { text = bad.text, color = bad.color } end
    if addon ~= false then
      if f.clear and not f.held then acts[1] = { "stop", "Stop now", tip = "Mashers and fans stop at once" }
      elseif running(id) and not f.held then acts[1] = { "stop", "Stop", tip = { "Stops the spawners. Mashers and fans follow", "after " .. secs(f.runon or 0) .. ". Shift: everything at once." } }
      else acts[1] = { "start", "Start", tip = "Mashers and fans first, then the spawners" } end
      if f.held then acts[#acts + 1] = { "hold", "Stay off", tip = "Don't start again by itself" } end
      if n.tap then acts[#acts + 1] = (on.tap or 0) > 0 and { "shut", "Shut taps" } or { "open", "Open taps", tip = "Drops the stored XP as orbs. " .. ((f.tap or 0) > 0 and "Shuts after " .. secs(f.tap) or "Stays open") } end
      if n.solid and not f.held then acts[#acts + 1] = (on.solid or 0) > 0 and { "jellyoff", "Jelly off", tip = "Turns the solidifiers off" } or { "jellyon", "Jelly on", tip = "Turns the solidifiers on" } end
    end
    acts[#acts + 1] = { "set", "Rules" }
  end
  P.acts = acts
  local show = {}
  for i, a in ipairs(acts) do show[i] = { text = a[2], tip = a.tip } end
  p:lines(l); p:acts(show)
  p:editor(P.view ~= "set" and f ~= NOFARM and { hint = "New name", tip = "Type a name for this farm and press OK" } or nil)
end

local SAWS = { sharpness = "Sharpness", looting = "Looting", fire = "Fire", smite = "Smite", arthropod = "Arthropod", beheading = "Beheading" }
local function drawBlock(P, d)
  local p, s = P.pane, d.s or {}
  local t, c = stateOf(d)
  local why = d.err
  if t == "Nothing spawns" then why = "No free spot in its area, too bright for this mob, or the world is on Peaceful" end
  if t:find("by redstone") then why = t .. ": something changed it after you set it here" end
  p:head(labelOf(d), t, c, why and K.wrap(why, 240) or nil)
  local l, acts = {}, {}
  P.opts = P.view == "set" and blockOptions(d) or P.view == "sides" and sideOptions(d) or nil
  if P.opts then
    local there = false
    for _, o in ipairs(P.opts) do
      local mine = P.opt ~= nil and o.id == P.opt
      there = there or mine
      l[#l + 1] = { opt = true, text = (mine and ">" or "") .. o.text, tip = o.tip }
    end
    if not there then P.opt = nil end
    acts = { { "back", "Back" } }
  else
    if d.kind == "spawner" then
      if s.egg then l[#l + 1] = { text = mobOf(s), color = C.gold } end
      if s.enabled then l[#l + 1] = { bar = s.progress or 0, text = "Next mob" } end
      l[#l + 1] = { text = "Fuel " .. (d.fuel or 0) .. ((d.fuel or 0) > 0 and s.enabled and not d.stuck and " (" .. K.time(d.fuel * d.cycle) .. ")" or ""), color = (d.fuel or 0) == 0 and C.bad or C.text, tip = "Jelly babies, one for each mob" }
      if s.upgrades then
        local u = s.upgrades
        l[#l + 1] = { text = perMinute({ d }) .. " mobs/min", tip = { "In the last minute.", "Tries every " .. d.cycle .. " seconds" } }
        l[#l + 1] = { text = "Area " .. 3 + 2 * u.width .. "x" .. 3 + 2 * u.width .. "x" .. 1 + 2 * u.height, tip = "Wide, long, high" }
        l[#l + 1] = { text = "Speed upgrades " .. u.speed }
      end
    elseif d.kind == "hopper" then
      l[#l + 1] = { bar = (d.used or 0) / 16, text = "Loot " .. (d.used or 0) .. "/16", color = (d.used or 0) >= 13 and 0xD9902F or nil, tip = "Item slots in use" }
      tankBar(l, s.tank, "XP")
      if s.area then local w = 7 + 2 * (s.rangeUpgrades or 0); l[#l + 1] = { text = "Area " .. w .. "x" .. w .. "x" .. w, tip = (s.rangeUpgrades or 0) .. " range upgrades" } end
      if s.sides then
        local n = 0
        for _, v in pairs(s.sides) do if v ~= "none" then n = n + 1 end end
        l[#l + 1] = { text = n == 0 and "All sides closed" or n .. (n == 1 and " side" or " sides") .. " open", color = n == 0 and C.warn or C.text, tip = n == 0 and "It only fills up. Open a side toward a chest or tank under Sides." or nil }
      end
      l[#l + 1] = { text = "Redstone stops it", color = C.dim, tip = { "A redstone signal stops it from picking things up.", "It has no other switch." } }
    elseif d.kind == "saw" then
      for _, u in ipairs(s.upgrades or {}) do
        local k = tostring(u.name):match("saw_upgrade_(%a+)")
        l[#l + 1] = { text = (SAWS[k] or u.displayName or K.pretty(u.name)) .. " " .. u.count }
      end
      if #l == 0 and s.upgrades then l[1] = { text = "No upgrades", color = C.dim } end
    elseif d.kind == "fan" and s.upgrades then
      local u = s.upgrades
      l[#l + 1] = { text = "Wind " .. 1 + 2 * u.width .. " wide" }
      l[#l + 1] = { text = "     " .. 1 + 2 * u.height .. " high" }
      l[#l + 1] = { text = "Reach up to " .. 5 + u.speed }
    elseif d.kind == "solid" then
      if s.enabled then l[#l + 1] = { bar = s.progress or 0, text = "Moulding" } end
      tankBar(l, s.tank, "XP")
      if d.m.getStatus then l[#l + 1] = { text = "Mould: " .. (s.mould and "in" or "none"), tip = s.mould and s.mould.displayName or "Put an XP mould in it by hand", color = s.mould and C.text or C.bad } end
      l[#l + 1] = { text = "Output: " .. (s.output and s.output.count .. " " .. (s.output.displayName or K.pretty(s.output.name)) or "empty") }
      if s.speedUpgrades then l[#l + 1] = { text = "Speed upgrades " .. s.speedUpgrades } end
    elseif d.kind == "tank" then
      tankBar(l, s.tank, "Tank")
      if s.tank then l[#l + 1] = { text = short(s.tank.amount) .. "/" .. short(s.tank.capacity) .. " mB" } end
    elseif d.kind == "tap" then
      l[#l + 1] = { text = "Drops XP as orbs", color = C.dim }
      if cfg.taps[d.name] and s.enabled then l[#l + 1] = { text = "Shuts in " .. K.time(math.max(0, cfg.taps[d.name] - now())) } end
    end
    if cfg.farm[d.name] and #l < K.LINES then l[#l + 1] = { text = farm(farmOf(d)).name .. (cfg.alone[d.name] and ", alone" or ""), color = C.dim } end
    if canSwitch(d) then
      local tap = d.kind == "tap"
      acts[1] = { "power", isOn(d) and (tap and "Shut" or "Turn off") or (tap and "Open" or "Turn on"), tip = "Shift-click: every " .. d.base:lower() .. " in this farm" }
    end
    if d.m.setSideMode then acts[#acts + 1] = { "sides", "Sides", tip = "Which sides push out loot and XP" } end
    if #blockOptions(d) > 0 then acts[#acts + 1] = { "set", "Settings" } end
  end
  P.acts = acts
  local show = {}
  for i, a in ipairs(acts) do show[i] = { text = a[2], tip = a.tip } end
  p:lines(l); p:acts(show)
  if P.view == "sides" then p:editor(nil)
  elseif P.opt then p:editor { hint = "Number", steps = true, tip = { "Plus and minus move it by 1.", "Or type a number and press OK." } }
  else p:editor { hint = "New name", tip = "Type a name for this block and press OK. Empty: back to normal." } end
end

local EMPTY = { [2] = "No spawners", [3] = "No mashers", [4] = "No hoppers", [5] = "No XP blocks" }
local function rowText(name, sel)
  local a, no = name:match("^(.-)( ?%d*)$")               -- keep the number when the name is cut
  local room = sel and 15 or 16
  if #a + #no > room then a = fit(a, (room - #no) * 6) end
  return a .. no
end
local HELP = "No Mob Grinding Utils blocks found. Put a wired modem on each spawner, masher, fan, hopper, tank and tap, right-click it so it lights red, and join it to this computer with networking cable."
local HELP2 = "Fans, mashers and taps only show up once the CC Machines add-on is on the server. If you have cabled them and see this, the server doesn't have it."
local function drawPane(P)
  local p, rows = P.pane, {}
  if P.tab == 1 then
    local ids = farmIds()
    if not selected(P) then P.sel, P.view, P.opt = ids[1], "info", nil end
    for _, id in ipairs(ids) do
      local t, c = farmState(id)
      for _, a in ipairs(alerts) do if a.farm == id and a.color == C.bad then c = C.bad end end
      rows[#rows + 1] = { key = id, text = rowText(farm(id).name, id == P.sel), color = c, tip = { farm(id).name, t } }
    end
    local none = #ids == 0
    for i, line in ipairs(P.help) do app:set("help" .. i, { visible = none }) end
    p:rows(rows, P.sel, "")
  else
    local list = {}
    for _, name in ipairs(ORDER) do local d = DEV[name]; if d.tab == P.tab then list[#list + 1] = d end end
    local at = {}
    for i, d in ipairs(list) do at[d] = i end
    table.sort(list, function(a, b)
      local x, y = tonumber(farmOf(a):match("%d+")) or 0, tonumber(farmOf(b):match("%d+")) or 0
      if x ~= y then return x < y end
      if RANK[a.kind] ~= RANK[b.kind] then return RANK[a.kind] < RANK[b.kind] end
      return at[a] < at[b]
    end)
    if not selected(P) then P.sel, P.view, P.opt = list[1] and list[1].name, "info", nil end
    for _, d in ipairs(list) do
      local t, c = stateOf(d)
      rows[#rows + 1] = { key = d.name, text = rowText(labelOf(d), d.name == P.sel), item = d.s and d.s.egg and d.s.egg.name or d.icon, color = c, tip = { labelOf(d), t, farm(farmOf(d)).name, d.name } }
    end
    p:rows(rows, P.sel, EMPTY[P.tab])
  end
  local x = selected(P)
  if not x then P.acts, P.opts = {}, nil; p:head("", ""); p:lines({}); p:acts({}); p:editor(nil)
  elseif P.tab == 1 then drawFarm(P, x) else drawBlock(P, x) end
end
local function prefill(P)
  local v = ""
  for _, o in ipairs(P.opts or {}) do if o.id and o.id == P.opt then v = o.value end end
  P.pane:value(v)
end

---------------------------------------------------------------- settings (tab 6)
local ABOUT = {
  "Blocks within 24 blocks of each other",
  "start out as one farm. To move one, open",
  "its Settings and click Farm.",
  "",
  "Start and Stop switch the spawners,",
  "mashers and fans together. Rules on a",
  "farm: fuel, stop if full, redstone.",
}
local function buildSettings()
  app:label("s_l1", 6, 5, 25, 130, "Chat alerts"); app:button("s_chat", 6, 137, 22, 114, 14, "", "Needs an Advanced Peripherals Chat Box on the cable")
  app:label("s_l2", 6, 5, 41, 130, "Show on the wall"); app:button("s_wall", 6, 137, 38, 114, 14, "", "Mirrors this menu on the Tom's Peripherals wall. Only one app can use a wall.")
  app:label("s_l3", 6, 5, 57, 130, "CC Machines add-on"); app:label("s_addon", 6, 137, 57, 114, "")
  for i, t in ipairs(ABOUT) do app:label("s_h" .. i, 6, 5, 76 + (i - 1) * 11, 246, "", C.dim); app:set("s_h" .. i, { text = fit(t, 246) }) end
end
local function drawSettings()
  app:set("s_chat", { text = not cfg.chat and "Off" or K.names("chat_box")[1] and "On" or "No Chat Box" })
  app:set("s_wall", { text = not app.wallOn and "Off" or peripheral.find("tm_gpu") and "On" or "No wall found" })
  app:set("s_addon", { text = addon and "Working" or addon == false and "Not on the server" or "No blocks yet", color = addon and C.good or addon == false and C.bad or C.dim,
    tooltip = addon == false and { "Goes in at the next server restart.", "Until then: fuel and tank levels only." } or NIL })
end

local function showTab(tab, fillBox)
  findAlerts()
  if PANES[tab] then drawPane(PANES[tab]); if fillBox then app:flush(); prefill(PANES[tab]) end
  elseif tab == 6 then drawSettings() end
end
local function live()
  local tabs = {}
  for _, t in pairs(app.tab) do tabs[t] = true end
  if not next(tabs) then tabs[1] = true end
  for t in pairs(tabs) do showTab(t) end
  if addon == false and not app.msgAt then app:set("msg", { text = "CC Machines add-on missing: levels only", color = C.warn }) end
end
local function poll()
  local all = {}
  for _, name in ipairs(ORDER) do all[#all + 1] = DEV[name] end
  read(all)
  if addon then assign() end
  rules()
  live()
end

---------------------------------------------------------------- clicks
local function submit(P, x, text)
  text = K.clean(tostring(text or "")):gsub("^%s+", ""):gsub("%s+$", "")
  for _, o in ipairs(P.opts or {}) do
    if o.id and o.id == P.opt then
      local n = tonumber(text)
      if not n or n ~= math.floor(n) then return say("Type a whole number, like 2 or -2", C.warn) end
      if try(o.set(n)) then read { x }; P.fresh = true end
      return
    end
  end
  if P.view == "sides" or P.tab == 1 and P.view == "set" then return end
  text = text:sub(1, 32)
  if P.tab == 1 then
    if text == "" or not cfg.farms[x] then return end
    cfg.farms[x].name = text
  else cfg.names[x.name] = text ~= "" and text or nil end
  save(); P.fresh = true
  say(text ~= "" and "Now called " .. text or "Back to its normal name")
end

local function farmClick(P, id, a, shift)
  local f = farm(id)
  if a == "start" then
    if isFull(id, f.full) then f.over = true end          -- the player wants it anyway: the rule waits until there was room once
    local ok, err = startFarm(id)
    say(ok and f.name .. " is running" .. (f.over and ", though it's full" or "") or err, ok and not f.over and C.good or ok and C.warn or C.bad)
  elseif a == "stop" then
    local ok, err = stopFarm(id, shift or f.clear ~= nil)
    say(ok and f.name .. (f.clear and " stops, mashers run on " .. secs(f.runon) or " stopped") or err, ok and C.good or C.bad)
  elseif a == "hold" then f.held = nil; save(); say(f.name .. " stays off")
  elseif a == "open" or a == "shut" then
    local n, bad = setTaps(members(id, "tap"), a == "open")
    say(bad or n .. (n == 1 and " tap" or " taps") .. (a == "open" and " open" or " shut") .. (a == "open" and (f.tap or 0) > 0 and ", shuts in " .. secs(f.tap) or ""), bad and C.bad or C.good)
  elseif a == "jellyon" or a == "jellyoff" then
    local n, bad = switch(members(id, "solid"), a == "jellyon")
    say(bad or n .. (n == 1 and " solidifier" or " solidifiers") .. (a == "jellyon" and " on" or " off"), bad and C.bad or C.good)
  end
end
local function blockClick(P, d, shift)
  local on = not isOn(d)
  local list = { d }
  if shift then list = members(farmOf(d), d.kind) end
  local n, bad
  if d.kind == "tap" then n, bad = setTaps(list, on) else n, bad = switch(list, on); save() end
  if d.kind == "spawner" then for _, x in ipairs(list) do x.moved = os.clock() end end
  sleep(0.3)
  read(list)
  local lost = 0
  for _, x in ipairs(list) do if not x.err and isOn(x) ~= on then lost = lost + 1 end end
  if bad then say(bad, C.bad)
  elseif lost > 0 then say(lost == 1 and labelOf(d) .. " switched back: redstone" or lost .. " switched back: redstone", C.bad)
  else say((shift and n .. " x " .. d.base or labelOf(d)) .. (d.kind == "tap" and (on and " open" or " shut") or on and " on" or " off")) end
end

local function paneClick(P, what, who, shift)
  local p, x = P.pane, selected(P)
  local row = tonumber(what:match("^row(%d)$"))
  if row then
    local r = p.list and p.list[(p.at - 1) * K.ROWS + row]
    if r then P.sel, P.view, P.opt = r.key, "info", nil; P.fresh = true end
  elseif what == "prev" then p.at = p.at - 1
  elseif what == "next" then p.at = p.at + 1
  elseif x then
    local opt, act = tonumber(what:match("^opt(%d)$")), tonumber(what:match("^act(%d)$"))
    if opt then
      local o = P.opts and P.opts[opt]
      if o and o.id then P.opt = o.id; P.fresh = true
      elseif o then
        o.click(shift)
        if P.opt then P.opt = nil; P.fresh = true end
        if P.tab ~= 1 then read { x } end
      end
    elseif act then
      local a = P.acts and P.acts[act] and P.acts[act][1]
      if a == "set" or a == "sides" then P.view, P.opt, P.fresh = a, nil, true
      elseif a == "back" then P.view, P.opt, P.fresh = "info", nil, true
      elseif a and P.tab == 1 then farmClick(P, x, a, shift)
      elseif a == "power" then blockClick(P, x, shift) end
    elseif what == "minus" or what == "plus" then
      for _, o in ipairs(P.opts or {}) do
        if o.id and o.id == P.opt and try(o.set(o.value + (what == "plus" and 1 or -1))) then read { x }; P.fresh = true end
      end
    elseif what == "ok" then submit(P, x, app:typed(who, p.id .. "edit")) end
  end
  local fresh = P.fresh
  P.fresh = nil
  showTab(P.tab, fresh)
end
local function onButton(id, who, shift)
  local P = PREFIX[id:sub(1, 2)]
  if P then return paneClick(P, id:sub(3), who, shift) end
  if id == "s_chat" then cfg.chat = not cfg.chat elseif id == "s_wall" then cfg.wall = not app.wallOn; app:setWall(cfg.wall) end
  save(); drawSettings()
end

local function ticks()
  local n = 0
  while true do
    sleep(1)
    n = n + 1
    if app.T then
      if n % (app:viewers() > 0 and 2 or 4) == 0 then app:push("main", "poll", poll) end
      if app.msgAt and os.clock() - app.msgAt > 10 then app.msgAt = nil; app:push("main", "msg", function() app:set("msg", { text = "", tooltip = NIL }); live() end) end
    end
    if n % 30 == 0 then app:push("main", "scan", function() if app.T and scan() then live() end end) end
  end
end

---------------------------------------------------------------- start
print("mobfarm " .. VERSION)
do
  local ok, why = app:connect()
  if not ok then error(why, 0) end
end
app:add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 26, color = 0x4A6FA5, tabs = {
  { item = "minecraft:zombie_spawn_egg", tooltip = "Farms" },
  { item = MOD .. "entity_spawner", tooltip = "Spawners" },
  { item = MOD .. "saw", tooltip = "Mashers and fans" },
  { item = MOD .. "absorption_hopper", tooltip = "Absorption hoppers" },
  { item = MOD .. "tank", tooltip = "XP: tanks, solidifiers and taps" },
  { item = "minecraft:comparator", tooltip = "Settings" } } }
app:label("count", nil, 178, 7, 74, "")
app:label("msg", nil, 5, 178, 246, "")
app.msgPx = 246
buildSettings()
for tab = 1, 5 do
  local id = "p" .. tab
  local P = { tab = tab, view = "info", pane = app:pane(id, tab) }
  PANES[tab], PREFIX[id] = P, P
end
do
  local t = K.wrap(HELP, 246)
  t[#t + 1] = ""
  for _, l in ipairs(K.wrap(HELP2, 246)) do t[#t + 1] = l end
  PANES[1].help = t
  for i, l in ipairs(t) do app:label("help" .. i, 1, 5, 26 + (i - 1) * 11, 246, l, C.warn).visible = false end
end
-- one app per wall: only take it unasked when this is the only Menu Terminal around
app.wallOn = cfg.wall
if app.wallOn == nil then app.wallOn = #K.names("menu_terminal") == 1 and peripheral.find("tm_gpu") ~= nil end
scan()
app:push("main", "poll", poll)

print("Ready on " .. app.TN .. ". Right-click it.")
print(#ORDER .. " Mob Grinding Utils blocks on the cable")
if addon == false then
  printError("The CC Machines add-on isn't on the server, so nothing can be switched.")
elseif addon == nil then print("Fans, mashers and taps only show up with the CC Machines add-on.") end
print(app.wallOn and "Wall mirror on" or "Wall mirror off (last tab turns it on)")

parallel.waitForAny(
  function() app:worker("main") end,
  function() app:events {
    tab = function(who, tab, opened) if opened and app:viewers() == 1 then app.msgAt = nil; app:set("msg", { text = "", tooltip = NIL }) end; showTab(tab, true) end,
    button = onButton,
    text = function(id, who, text) local P = PREFIX[id:sub(1, 2)]; local x = P and selected(P); if x and id:sub(3) == "edit" then submit(P, x, text); local f = P.fresh; P.fresh = nil; showTab(P.tab, f) end end,
    net = function() if app:connect() then scan(); live() end end } end,
  ticks, function() app:wall() end)

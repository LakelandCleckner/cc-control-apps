-- mi: watch and control Modern Industrialization from a Menu Terminal (cc_menus). Right-click the terminal to open it.
--   mi                    run it
--   mi menu_terminal_1    run it on that Menu Terminal (remembered)
--   mi startup            run it, and start it whenever this computer boots
-- Needs panelkit.lua and menuwall.lua next to it, and the cc_machines add-on on the server. Without the add-on it can only
-- look inside machines and move items. Also covers Extended Industrialization and Industrialization Overdrive.
local VERSION = "1.0.0"
local DIR = fs.getDir(shell.getRunningProgram())
local K = require("panelkit")
local C, NIL, fit, short = K.C, K.NIL, K.fit, K.short

local SAVE = fs.combine(DIR, "mi.sys")
local cfg = K.load(SAVE, {})
local DEF = { guard = true, stopAt = 90, resume = false, resumeAt = 60, hi = 95, lo = 50, chat = true }
for k, v in pairs(DEF) do if cfg[k] == nil then cfg[k] = v end end
for _, k in ipairs {
  "names",     -- peripheral name -> the player's own name for it
  "auto",      -- follows the battery rule
  "held",      -- turned off by the battery rule
  "trips",     -- reactor -> why auto-stop stopped it
  "collect",   -- machine -> collects by itself
  "keep",      -- machine -> list of { dev=, other=, dir=, name=, tank= } moved again every 5 seconds
  "stock",     -- machine -> { id=, item=, name=, n=, parts= } a recipe it runs until storage holds n
  "owner",     -- hatch -> the multiblock it belongs to, when the nearest one is wrong
} do cfg[k] = cfg[k] or {} end
local function save() K.save(SAVE, cfg) end

local arg1 = ...
if arg1 == "startup" then
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone. Add this line to it: shell.run(\"bg mi\")")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "mi") .. '")\n'); f.close()
    print("mi will start on boot")
  end
elseif arg1 then cfg.terminal = arg1; save() end

local app = K.new { id = "mi", title = "Modern Industrialization", width = 256, height = 192, terminal = cfg.terminal }
app.wallOn = false
local function say(t, c) app:say(t, c) end
local function pct(x) return math.floor((tonumber(x) or 0) * 100 + 0.5) .. "%" end
local function eu(x) return short(math.floor((tonumber(x) or 0) + 0.5)) end
local function rateText(r) return (r > 0 and "+" or "") .. eu(r) .. " EU/t" end

---------------------------------------------------------------- blocks on the cable
local DEV, ORDER = {}, {}         -- by peripheral name; sorted names
local MODS = { modern_industrialization = true, extended_industrialization = true, industrialization_overdrive = true }
local TAB = { machine = 2, multi = 3, power = 4, store = 5 }
local addon = false               -- is cc_machines on the server (some block answered to it)
local missing = false             -- there are machines here and it is not

-- blocks that have nothing to switch, so the button isn't offered (the add-on refuses them too)
local NOSWITCH = { "^bronze_boiler$", "^steel_boiler$", "solar_boiler$", "large_tank", "^bronze_water_pump", "^steel_water_pump", "^bronze_waste", "^steel_waste",
  "^steam_farmer", "chainer_relay", "hatch$", "chest$", "_tank$", "trash_can" }
-- multiblocks as they are called without the add-on, which can't be asked
local MULTI = { "blast_furnace", "coke_oven", "quarry", "drilling_rig", "vacuum_freezer", "distillation_tower", "implosion", "heat_exchanger", "pressurizer",
  "^large_", "_large_", "fusion_reactor", "plasma_turbine", "nuclear_reactor", "farmer", "processing_array", "pyrolyse", "tesla_tower", "beacon", "oven" }
local function any(s, list) for _, p in ipairs(list) do if s:find(p) then return true end end return false end

local function nice(path)
  return (K.words(path):gsub("^(%u)v ", "%1V "):gsub(" (%u)v ", " %1V "):gsub("^Me ", "ME "):gsub("^Superconductor ", "SV "):gsub("^Highly Advanced", "Highly Adv."):gsub("^(%u%u) (%u%u) ", "%1 to %2 "))
end
local function call(name, fn, ...)
  local r = table.pack(pcall(peripheral.call, type(name) == "table" and name.name or name, fn, ...))
  if not r[1] then return nil, K.err(r[2]) end
  if type(r[2]) == "table" and r[2].ok == false then return nil, r[2].error end
  if r[2] == nil then return true end
  return r[2]
end
local function each(list, fn)
  local jobs = {}
  for _, d in ipairs(list) do jobs[#jobs + 1] = function() fn(d) end end
  K.together(jobs)
end

local function classify(d)
  local p, s = d.path, d.s or {}
  local function is(kind, tab, rank) d.kind, d.tab, d.rank = kind, TAB[tab], rank end
  if p == "nuclear_reactor" then is("reactor", "multi", 1)
  elseif p:find("hatch$") then is("hatch", "store", p:find("nuclear") and 1 or 2)
  elseif s.formed ~= nil or d.basic and any(p, MULTI) then is("multi", "multi", 2)
  elseif p:find("chest$") or p:find("tank$") or p:find("barrel$") or p:find("trash_can") then is("store", "store", 3)
  elseif p:find("storage_unit$") then is("battery", "power", 1)
  elseif p:find("turbine$") or p:find("generator$") or p:find("solar_panel$") then is("gen", "power", 2)
  elseif p:find("boiler$") then is("boiler", "power", 3)
  elseif p:find("transformer$") or p:find("tesla") then is("wire", "power", 4)
  else is("machine", "machine", 2) end
  d.steam = p:find("^bronze_") ~= nil or p:find("^steel_") ~= nil or p:find("steam_") ~= nil and p:find("turbine") == nil
  d.gen = d.kind == "gen" or d.kind == "reactor" or d.kind == "multi" and (any(p, { "turbine$", "generator$", "boiler$" }))
  d.noSwitch = d.basic or any(p, NOSWITCH)
end

local function labelOf(d) return cfg.names[d.name] or d.label end

-- Finds everything on the cable. Returns true if something changed.
local function scan()
  local seen, changed, new = {}, false, {}
  for _, name in ipairs(peripheral.getNames()) do
    local id = peripheral.getType(name)
    local ns, path = tostring(id):match("^([^:]+):(.+)$")
    local api = id and peripheral.hasType(name, "mi_machine") or false
    if id and (api or ns and MODS[ns] and (peripheral.hasType(name, "inventory") or peripheral.hasType(name, "fluid_storage"))) then
      seen[name] = true
      local d = DEV[name]
      if not d or d.type ~= id or d.basic == api then
        d = { name = name, type = id, icon = id, path = path or id, basic = not api, items = peripheral.hasType(name, "inventory"), fluids = peripheral.hasType(name, "fluid_storage") }
        DEV[name] = d
        new[#new + 1] = d
        changed = true
      end
    end
  end
  for name in pairs(DEV) do if not seen[name] then DEV[name] = nil; changed = true end end
  if not changed then return false end
  each(new, function(d)
    if not d.basic then local s = call(d, "getStatus"); d.s = type(s) == "table" and s or nil end
    classify(d)
  end)
  ORDER, addon, missing = {}, false, false
  for name, d in pairs(DEV) do
    ORDER[#ORDER + 1] = name
    if not d.basic then addon = true end
  end
  for _, d in pairs(DEV) do if d.basic and d.kind ~= "store" and not addon then missing = true end end
  table.sort(ORDER, function(a, b)
    local na, nb = tonumber(a:match("_(%d+)$")) or 0, tonumber(b:match("_(%d+)$")) or 0
    if na ~= nb then return na < nb end
    return a < b
  end)
  local count, total = {}, {}
  for _, d in pairs(DEV) do d.base = nice(d.path); total[d.base] = (total[d.base] or 0) + 1 end
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    count[d.base] = (count[d.base] or 0) + 1
    d.label = d.base .. (total[d.base] > 1 and (" " .. count[d.base]) or "")
  end
  return true
end

-- The add-on doesn't say which hatch is part of which multiblock, so: the nearest one, or the one the player picked.
local REACH = 24
local function ownerOf(h)
  local own = cfg.owner[h.name]
  if own and DEV[own] then return DEV[own] end
  local p = h.s and h.s.pos
  if not p then return nil end
  local nuclear, best, bestAt = h.path:find("^nuclear") ~= nil, nil, REACH * REACH
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    local q = d.s and d.s.pos
    if q and (d.kind == "reactor" and nuclear or d.kind == "multi" and not nuclear) then
      local r = (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2
      if r < bestAt then best, bestAt = d, r end
    end
  end
  return best
end
-- where things go in or come out: the machine itself, or the hatches of a multiblock. what = "item"/"fluid", dir = "input"/"output"
local function hasHatches(d) return d.kind == "multi" or d.kind == "reactor" end
local function doors(d, what, dir)
  if not hasHatches(d) then return (what == "item" and d.items or what == "fluid" and d.fluids) and { d } or {} end
  local out = {}
  for _, name in ipairs(ORDER) do
    local h = DEV[name]
    if h.kind == "hatch" and (what == "item" and h.items or what == "fluid" and h.fluids) and not h.path:find("^me_")
      and (h.path:find("^nuclear") or not dir or h.path:find(dir)) and ownerOf(h) == d then out[#out + 1] = h end
  end
  return out
end

---------------------------------------------------------------- reading
local function slotsOf(d)
  if not d.basic then
    local s, err = call(d, "getSlots")
    if type(s) ~= "table" then return { items = {}, fluids = {} }, err end
    return s
  end
  -- without the add-on: the plain inventory and tank functions, which don't tell inputs from outputs
  local out = { items = {}, fluids = {} }
  K.together {
    function() if d.items then
      local n, l = call(d, "size"), call(d, "list")
      for i = 1, tonumber(n) or 0 do
        local it = type(l) == "table" and l[i]
        out.items[i] = { amount = it and it.count or 0, kind = "?", item = it and { name = it.name, count = it.count } or nil }
      end
    end end,
    function() if d.fluids then
      local l = call(d, "tanks")
      for i, t in pairs(type(l) == "table" and l or {}) do if type(t) == "table" then out.fluids[#out.fluids + 1] = { amount = t.amount or 0, kind = "?", fluid = t.name, tank = i } end end
    end end }
  return out
end
-- status of many blocks side by side; storage units also get their change per tick
local function quick(list)
  each(list, function(d)
    if d.basic then if d.tab == TAB.store then d.slots = slotsOf(d) end; d.seen = true; return end
    local s = call(d, "getStatus")
    d.s = type(s) == "table" and s or nil
    d.seen = true
    if d.tab == TAB.store then d.slots = slotsOf(d) end
    if d.kind == "battery" and d.s and d.s.energy then
      local now, e = os.clock(), d.s.energy.stored
      if d.e0 and now - d.t0 >= 1 then
        local r = (e - d.e0) / ((now - d.t0) * 20)
        d.rate = d.rate and now - d.t0 < 10 and (d.rate + r) / 2 or r
        if math.abs(d.rate) < 0.5 then d.rate = 0 end
        d.e0, d.t0 = e, now
      elseif not d.e0 then d.e0, d.t0 = e, now end
    end
  end)
end

local function inside(sl)         -- one line about the contents
  local best
  for _, x in ipairs(sl and sl.items or {}) do if x.amount > 0 and (not best or best.kind == "input" and x.kind == "output") then best = { kind = x.kind, text = short(x.amount) .. " " .. K.pretty(x.item.name) } end end
  for _, x in ipairs(sl and sl.fluids or {}) do if x.amount > 0 and not best then best = { text = short(x.amount) .. " " .. K.pretty(x.fluid) } end end
  return best and best.text
end
-- short state of a block: text, colour, is it running
local function stateOf(d)
  local s, k = d.s, d.kind
  if not d.seen then return "...", C.dim, false end
  if d.basic then
    if d.tab == TAB.store then return inside(d.slots) or "Empty", C.text, false end
    return "Needs the add-on", C.warn, false
  end
  if not s then return "No answer", C.bad, false end
  if s.formed == false then return "Not built right", C.warn, false end
  if s.enabled == false then
    if cfg.trips[d.name] then return "Auto-stop: " .. cfg.trips[d.name], C.bad, false end
    if cfg.held[d.name] then return "Off, battery full", C.warn, false end
    return "Off", C.dim, false
  end
  local e = s.energy
  if k == "reactor" then
    local hot = d.hot and d.hot * 100 or 0
    if s.active then return "Running " .. (d.r and eu(d.r.euPerTick) .. " EU/t" or ""), hot >= cfg.stopAt and C.bad or C.good, true end
    return "No reaction", C.dim, false
  elseif k == "battery" then
    local r = d.rate or 0
    return (e and e.capacity > 0 and pct(e.stored / e.capacity) or "?") .. (r ~= 0 and (" " .. (r > 0 and "+" or "") .. eu(r) .. "/t") or ""), r < 0 and C.warn or C.good, true
  elseif k == "hatch" or k == "store" then
    if e then return pct(e.capacity > 0 and e.stored / e.capacity or 0) .. " power", C.text, true end
    return inside(d.slots) or "Empty", C.text, false
  elseif k == "wire" then
    return e and pct(e.capacity > 0 and e.stored / e.capacity or 0) or s.active and "Running" or "On", C.text, true
  end
  if s.recipeType then
    if s.active then return "Working " .. pct(s.progress), C.good, true end
    if s.conflictingRecipes then return "Two recipes fit", C.warn, false end
    if (s.progress or 0) > 0 then return d.steam and "Waits for steam" or "Waits for power", C.bad, false end
    if e and e.stored == 0 then return "No power", C.bad, false end
    return "Idle", C.dim, false
  end
  if s.active then
    if s.temperature then return eu(s.temperature.current) .. " C", C.good, true end
    return "Running", C.good, true
  end
  if d.gen and e and e.capacity > 0 and e.stored >= e.capacity then return "Full, not used", C.dim, false end
  if s.temperature and s.temperature.current > 30 then return "Cooling " .. eu(s.temperature.current) .. " C", C.warn, false end
  if s.active == nil then return "On", C.text, true end
  return "Idle", C.dim, false
end

---------------------------------------------------------------- on and off
local function isOn(d) return not (d.s and d.s.enabled == false) end
local function canPower(d) return not d.basic and not d.noSwitch and d.s ~= nil end
local function power(d, on)
  local ok, err = call(d, "setEnabled", on)
  if not ok then
    if tostring(err):find("can't be switched off") then d.noSwitch = true; err = "This block has nothing to turn off" end
    return false, err
  end
  if d.s then d.s.enabled = on; if not on then d.s.active = d.s.active ~= nil and false or nil end end
  if on then cfg.trips[d.name] = nil end
  return true
end
local function powerMany(list, on)
  local n, bad = 0, nil
  each(list, function(d) local ok, e = power(d, on); if ok then n = n + 1; cfg.held[d.name] = nil else bad = labelOf(d) .. ": " .. tostring(e) end end)
  save()
  return n, bad
end

---------------------------------------------------------------- storage (RS or AE2) and moving things
local function canDirect() return app.T ~= nil and app.T.moveFluid ~= nil end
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
local function isStorage(name) return peripheral.hasType(name, "rs_bridge") or peripheral.hasType(name, "me_bridge") or false end
local ERR = { NOT_CONNECTED = "The bridge isn't connected to its network", INVENTORY_NOT_FOUND = "The bridge can't reach the terminal. Is it on the cable?" }
local function bridge(fn, ...)
  local list, at = storages()
  if not list[at] then return nil, "No RS or ME Bridge on the cable" end
  local ok, r, err = pcall(peripheral.call, list[at].name, fn, ...)
  if not ok then return nil, K.err(r) end
  if r == nil or err ~= nil then return nil, ERR[tostring(err)] or tostring(err or "The bridge didn't answer") end
  return r
end
local function moveErr(d, err)
  err = tostring(err)
  if err:find("holds no") or err:find("No such method") or err:find("not an inventory") then
    return d.path:find("^nuclear") and "Put its modem on top of the hatch, nothing else reaches it" or labelOf(d) .. " can't be reached"
  end
  if err:find("does not exist") then return "Put the Menu Terminal on the cable with a wired modem" end
  return err
end
-- What storage holds, by item id. Asked again after `age` seconds.
local STOCK, stockAt, stockErr
local function stock(age)
  if STOCK and os.clock() - stockAt < (age or 20) then return STOCK end
  local l, err = bridge("getItems", {})
  STOCK, stockAt, stockErr = l and {} or nil, os.clock(), err
  for _, it in pairs(l or {}) do if type(it) == "table" and it.name then STOCK[it.name] = (STOCK[it.name] or 0) + (tonumber(it.count) or 0) end end
  return STOCK
end

-- Items go through the terminal's own 27 slots: storage -> terminal -> machine. That works on every side the modem is on.
-- Only when the terminal touches the computer (so machines can't see it) the terminal moves them itself.
local function giveBack() return bridge("importItem", app.TN, {}) end
local function fill(list, item, n)
  local left, err = n, nil
  if K.isSide(app.TN) then
    if not canDirect() then return 0, "Put the Menu Terminal on the cable with a wired modem" end
    local st, at = storages()
    for _, t in ipairs(list) do
      if left <= 0 then break end
      local ok, got = pcall(app.T.moveItems, st[at].name, t.name, { name = item.name, nbtHash = item.nbtHash, count = left })
      if ok then left = left - got else err = moveErr(t, K.err(got)) end
    end
    return n - left, err
  end
  while left > 0 do
    local got, e = bridge("exportItem", app.TN, { name = item.name, nbtHash = item.nbtHash or "", count = math.min(left, 27 * 64) })
    if not got then return n - left, e end
    if got == 0 then break end
    local moved = 0
    for slot, it in pairs(app.T.list()) do
      local have = it.count
      for _, t in ipairs(list) do
        if have <= 0 then break end
        local k, e2 = call(t, "pullItems", app.TN, slot)
        if tonumber(k) then have, moved = have - k, moved + k else err = moveErr(t, e2) end
      end
    end
    left = left - moved
    if next(app.T.list()) then giveBack() end
    if moved < got then break end
  end
  return n - left, err
end
-- storage -> machine. Returns how many arrived, or nil and why.
local function send(d, item, n)
  local list, st = doors(d, "item", "input"), storages()
  if #st == 0 then return nil, "No RS or ME Bridge on the cable" end
  if #list == 0 then return nil, hasHatches(d) and "No item input hatch of it is on the cable" or labelOf(d) .. " takes no items" end
  local got, err = fill(list, item, n)
  STOCK = nil
  if got == 0 then return nil, err or (labelOf(d) .. " is full or doesn't take that") end
  return got
end
-- machine -> storage. Returns how many, or nil and why.
local function collect(d)
  local list, st, at = doors(d, "item", "output"), storages()
  if #st == 0 then return nil, "No RS or ME Bridge on the cable" end
  if #list == 0 then return nil, hasHatches(d) and "No item output hatch of it is on the cable" or labelOf(d) .. " holds no items" end
  local n, err = 0, nil
  for _, t in ipairs(list) do
    if K.isSide(app.TN) then
      if not canDirect() then return nil, "Put the Menu Terminal on the cable with a wired modem" end
      local ok, got = pcall(app.T.moveItems, t.name, st[at].name, {})
      if ok then n = n + got else err = moveErr(t, K.err(got)) end
    else
      local moved = 0
      for i, x in ipairs(slotsOf(t).items) do
        if x.amount > 0 and x.kind ~= "input" then
          local k, e = call(t, "pushItems", app.TN, i)
          if tonumber(k) then moved = moved + k else err = moveErr(t, e) end
        end
      end
      if moved > 0 then
        n = n + moved
        local _, e = giveBack()
        if e then return nil, e end
        if next(app.T.list()) then return nil, "Storage is full, the rest waits in the terminal" end
      end
    end
  end
  if n > 0 then STOCK = nil end
  if n == 0 and err then return nil, err end
  return n
end

-- fluids. dev = the block that holds the tank, other = a storage bridge or another tank
local function moveFluid(m)
  local d, storage = DEV[m.dev], isStorage(m.other)
  if not d then return nil, "It's gone" end
  local fillIt = m.dir == "fill"
  if storage then
    if not canDirect() then return nil, "Storage fluids need cc_menus 1.3.0. A tank on the cable works." end
    local ok, n = pcall(app.T.moveFluid, fillIt and m.other or m.dev, fillIt and m.dev or m.other, { name = m.name, amount = m.amount })
    if ok then return n end
    return nil, moveErr(d, K.err(n))
  end
  local n, err = call(d, fillIt and "pullFluid" or "pushFluid", m.other, m.amount, m.name)
  if tonumber(n) then return n end
  return nil, moveErr(d, err)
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
local function findFluid(from, words)
  local best, exact
  local function try(id)
    local n = K.pretty(id):lower()
    if id == words or n == words then exact = id elseif not best and (n:find(words, 1, true) or id:find(words, 1, true)) then best = id end
  end
  local l = call(from, isStorage(from) and "getFluids" or "tanks")
  for _, x in pairs(type(l) == "table" and l or {}) do if type(x) == "table" and x.name then try(x.name) end end
  return exact or best
end
local function keptAt(d, t, dir)
  for i, m in ipairs(cfg.keep[d.name] or {}) do if m.dev == t.dev and m.tank == t.tank and m.dir == dir then return i end end
end
local function keepMoving()
  for name, list in pairs(cfg.keep) do if DEV[name] then for _, m in ipairs(list) do moveFluid(m) end end end
end

---------------------------------------------------------------- recipes
local RECIPE = {}                 -- id -> what it makes, for the machine panel
local function shares(x) local c = tonumber(x.chance); return c and c < 1 and c > 0 and (" " .. pct(c)) or "" end
local function outName(r)
  local o = r.outputs[1]
  if not o then return K.pretty(r.id:match("[^/]+$") or r.id), nil end
  return K.pretty(o.item or o.fluid), o.item or o.fluid .. "_bucket"
end
local function learn(r) local n, icon = outName(r); RECIPE[r.id] = { name = n, icon = icon }; return r end
local function recipesOf(d, text)
  local r, err = call(d, "getRecipes", text ~= "" and text or nil)
  if type(r) ~= "table" then return {}, 0, err end
  for _, x in ipairs(r.recipes) do learn(x) end
  return r.recipes, r.total
end
local function recipeName(d, id)
  if not RECIPE[id] then
    RECIPE[id] = { name = K.pretty(id:match("[^/]+$") or id) }
    recipesOf(d, id)
  end
  return RECIPE[id].name
end
-- the ingredients of n crafts as { {id=, n=, have=, fluid=} }. Of several items that fit, the one storage has most of.
local function parts(r, n, have)
  local out = {}
  for _, i in ipairs(r.inputs) do
    local ids, best = i.items or i.fluids or {}, nil
    for _, id in ipairs(ids) do if not best or have and (have[id] or 0) > (have[best] or 0) then best = id end end
    local once = i.chance == 0                                       -- molds and the like are not used up
    if best then out[#out + 1] = { id = best, n = (i.count or i.amount or 1) * (once and 1 or n), fluid = i.fluids ~= nil, once = once, many = #ids > 1, have = have and not i.fluids and (have[best] or 0) or nil, chance = i.chance } end
  end
  return out
end
-- puts the ingredients in. Returns true, or nil and what is missing.
local function feed(d, r, n)
  local have = stock(20)
  if not have then return nil, stockErr end
  local bad, sent = {}, false
  local held = {}
  for _, t in ipairs(doors(d, "item", "input")) do for _, x in ipairs(slotsOf(t).items) do if x.amount > 0 and x.item then held[x.item.name] = (held[x.item.name] or 0) + x.amount end end end
  local list = parts(r, n, have)
  for _, p in ipairs(list) do
    if not p.fluid and not (p.once and (held[p.id] or 0) >= p.n) and p.have < p.n then return nil, "Storage has " .. short(p.have) .. " of " .. short(p.n) .. " " .. K.pretty(p.id) end
  end
  for _, p in ipairs(list) do
    if p.fluid then
      local left, err = p.n, "no fluid input hatch"
      local st, at = storages()
      for _, t in ipairs(doors(d, "fluid", "input")) do
        if left > 0 then
          local got, e = moveFluid { dev = t.name, other = st[at].name, dir = "fill", name = p.id, amount = left }
          if got then left, err = left - got, "not enough, or no room" else err = canDirect() and e or "fluids need a tank or cc_menus 1.3.0" end
        end
      end
      if left < p.n then sent = true end
      if left > 0 then bad[#bad + 1] = K.pretty(p.id) .. ": " .. tostring(err) end
    elseif not (p.once and (held[p.id] or 0) >= p.n) then
      local got, err = send(d, { name = p.id }, p.n)
      if got then sent = true end
      if (got or 0) < p.n then bad[#bad + 1] = got and (short(got) .. " of " .. short(p.n) .. " " .. K.pretty(p.id) .. " fit") or err end
    end
  end
  if #bad > 0 then return nil, bad[1], sent end
  return true
end
-- "keep N in stock": every 10 seconds, when storage is short and the machine has nothing waiting
local function keepStock()
  if not next(cfg.stock) then return end
  for name, k in pairs(cfg.stock) do
    local d = DEV[name]
    if d and not d.basic and isOn(d) then
      local have = stock(9)
      if not have then return end
      collect(d)
      have = stock(9) or have
      if (have[k.item] or 0) < k.n then
        local waiting = false
        for _, t in ipairs(doors(d, "item", "input")) do for _, x in ipairs(slotsOf(t).items) do if x.kind == "input" and x.amount > 0 then for _, i in ipairs(k.inputs) do if i.chance ~= 0 then for _, id in ipairs(i.items or {}) do if x.item and x.item.name == id then waiting = true end end end end end end end
        if not waiting then
          local short_ = k.n - (have[k.item] or 0)
          local ok, err = feed(d, k, math.max(1, math.min(8, math.ceil(short_ / k.makes))))
          k.why = not ok and err or nil
        else k.why = nil end
      else k.why = nil end
    end
  end
end

---------------------------------------------------------------- the nuclear reactor
-- Above these temperatures a part is destroyed (Modern Industrialization 2.5.14, degrees C)
local LIMIT = { small_heat_exchanger = 2500, large_heat_exchanger = 1800, cadmium_control_rod = 1900, carbon_large_plate = 2500, invar_large_plate = 3200 }
for m, t in pairs { uranium = 3175, le_uranium = 3100, he_uranium = 2925, le_mox = 3075, he_mox = 2825 } do for _, s in ipairs { "", "_double", "_quad" } do LIMIT[m .. "_fuel_rod" .. s] = t end end
local function limitOf(t) return t.content and not t.fluid and t.amount ~= 0 and LIMIT[t.content:gsub("^.*:", "")] or nil end
local function readReactor(d)
  local r = call(d, "getReactor")
  d.r = type(r) == "table" and r.formed and r or nil
  d.hot, d.hotTile = 0, nil
  for _, t in ipairs(d.r and d.r.tiles or {}) do
    local max = limitOf(t)
    if max and t.temperature / max >= d.hot then d.hot, d.hotTile = t.temperature / max, t end
  end
  return d.r
end
local function heatColor(f) return f >= 0.9 and 0xCC4C4C or f >= 0.7 and 0xD9902F or f >= 0.4 and 0xB8A03A or f > 0.05 and 0x57A64E or 0x4A6FA5 end

-- the core seen from above, one coloured square per hatch
local CORE, SIZE = 11, 100
local function buildCore()
  for i = 1, CORE * CORE do app:add { type = "rect", id = "core" .. i, page = TAB.multi, x = 131, y = 43, w = 9, h = 9, color = C.dim, visible = false } end
end
local function drawCore(d)
  local r = d and d.r
  local n = r and math.max(r.width, r.height) or 0
  local cell, at = n > 0 and math.floor(SIZE / n) or 0, {}
  for _, t in ipairs(r and r.tiles or {}) do at[(t.y - 1) * n + t.x] = t end
  for i = 1, CORE * CORE do
    local t = at[i]
    if not t then app:set("core" .. i, { visible = false })
    else
      local max = limitOf(t)
      local f = max and t.temperature / max or t.temperature / 3250
      local what = t.content and K.pretty(t.content) or "Empty"
      app:set("core" .. i, { visible = true, x = 131 + math.floor((120 - n * cell) / 2) + (n - t.x) * cell, y = 43 + (n - t.y) * cell, w = cell - 1, h = cell - 1,
        color = not t.content and 0x3A3D44 or t.fluid and f < 0.4 and 0x2F6FB0 or heatColor(f),
        tooltip = { what .. (t.fluid and t.content and (", " .. short(t.amount) .. " mB") or ""), math.floor(t.temperature) .. " C" .. (max and (" of " .. max) or ""),
          t.content and ("Neutrons " .. short(math.floor(((t.neutronsFast or 0) + (t.neutronsThermal or 0)) * 10) / 10) .. " per tick") or nil,
          (t.euPerTick or 0) > 0 and (eu(t.euPerTick) .. " EU/t of heat") or nil } })
    end
  end
end

---------------------------------------------------------------- the details panel
local PANES = {}                  -- by tab: { pane, sel=, view="info"|"set"|"slots"|"items"|"tanks"|"recipe"|"core", from=, ... }
local redraw

local FC = { input = 0x3366CC, output = 0x2F8F6B, internal = 0x8A5AA8, ["?"] = 0x3E7BD6 }
local function lockName(x) return type(x) == "table" and (x.name or x[1]) or x end
local function slotLines(sl, l, max)
  for _, f in ipairs(sl.fluids) do
    if #l >= max then return end
    local name = f.fluid or lockName(f.lockedTo)
    if name or f.amount > 0 then
      l[#l + 1] = { bar = (f.capacity or 0) > 0 and f.amount / f.capacity or (f.amount > 0 and 1 or 0), color = FC[f.kind] or FC["?"],
        text = f.amount > 0 and (short(f.amount) .. " " .. K.pretty(name)) or "No " .. K.pretty(name),
        tip = { K.pretty(name), short(f.amount) .. (f.capacity and (" of " .. short(f.capacity)) or "") .. " mB", f.kind ~= "?" and f.kind or nil } }
    end
  end
  for _, kind in ipairs { "input", "output", "internal", "?" } do
    for _, x in ipairs(sl.items) do
      if #l >= max then return end
      if x.kind == kind and x.amount > 0 and x.item then l[#l + 1] = { text = (kind == "input" and "In: " or kind == "output" and "Out: " or "") .. short(x.amount) .. " " .. K.pretty(x.item.name), color = kind == "output" and C.good or C.text } end
    end
  end
end

local function reactorLines(d, l)
  local r = readReactor(d)
  if not r then
    for _, t in ipairs(K.wrap(d.s and d.s.formed == false and "The structure isn't complete, or a chunk of it isn't loaded." or "The reactor doesn't answer.", 120, 5)) do l[#l + 1] = { text = t, color = C.dim } end
    return
  end
  local rods, water, dry = 0, 0, 0
  for _, t in ipairs(r.tiles) do
    if t.fluid then water = water + 1; if (t.amount or 0) < 1000 then dry = dry + 1 end
    elseif t.content and t.content:find("fuel_rod") and not t.content:find("depleted") then rods = rods + 1 end
  end
  local h = d.hotTile
  if h then l[#l + 1] = { bar = d.hot, text = math.floor(h.temperature) .. " of " .. limitOf(h) .. " C", color = heatColor(d.hot),
    tip = { "Closest to its limit: " .. K.pretty(h.content), "Above the limit the part is destroyed.", cfg.guard and ("Auto-stop at " .. cfg.stopAt .. "% of the limit") or "Auto-stop is OFF" } }
  else l[#l + 1] = { text = "Hottest " .. math.floor(r.hottest or 0) .. " C" } end
  l[#l + 1] = { text = "Makes " .. eu(r.euPerTick) .. " EU/t", color = C.good, tip = "Energy in the steam it makes, not after the turbines" }
  local fuel = tonumber(r.fuelEuPerTick) or 0
  if fuel > 0 then l[#l + 1] = { text = "Efficiency " .. pct((r.euPerTick or 0) / fuel), tip = "Energy made for the fuel used" } end
  l[#l + 1] = { text = rods .. (rods == 1 and " fuel rod" or " fuel rods"), color = rods == 0 and C.warn or C.text }
  if water > 0 then l[#l + 1] = { text = water - dry .. "/" .. water .. " with coolant", color = dry > 0 and C.warn or C.text, tip = { "Fluid hatches holding at least 1000 mB.", "The core map shows which are dry." } } end
  l[#l + 1] = { text = "Size " .. r.width .. "x" .. r.height, color = C.dim }
end

local function infoOf(d)
  local l, s = {}, d.s or {}
  if d.kind == "reactor" and not d.basic then reactorLines(d, l); return l end
  if d.basic then
    if missing and d.kind ~= "store" then
      l[1] = { text = "Add-on missing", color = C.warn, tip = { "The cc_machines add-on isn't on the server.", "Without it this app can look inside and move items,", "but not switch, lock or set anything." } }
    end
    slotLines(slotsOf(d), l, K.LINES)
    return l
  end
  if s.formed == false then
    for _, t in ipairs(K.wrap("The structure isn't complete, or a chunk of it isn't loaded. Settings picks its size.", 120, 6)) do l[#l + 1] = { text = t, color = C.dim } end
    return l
  end
  if s.recipe then
    local n = recipeName(d, s.recipe)
    l[#l + 1] = { bar = s.progress or 0, text = pct(s.progress) .. " " .. n, color = 0x57A64E, tip = { "Making " .. n, s.recipe } }
  end
  if s.energy and s.energy.capacity > 0 then
    l[#l + 1] = { bar = s.energy.stored / s.energy.capacity, text = eu(s.energy.stored) .. " EU", color = 0x3E7BD6, tip = { eu(s.energy.stored) .. " of " .. eu(s.energy.capacity) .. " EU", s.tier and s.tier:upper() or nil } }
  end
  if d.kind == "battery" then
    local r, e = d.rate or 0, s.energy
    l[#l + 1] = { text = r == 0 and "Steady" or rateText(r), color = r < 0 and C.warn or C.good, tip = "How fast it fills or drains right now" }
    if e and r ~= 0 then l[#l + 1] = { text = (r > 0 and "Full in " or "Empty in ") .. K.time((r > 0 and e.capacity - e.stored or e.stored) / math.abs(r) / 20), color = r > 0 and C.good or C.warn } end
    if not isOn(d) then l[#l + 1] = { text = "Gives no power", color = C.warn } end
  end
  if s.temperature then
    local f = s.temperature.max > 0 and s.temperature.current / s.temperature.max or 0
    l[#l + 1] = { bar = f, text = math.floor(s.temperature.current) .. " C", color = f > 0.5 and 0x57A64E or 0xD9902F, tip = { "Heat, up to " .. math.floor(s.temperature.max) .. " C.", "A boiler makes more steam the hotter it is." } }
  end
  if s.fuel then l[#l + 1] = { bar = s.fuel.remaining or 0, text = s.fuel.burning and "Burning" or "No fuel", color = 0xD9902F, tip = s.fuel.maxEuPerTick and "Burns up to " .. eu(s.fuel.maxEuPerTick) .. " EU/t" or nil } end
  if s.euPerTick then
    local e = s.efficiency or {}
    l[#l + 1] = { text = "Uses " .. eu(s.euPerTick) .. " EU/t", tip = { "Most it can use: " .. eu(s.maxEuPerTick) .. " EU/t", (e.max or 0) > 0 and ("Overclock " .. e.ticks .. " of " .. e.max .. ". It builds up while it keeps working.") or nil,
      (s.upgradeEuPerTick or 0) > 0 and ("Upgrades add " .. eu(s.upgradeEuPerTick) .. " EU/t") or nil } }
  elseif s.recipeType and #l < 2 then l[#l + 1] = { text = "Up to " .. eu(s.maxEuPerTick) .. " EU/t", color = C.dim } end
  if s.conflictingRecipes then l[#l + 1] = { text = "Two recipes fit", color = C.warn, tip = { "What's inside fits several recipes, so it may pick the wrong one.", "Lock one under Recipes." } } end
  local k = cfg.stock[d.name]
  if k then l[#l + 1] = { text = "Keeps " .. short(k.n) .. " " .. K.pretty(k.item), color = k.why and C.warn or C.blue, tip = { "Makes " .. K.pretty(k.item) .. " until storage has " .. k.n, k.why } } end
  if hasHatches(d) then
    local all = { items = {}, fluids = {} }
    local list, seen = {}, {}
    for _, w in ipairs { "item", "fluid" } do for _, h in ipairs(doors(d, w)) do if not seen[h.name] then seen[h.name] = true; list[#list + 1] = h end end end
    each(list, function(h) h.slots = slotsOf(h) end)
    for _, h in ipairs(list) do for _, w in ipairs { "items", "fluids" } do for _, x in ipairs(h.slots[w]) do table.insert(all[w], x) end end end
    slotLines(all, l, K.LINES)
    if #list == 0 and #l < K.LINES then l[#l + 1] = { text = "No hatches on cable", color = C.dim, tip = { "Put a wired modem on its hatches too,", "then this app can fill and empty them." } } end
  else slotLines(slotsOf(d), l, K.LINES) end
  if d.kind == "hatch" and #l < K.LINES then
    local o = ownerOf(d)
    l[#l + 1] = { text = o and ("Of " .. labelOf(o)) or "No multiblock near", color = C.dim, tip = "The nearest multiblock on the cable. Settings changes it." }
  end
  return l
end

local function selected(P)
  local d = P.sel and DEV[P.sel]
  if d and d.tab == P.tab then return d end
end

-- settings: { text=, tip=, off=, click=function(back) -> ok, err, message }
local FACES = { "north", "east", "south", "west", "up", "down" }
local function step(list, now, back)
  local at = back and 1 or 0
  for i, v in ipairs(list) do if v == now then at = i end end
  return list[(at - 1 + (back and -1 or 1)) % #list + 1]
end
local sure
local function optionsOf(d)
  local out = {}
  local o, shapes = {}, {}
  if not d.basic then
    K.together { function() local r = call(d, "getOutput"); o = type(r) == "table" and r or {} end,
      function() if d.s and d.s.formed ~= nil then local r = call(d, "getShapes"); shapes = type(r) == "table" and r or {} end end }
  end
  if o.side then out[#out + 1] = { text = "Output: " .. o.side, tip = { "The side it pushes results out of.", "Its front faces " .. tostring(o.facing or "?") }, click = function(back) return call(d, "setOutput", { side = step(FACES, o.side, back) }) end } end
  if o.autoItems ~= nil then out[#out + 1] = { text = "Push items: " .. (o.autoItems and "on" or "off"), tip = "Pushes finished items out of the output side", click = function() return call(d, "setOutput", { autoItems = not o.autoItems }) end } end
  if o.autoFluids ~= nil then out[#out + 1] = { text = "Push fluid: " .. (o.autoFluids and "on" or "off"), tip = "Pushes finished fluids out of the output side", click = function() return call(d, "setOutput", { autoFluids = not o.autoFluids }) end } end
  for i, sh in ipairs(shapes) do
    local n, now = #sh.options, tostring(sh.options[sh.selected] or "?")
    if now:find("^[%w_]+%.") then now = K.pretty(now:match("[^%.]+$")) end
    out[#out + 1] = { text = now:find(":") and now or "Build: " .. now, off = n < 2, tip = { "Which size or coil it is built with.", "Click for the next, shift for the one before.", sh.selected .. " of " .. n },
      click = function(back)
        if d.s and (d.s.active or (d.s.progress or 0) > 0) and not sure("shape" .. d.name, "It's working. Click again to change its shape") then return true end
        return call(d, "setShape", i, (sh.selected - 1 + (back and -1 or 1)) % n + 1)
      end }
  end
  if d.kind == "hatch" and not d.basic then
    local names, now = { false }, ownerOf(d)
    for _, name in ipairs(ORDER) do local x = DEV[name]; if d.path:find("^nuclear") and x.kind == "reactor" or not d.path:find("^nuclear") and x.kind == "multi" then names[#names + 1] = name end end
    out[#out + 1] = { text = "Of: " .. (now and labelOf(now) or "nothing"), off = #names < 2, tip = { now and labelOf(now) or "No multiblock near", cfg.owner[d.name] and "Picked by hand" or "Picked by itself, the nearest one", "Click for the next one" },
      click = function(back) local v = step(names, cfg.owner[d.name] or false, back); cfg.owner[d.name] = v or nil; save(); return true end }
  end
  if d.gen and canPower(d) then
    out[#out + 1] = { text = "Follow battery: " .. (cfg.auto[d.name] and "on" or "off"), tip = { "Stops when the storage units are " .. cfg.hi .. "% full,", "starts again at " .. cfg.lo .. "%. Change it on the last tab." },
      click = function() cfg.auto[d.name] = not cfg.auto[d.name] or nil; save(); return true end }
  end
  return out
end

local function acts(P, p, list)
  local a = {}
  P.acts = {}
  for _, x in ipairs(list) do if x and #a < 4 then a[#a + 1] = { text = x[2], tip = x.tip, off = x.off }; P.acts[#a] = x[1] end end
  p:acts(a)
end
local BACK = { "back", "Back" }
local function movesItems(d) return hasHatches(d) and (#doors(d, "item") > 0 or d.s ~= nil and d.s.recipeType ~= nil) or not hasHatches(d) and d.items end
local function movesFluids(d) return hasHatches(d) and #doors(d, "fluid") > 0 or not hasHatches(d) and d.fluids end

local VIEW = {}
function VIEW.set(P, p, d)
  P.opts = optionsOf(d)
  local lines = {}
  for i = 1, K.LINES do local o = P.opts[i]; if o then lines[i] = { opt = true, text = o.text, tip = o.tip, off = o.off } end end
  if #P.opts == 0 then lines[1] = { text = d.basic and "Needs the add-on" or "Nothing to set here", color = C.dim } end
  p:lines(lines)
  acts(P, p, { BACK, not d.basic and not hasHatches(d) and (d.items or d.fluids) and { "slots", "Slots", tip = "Lock slots to an item or fluid, and set how much they hold" }, movesFluids(d) and { "tanks", "Tanks", tip = "Fill and empty its tanks" },
    movesItems(d) and { "items", "Items", tip = "Send items from storage and collect what it made" } })
  p:editor { hint = "New name", tip = { "Type a name for it and press Enter.", "Empty: back to the normal name." } }
end
function VIEW.slots(P, p, d)
  local sl, all, lines = slotsOf(d), {}, {}
  for i, x in ipairs(sl.items) do all[#all + 1] = { s = x, i = i } end
  for i, x in ipairs(sl.fluids) do all[#all + 1] = { s = x, i = i, fluid = true } end
  P.slots = all
  if P.from >= #all then P.from = 0 end
  if not all[P.slot or 0] then P.slot = 1 end
  for i = 1, K.LINES do
    local e = all[P.from + i]
    if e then
      local x = e.s
      local lock = lockName(x.lockedTo)
      local name = x.item and x.item.name or x.fluid or lock
      local tag = x.kind == "input" and "In " or x.kind == "output" and "Out " or ""
      lines[i] = { opt = true, text = (P.from + i == P.slot and ">" or "") .. tag .. (x.locked and "*" or "") .. (x.amount > 0 and short(x.amount) .. " " or "") .. (name and K.pretty(name) or "empty"),
        tip = { (e.fluid and "Tank " or "Slot ") .. e.i .. ", " .. x.kind, name and K.pretty(name) or "Empty", x.locked and lock and ("Locked to " .. K.pretty(lock)) or not x.lockable and "Can't be locked" or "Not locked",
          x.limit and ("Holds up to " .. x.limit) or x.capacity and (short(x.amount) .. " of " .. short(x.capacity) .. " mB") or nil } }
    end
  end
  if #all == 0 then lines[1] = { text = "It has no slots", color = C.dim } end
  p:lines(lines)
  local cur = all[P.slot]
  local locked = cur and cur.s.locked
  acts(P, p, { BACK, cur and { "lock", locked and "Unlock" or "Lock", off = not cur.s.lockable, tip = locked and "Lets it take anything again" or { "Locks it to what's typed below,", "or else to what's in it now." } }, #all > K.LINES and { "more", "More" } })
  p:editor { hint = "Item / max", tip = { "Type an item or fluid and press Enter to lock the picked slot:", "iron_ingot or mod:item. A number sets how many it holds." } }
end
function VIEW.items(P, p, d)
  local list, at = storages()
  local lines = { { opt = true, text = "Storage: " .. (list[at] and list[at].text or "none"), off = #list < 2, tip = list[at] and "Which storage to use" or "Needs an RS Bridge or ME Bridge on the cable" },
    { opt = true, text = "Collect: " .. (cfg.collect[d.name] and "by itself" or "by hand"), tip = "By itself: puts what it made in storage every 10 seconds" } }
  if hasHatches(d) then
    local i, o = #doors(d, "item", "input"), #doors(d, "item", "output")
    lines[3] = { text = d.kind == "reactor" and i .. (i == 1 and " hatch" or " hatches") or i .. " in, " .. o .. " out", color = i + o == 0 and C.warn or C.dim, tip = { "Item hatches of it on the cable.", "Wrong hatch? Pick its multiblock in the hatch's own Settings." } }
    local all = { items = {}, fluids = {} }
    for _, h in ipairs(doors(d, "item")) do for _, x in ipairs(slotsOf(h).items) do table.insert(all.items, x) end end
    slotLines(all, lines, K.LINES)
  else local s = slotsOf(d); s.fluids = {}; slotLines(s, lines, K.LINES) end
  p:lines(lines)
  acts(P, p, { BACK, { "collect", "Collect", tip = "Puts what it made in storage now" }, movesFluids(d) and { "tanks", "Tanks", tip = "Move fluids" } })
  p:editor { hint = "Search..", ok = false, tip = "Finds items in storage. @mod works too." }
end
function VIEW.tanks(P, p, d)
  local own, lines, seen = {}, {}, {}
  for _, t in ipairs(doors(d, "fluid")) do
    for i, x in ipairs(slotsOf(t).fluids) do own[#own + 1] = { dev = t.name, tank = i, kind = x.kind, name = x.amount > 0 and x.fluid or nil, only = lockName(x.lockedTo), amount = x.amount, capacity = x.capacity } end
  end
  P.own = own
  if not own[P.tank or 0] then P.tank = 1 end
  if P.from >= #own then P.from = 0 end
  for i = 1, K.LINES do
    local n = P.from + i
    local t = own[n]
    if t then
      local mark = keptAt(d, t, "fill") and "+" or keptAt(d, t, "empty") and "-" or ""
      local id = t.name or t.only
      local tag = t.kind == "input" and "In " or t.kind == "output" and "Out " or ""
      local full = " " .. short(t.amount)
      local head = (n == P.tank and ">" or "") .. tag
      lines[i] = { opt = true, text = head .. fit(id and K.pretty(id) or "empty", (19 - #full - #mark - #head) * 6) .. mark .. full,
        tip = { (id and K.pretty(id) or "Empty") .. ", " .. t.kind, short(t.amount) .. (t.capacity and (" of " .. short(t.capacity)) or "") .. " mB", t.dev ~= d.name and labelOf(DEV[t.dev]) or nil,
          mark == "+" and "Is kept full (shift-click Fill to stop)" or mark == "-" and "Is kept empty (shift-click Empty to stop)" or "Click to pick this tank" } }
    end
  end
  if #own == 0 then lines[1] = { text = "No tanks to reach", color = C.warn } end
  p:lines(lines)
  local other = P.other and endName(P.other) or "?"
  acts(P, p, { BACK, { "fill", "Fill", tip = { "From " .. other .. " into the picked tank.", "Shift-click: keep it full, every 5 seconds" } },
    #own > K.LINES and { "more", "More" } or movesItems(d) and { "items", "Items", tip = "Send items to it" }, { "empty", "Empty", tip = { "From the picked tank into " .. other .. ".", "Shift-click: keep it empty, every 5 seconds" } } })
  p:editor { hint = "All", ok = false, tip = { "How much, in mB. Empty: as much as fits.", "Add a name for an empty tank: 5000 steam" } }
end
local function lockedTo(d) return cfg.locked and cfg.locked[d.name] end
function VIEW.recipe(P, p, d)
  local r
  for _, x in ipairs(P.recs or {}) do if x.id == P.rec then r = x end end
  if not r then
    p:head(labelOf(d), P.recs and #P.recs > 0 and "Pick a recipe" or "No recipes found", C.dim)
    p:lines({}); acts(P, p, { BACK, not hasHatches(d) and { "unlock", "Unlock", tip = "Lets the machine run any recipe again" } or nil })
  else
    local lines, have = {}, stock(20)
    for _, o in ipairs(r.outputs) do lines[#lines + 1] = { text = "Out " .. short(o.count or o.amount) .. " " .. K.pretty(o.item or o.fluid) .. shares(o), color = C.good } end
    for _, x in ipairs(parts(r, 1, have)) do
      lines[#lines + 1] = { text = short(x.n) .. (x.fluid and " mB " or " ") .. K.pretty(x.id), color = x.fluid and C.blue or x.have and (x.have >= x.n and C.text or C.bad) or C.text,
        tip = { short(x.n) .. " " .. K.pretty(x.id) .. shares(x), x.once and "Isn't used up" or nil, x.many and "Other items work too" or nil, x.have and ("Storage has " .. short(x.have)) or nil } }
    end
    if #lines > K.LINES then
      local rest = {}
      for i = K.LINES, #lines do rest[#rest + 1] = lines[i].text end
      lines[K.LINES] = { text = "+" .. #rest .. " more", color = C.dim, tip = rest }
    end
    local sec = (r.duration or 0) / 20
    p:head(outName(r), eu(r.eu) .. " EU/t, " .. (sec < 10 and (math.floor(sec * 10) / 10 .. "s") or K.time(sec)), r.tooPowerful and C.bad or C.text,
      { eu(r.eu) .. " EU/t for " .. sec .. " s", r.tooPowerful and "Needs more EU/t than this machine takes. Add upgrades." or nil, r.id })
    p:lines(lines)
    local locked = lockedTo(d) == r.id
    acts(P, p, { BACK, { locked and "unlock" or "lock", locked and "Unlock" or "Lock", tip = locked and "Lets the machine run any recipe again" or "Locks its slots to this recipe, like the button in JEI" },
      { "send", "Send 1x", tip = { "Takes the ingredients out of storage and puts them in.", "Shift-click: 16 times" } },
      { "stock", P.asking and "Search" or cfg.stock[d.name] and "Keep: on" or "Keep..", tip = P.asking and "Back to searching" or { "Keeps an amount of this in storage:", "sends ingredients and collects by itself.", cfg.stock[d.name] and "Now: " .. cfg.stock[d.name].n .. " " .. K.pretty(cfg.stock[d.name].item) or nil } } })
  end
  if P.asking then p:editor { hint = "How many", tip = { "How many to keep in storage, then Enter.", "0 stops it." } }
  else p:editor { hint = "Search..", tip = { "What it makes or needs, then Enter: iron", (P.total or 0) > #(P.recs or {}) and "Showing " .. #P.recs .. " of " .. P.total .. " recipes" or nil } } end
end
function VIEW.core(P, p, d)
  readReactor(d)
  p:lines({}); p:editor(nil)
  acts(P, p, { BACK, { "power", isOn(d) and "Stop" or "Start", tip = "Stops the reaction. Cooling goes on." } })
end
function VIEW.info(P, p, d)
  p:lines(infoOf(d))
  local on, reactor = isOn(d), d.kind == "reactor"
  local crafts = d.s and d.s.recipeType
  acts(P, p, { canPower(d) and { "power", reactor and (on and "Stop" or "Start") or on and "Turn off" or "Turn on", tip = reactor and "Stops the reaction. Cooling goes on." or { "Shift-click: every " .. d.base .. " at once" } },
    crafts and { "recipe", "Recipes", tip = "Look up, lock and feed recipes" } or reactor and not d.basic and { "core", "Core map", tip = "Heat and contents of every hatch" }
      or not crafts and movesFluids(d) and { "tanks", "Tanks", tip = "Fill and empty its tanks" },
    movesItems(d) and { "items", "Items", tip = "Send items from storage and collect what it made" }, not (d.basic and d.kind == "store") and { "set", "Settings", tip = "Output side, size, slots, name" } })
  p:editor { hint = "New name", tip = { "Type a name for it and press Enter.", "Empty: back to the normal name." } }
end
local function drawDetail(P)
  local p, d = P.pane, selected(P)
  if not d then p:head(#(p.list or {}) > 0 and "Pick one" or "", ""); p:lines({}); p:editor(nil); p:acts({})
  else
    d.seen = true
    local text, color = stateOf(d)
    p:head(labelOf(d), text, color)
    VIEW[P.view](P, p, d)
    if d.kind == "reactor" and P.view == "info" then text, color = stateOf(d); p:head(labelOf(d), text, color) end
  end
  if P.tab == TAB.multi then drawCore(P.view == "core" and d or nil) end
end

local function sorted(tab)
  local list = {}
  for _, name in ipairs(ORDER) do if DEV[name].tab == tab then list[#list + 1] = DEV[name] end end
  table.sort(list, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    local x, y = labelOf(a):lower(), labelOf(b):lower()
    local xs, xn = x:match("^(.-)(%d*)$"); local ys, yn = y:match("^(.-)(%d*)$")
    if xs ~= ys then return xs < ys end
    if xn ~= yn then return (tonumber(xn) or 0) < (tonumber(yn) or 0) end
    return a.name < b.name
  end)
  return list
end
-- the other end for fluids: storages, then every block with tanks
local function ends(d)
  local out, own, more = {}, {}, {}
  for _, t in ipairs(doors(d, "fluid")) do own[t.name] = true end
  for _, s in ipairs((storages())) do out[#out + 1] = { key = s.name, text = s.text, color = C.blue, tip = { s.text, canDirect() and "" or "Fluids need cc_menus 1.3.0", s.name } } end
  for _, name in ipairs(peripheral.getNames()) do
    if not own[name] and not K.isSide(name) and not isStorage(name) and name ~= app.TN and peripheral.hasType(name, "fluid_storage") then
      local x = DEV[name]
      more[#more + 1] = { key = name, text = endName(name), item = x and x.icon, color = C.dim, tip = { endName(name), name }, tank = name:find("tank") ~= nil or name:find("barrel") ~= nil or name:find("drum") ~= nil }
    end
  end
  table.sort(more, function(a, b) if a.tank ~= b.tank then return a.tank end return a.text < b.text end)      -- real tanks first
  for _, m in ipairs(more) do out[#out + 1] = m end
  return out
end
local EMPTY = { [2] = "No machines", [3] = "None yet", [4] = "No power", [5] = "No hatches" }
local function drawList(P)
  local d = selected(P)
  if d and P.view == "tanks" then
    local l, there = ends(d), false
    for _, e in ipairs(l) do if e.key == P.other then there = true end end
    if not there then P.other = nil; for _, e in ipairs(l) do if not P.other and (canDirect() or not isStorage(e.key)) then P.other = e.key end end end
    return P.pane:rows(l, P.other, "Nothing else")
  elseif d and P.view == "recipe" then
    local rows, have, now = {}, stock(20), lockedTo(d)
    for _, r in ipairs(P.recs or {}) do
      local name, icon = outName(r)
      local ok = have ~= nil
      for _, x in ipairs(have and parts(r, 1, have) or {}) do if not x.fluid and x.have < x.n then ok = false end end
      rows[#rows + 1] = { key = r.id, text = name, item = icon, color = r.id == now and C.gold or r.tooPowerful and C.bad or ok and C.good or C.dim,
        tip = { name, r.id == now and "Locked to this one" or r.tooPowerful and "Needs more EU/t than this machine takes" or ok and "Storage has the items for it" or have and "Storage is short of something" or nil, r.id } }
    end
    return P.pane:rows(rows, P.rec, "None found")
  end
  local list = sorted(P.tab)
  if not d then P.sel, P.view, P.from = list[1] and list[1].name, "info", 0 end
  local rows = {}
  for _, x in ipairs(list) do
    local t, c = stateOf(x)
    -- keep the number when the name is cut: "Electric Mac.. 3"
    local name, no = labelOf(x):match("^(.-)( ?%d*)$")
    local room = x.name == P.sel and 15 or 16
    if #name + #no > room then name = fit(name, (room - #no) * 6) end
    rows[#rows + 1] = { key = x.name, text = name .. no, item = x.icon, color = c, tip = { labelOf(x), t, x.name } }
  end
  P.pane:rows(rows, P.sel, EMPTY[P.tab])
end
local function shownDevs(P) local o = {}; for _, k in ipairs(P.pane:shown()) do if DEV[k] then o[#o + 1] = DEV[k] end end return o end
local function feedGrid(P)
  if P.fedAt and os.clock() - P.fedAt < 10 then return end
  local items, err = bridge("getItems", {})
  app:flush()                      -- the grid has to be on the terminal before it can be filled
  app.T.setItems(P.pane.id .. "grid", items or {})
  P.fedAt = os.clock()
  if err then say(err, C.bad) end
end
function redraw(P, clear)
  if not selected(P) then P.view = "info" end
  P.pane:cover(P.view == "items", #storages() == 0 and "No storage" or "Nothing found")
  drawList(P)
  if P.view == "info" then quick(shownDevs(P)) elseif selected(P) then quick { selected(P) } end
  drawDetail(P)
  drawList(P)
  if P.view == "items" then feedGrid(P) else P.fedAt = nil end
  if clear then P.pane:value("") end
end

---------------------------------------------------------------- alerts, battery rule and reactor guard
local alerts = {}
local function chat(text)
  if not cfg.chat then return end
  local n = K.names("chat_box")[1]
  if n then pcall(peripheral.call, n, "sendMessage", text, { prefix = "MI" }) end
end
local function battery()
  local have, max, rate, n = 0, 0, 0, 0
  for _, d in pairs(DEV) do
    local e = d.kind == "battery" and not d.path:find("^creative") and d.s and d.s.energy
    if e then have, max, rate, n = have + e.stored, max + e.capacity, rate + (d.rate or 0), n + 1 end
  end
  if max > 0 then return { n = n, have = have, max = max, fill = have / max, rate = rate } end
end

-- Every second in its own coroutine, menu open or not. Off keeps the reactor cooling, only the reaction stops.
local lost = {}
local function guardOnce()
  local list = {}
  for _, d in pairs(DEV) do if d.kind == "reactor" and not d.basic then list[#list + 1] = d end end
  each(list, function(d)
    local on
    K.together { function() on = call(d, "isEnabled") end, function() readReactor(d) end }
    -- "on" is true, false, or nil when the block doesn't answer
    if on == nil then
      if lost[d.name] == false then chat("Lost contact with " .. labelOf(d)) end
      lost[d.name] = true
      return
    end
    lost[d.name] = false
    if d.s then d.s.enabled = on end
    local hot = d.hot * 100
    if on and cfg.trips[d.name] then cfg.trips[d.name] = nil; save() end
    if on and cfg.guard and d.hotTile and hot >= cfg.stopAt then
      local why = K.pretty(d.hotTile.content) .. " at " .. math.floor(d.hotTile.temperature) .. " C"
      local ok, err = power(d, false)
      if ok then
        cfg.trips[d.name] = why; save()
        say(labelOf(d) .. " stopped: " .. why, C.bad)
        chat(labelOf(d) .. " was stopped by auto-stop: " .. why)
      else say(labelOf(d) .. " is too hot and won't stop: " .. tostring(err), C.bad) end
      app:push("main", "guard", function() end)
    elseif not on and cfg.trips[d.name] and cfg.guard and cfg.resume and hot <= math.min(cfg.resumeAt, cfg.stopAt - 5) then
      if power(d, true) then save(); say(labelOf(d) .. " cooled down and started again"); app:push("main", "guard", function() end) end
    end
  end)
end
local function batteryRule()
  local want, on = {}, false
  for name in pairs(cfg.auto) do if DEV[name] then on = true end end
  for name in pairs(cfg.held) do if DEV[name] then on = true end end
  if not on then return end
  for _, d in pairs(DEV) do if not d.basic and (d.kind == "battery" or cfg.auto[d.name] or cfg.held[d.name]) then want[#want + 1] = d end end
  quick(want)
  local b = battery()
  if not b then return end
  local f = b.fill * 100
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    if cfg.held[name] and isOn(d) then cfg.held[name] = nil; save()      -- somebody turned it on again
    elseif cfg.held[name] and (f <= cfg.lo or not cfg.auto[name]) then
      if power(d, true) then cfg.held[name] = nil; save(); say(labelOf(d) .. " started, battery " .. math.floor(f) .. "%") end
    elseif cfg.auto[name] and not cfg.held[name] and f >= cfg.hi and isOn(d) and d.s then
      if power(d, false) then cfg.held[name] = true; save(); say(labelOf(d) .. " stopped, battery " .. math.floor(f) .. "%", C.warn) end
    end
  end
end
local function autoCollect()
  for name in pairs(cfg.collect) do if DEV[name] and not cfg.stock[name] then collect(DEV[name]) end end
  keepStock()
end

local function findAlerts()
  local out = {}
  local function add(d, text, color) out[#out + 1] = { text = labelOf(d) .. ": " .. text, color = color } end
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    if d.seen and not d.basic then
      local s = d.s
      if not s then add(d, "no answer", C.warn)
      elseif s.formed == false then add(d, "not built right", C.warn)
      elseif cfg.trips[name] and s.enabled == false then add(d, "auto-stop, " .. cfg.trips[name], C.bad)
      elseif d.kind == "reactor" and s.enabled and (d.hot or 0) * 100 >= cfg.stopAt then add(d, "too hot", C.bad)
      elseif s.enabled and s.recipeType and not s.active then
        local t, c = stateOf(d)
        if c == C.bad or s.conflictingRecipes then add(d, t:lower(), C.warn) end
      end
      if cfg.stock[name] and cfg.stock[name].why then add(d, cfg.stock[name].why, C.warn) end
    end
  end
  local b = battery()
  if b and b.fill < 0.05 then table.insert(out, 1, { text = "Storage units almost empty", color = C.bad }) end
  local order = {}
  for i, a in ipairs(out) do order[a] = i end
  table.sort(out, function(x, y) if (x.color == C.bad) ~= (y.color == C.bad) then return x.color == C.bad end return order[x] < order[y] end)
  alerts = out
  app:set("count", missing and { text = "No add-on", color = C.warn } or { text = #out == 0 and "" or #out .. (#out == 1 and " alert" or " alerts"), color = #out > 0 and out[1].color or C.dim })
end

---------------------------------------------------------------- overview (tab 1) and rules (tab 6)
local ROWS, ALERTS, LAST = 6, 3, 6
local function buildOverview()
  app:add { type = "bar", id = "o_bat", page = 1, x = 5, y = 22, w = 246, h = 13, value = 0, text = "", color = 0x57A64E }
  app:label("o_net", 1, 5, 38, 122, "", C.dim); app:label("o_time", 1, 129, 38, 122, "", C.dim)
  app:label("o_gen", 1, 5, 49, 122, "", C.dim); app:label("o_use", 1, 129, 49, 122, "", C.dim)
  for i = 1, ROWS do
    local y = 63 + (i - 1) * 11
    app:add { type = "rect", id = "o_led" .. i, page = 1, x = 5, y = y, w = 3, h = 8, color = C.dim, visible = false }
    app:label("o_name" .. i, 1, 11, y, 114, ""); app:label("o_state" .. i, 1, 129, y, 122, "")
  end
  for i = 1, ALERTS do app:label("o_al" .. i, 1, 5, 130 + (i - 1) * 10, 246, "") end
  app:button("o_stop", 1, 5, 160, 74, 13, "Stop reactor", "Stops every nuclear reactor now. Cooling goes on.").visible = false
  app:button("o_off", 1, 82, 160, 83, 13, "Machines off", "Click twice: turns off every machine and multiblock that crafts")
  app:button("o_on", 1, 168, 160, 83, 13, "Machines on", "Turns on every machine and multiblock that was turned off")
end
local function crafters() local o = {}; for _, d in pairs(DEV) do if canPower(d) and d.s.recipeType then o[#o + 1] = d end end return o end
local function drawOverview()
  local use, busy, off, gens, run, reactor = 0, 0, 0, 0, 0, false
  local list = crafters()
  for _, d in ipairs(list) do
    if d.s.active then busy = busy + 1; if not d.steam then use = use + (d.s.euPerTick or 0) end end
    if not isOn(d) then off = off + 1 end
  end
  for _, d in pairs(DEV) do
    if d.gen and d.s and d.kind ~= "reactor" then gens = gens + 1; if d.s.active then run = run + 1 end end
    if d.kind == "reactor" and not d.basic then reactor = true end
  end
  local b = battery()
  if b then
    app:set("o_bat", { value = b.fill, text = eu(b.have) .. " of " .. eu(b.max) .. " EU (" .. pct(b.fill) .. ")", color = b.fill < 0.1 and 0xCC4C4C or b.fill < 0.3 and 0xD9902F or 0x57A64E })
    app:set("o_net", { text = b.rate == 0 and "Steady" or rateText(b.rate), color = b.rate < 0 and C.warn or C.good })
    app:set("o_time", { text = b.rate > 0 and "Full in " .. K.time((b.max - b.have) / b.rate / 20) or b.rate < 0 and "Empty in " .. K.time(b.have / -b.rate / 20) or "", color = b.rate < 0 and C.warn or C.good })
  else
    app:set("o_bat", { value = 0, text = "No storage unit on the cable" }); app:set("o_net", { text = "" }); app:set("o_time", { text = "" })
  end
  app:set("o_gen", { text = gens > 0 and run .. " of " .. gens .. " gens run" or "", tooltip = "Generators, turbines and large boilers" })
  app:set("o_use", { text = fit(#list == 0 and "" or busy .. "/" .. #list .. " busy " .. eu(use) .. "/t", 122), tooltip = { busy .. " of " .. #list .. " machines working", "using " .. eu(use) .. " EU/t", off .. " turned off" } })
  local rows = {}
  for _, d in ipairs(sorted(TAB.multi)) do rows[#rows + 1] = d end
  for _, d in ipairs(sorted(TAB.power)) do rows[#rows + 1] = d end
  for i = 1, ROWS do
    local d = rows[i]
    if i == ROWS and #rows > ROWS then
      app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "+" .. (#rows - ROWS + 1) .. " more", color = C.dim }); app:set("o_state" .. i, { text = "", tooltip = NIL })
    elseif d then
      local t, c = stateOf(d)
      app:set("o_led" .. i, { visible = true, color = c }); app:set("o_name" .. i, { text = fit(labelOf(d), 114), color = C.text }); app:set("o_state" .. i, { text = fit(t, 122), color = c, tooltip = { labelOf(d), t } })
    else app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "" }); app:set("o_state" .. i, { text = "", tooltip = NIL }) end
  end
  local note = #ORDER == 0 and "No Modern Industrialization blocks found. Put a wired modem on each machine, right-click it so it lights red, and join it to this computer with networking cable."
    or missing and "The cc_machines add-on isn't on the server. Without it only looking and moving items work."
  local t = note and K.wrap(note, 246, #ORDER == 0 and ALERTS + 1 or ALERTS)
  if t and #ORDER == 0 then app:set("o_name6", { text = "" }) end
  for i = 1, ALERTS do
    local a = alerts[i]
    if t then app:set("o_al" .. i, { text = t[i] or "", color = C.warn, tooltip = K.wrap(note, 240) })
    else
      if i == ALERTS and #alerts > ALERTS then a = { text = "and " .. (#alerts - ALERTS + 1) .. " more", color = C.dim } end
      app:set("o_al" .. i, { text = a and fit(a.text, 246) or i == 1 and "No alerts" or "", color = a and a.color or C.dim, tooltip = a and #a.text > 40 and K.wrap(a.text, 240) or NIL })
    end
  end
  app:set("o_stop", { visible = reactor })
  app:set("o_off", { enabled = #list > off }); app:set("o_on", { enabled = off > 0 })
end

local RULES = {
  { "guard", "Reactor auto-stop", bool = true, tip = { "Stops a nuclear reactor before a fuel rod or other part is destroyed by heat.", "Checked every second while this computer runs,", "so keep it loaded together with the reactor." } },
  { "stopAt", "  at % of limit", 5, 30, 100, "%", tip = { "Every part has its own limit, from 1800 C", "(large heat exchanger) to 3200 C." } },
  { "resume", "  start again", bool = true, tip = "Starts a reactor that auto-stop stopped, once it has cooled down" },
  { "resumeAt", "  once below", 5, 5, 95, "%", tip = "Percent of the limit" },
  { "hi", "Battery: stop at", 5, 10, 100, "%", tip = "For generators with Follow battery turned on in their Settings" },
  { "lo", "Battery: start at", 5, 0, 95, "%", tip = "For generators with Follow battery turned on in their Settings" },
  { "chat", "Chat alerts", bool = true, tip = "Needs an Advanced Peripherals Chat Box on the cable" },
  { "wall", "Show on the wall", bool = true, tip = "Mirrors this menu on the Tom's Peripherals wall. Only one app can use a wall." },
}
local function buildRules()
  for i, s in ipairs(RULES) do
    local y = 22 + (i - 1) * 16
    app:add { type = "label", id = "s_l" .. i, page = LAST, x = 5, y = y + 3, w = 130, h = 10, text = s[2], color = C.text, tooltip = s.tip }
    if s.bool then app:button("s_b" .. i, LAST, 137, y, 114, 14, "", s.tip)
    else
      app:button("s_m" .. i, LAST, 137, y, 20, 14, "-"); app:button("s_p" .. i, LAST, 231, y, 20, 14, "+")
      app:add { type = "label", id = "s_v" .. i, page = LAST, x = 159, y = y + 3, w = 70, h = 10, align = "center", text = "" }
    end
  end
  app:label("s_help1", LAST, 5, 155, 246, ""); app:label("s_help2", LAST, 5, 165, 246, "", C.dim)
end
local function drawRules()
  for i, s in ipairs(RULES) do
    if s.bool then
      local v = cfg[s[1]]
      if s[1] == "wall" then v = app.wallOn end
      local t = v and "On" or "Off"
      if s[1] == "chat" and v and not K.names("chat_box")[1] then t = "No Chat Box" end
      if s[1] == "wall" and v and not peripheral.find("tm_gpu") then t = "No wall found" end
      app:set("s_b" .. i, { text = t })
    else app:set("s_v" .. i, { text = cfg[s[1]] .. s[6] }) end
  end
  app:set("s_help1", { text = addon and "cc_machines add-on: working" or missing and "cc_machines add-on: not on the server" or "cc_machines add-on: no machine to ask", color = addon and C.good or C.warn })
  app:set("s_help2", { text = canDirect() and "Fluids to and from storage: working" or "Storage fluids need cc_menus 1.3.0" })
end

---------------------------------------------------------------- clicks
local armed = {}
-- true on the second click within 5 seconds
function sure(key, text)
  if armed[key] and os.clock() - armed[key] < 5 then armed[key] = nil; return true end
  armed = { [key] = os.clock() }
  say(text, C.warn)
  return false
end
local function report(ok, err, good)
  if ok then if good then say(good) end else say(err or "That didn't work", C.bad) end
end
local function everything() local o = {}; for _, d in pairs(DEV) do o[#o + 1] = d end return o end

local function togglePower(d, shift)
  local on = not isOn(d)
  if d.kind == "reactor" and on and (d.hot or 0) * 100 >= math.min(cfg.stopAt, 80) and not sure("hot" .. d.name, "Still hot, " .. pct(d.hot) .. " of the limit. Click again to start") then return end
  if shift and d.kind ~= "reactor" then
    local list = {}
    for _, x in pairs(DEV) do if x.type == d.type and canPower(x) and isOn(x) ~= on then list[#list + 1] = x end end
    local n, bad = powerMany(list, on)
    return say(bad or ((on and "Turned on " or "Turned off ") .. n .. " x " .. d.base), bad and C.warn or C.good)
  end
  local ok, err = power(d, on)
  if ok then cfg.held[d.name] = nil; if not on then cfg.auto[d.name] = nil end end
  save()
  report(ok, err, labelOf(d) .. (on and " turned on" or " turned off"))
end

local function search(P, d, text)
  local err
  P.recs, P.total, err = recipesOf(d, text)
  P.pane.at, P.rec = 1, P.recs[1] and P.recs[1].id
  if err then say(err, C.bad)
  elseif #P.recs == 0 then say("No recipe for " .. text, C.warn)
  elseif P.total > #P.recs then say("Showing " .. #P.recs .. " of " .. P.total .. ". Search for more") end
end
local function current(P) for _, r in ipairs(P.recs or {}) do if r.id == P.rec then return r end end end

local function itemId(text) text = text:lower():gsub("%s+", "_"); return text:find(":") and text or nil, text end
-- tries the name as typed, then with the mods people mean most
local function lockSlot(d, e, text)
  local fn = e.fluid and "lockFluidSlot" or "lockItemSlot"
  if not text then return call(d, fn, e.i) end
  local id, bare = itemId(text)
  local ok, err
  for _, name in ipairs(id and { id } or { "minecraft:" .. bare, "modern_industrialization:" .. bare, "extended_industrialization:" .. bare, "alltheores:" .. bare }) do
    ok, err = call(d, fn, e.i, name)
    if ok then return true, nil, name end
    if not tostring(err):find("^Unknown") then return nil, err end
  end
  return nil, id and err or "Nothing is called " .. text .. ". Try mod:" .. bare
end

local function submit(P, d, text)
  text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if P.view == "items" or P.view == "tanks" or P.view == "core" then return
  elseif P.view == "recipe" and P.asking then
    local n, r = tonumber((text:gsub(",", ""))), current(P)
    if not n or n < 0 then return say("Type how many to keep", C.warn) end
    P.asking = nil
    if n == 0 then cfg.stock[d.name] = nil; save(); say("No longer keeps anything")
    elseif r then
      local o
      for _, x in ipairs(r.outputs) do if x.item and not o then o = x end end
      if not o then return say("Only works for recipes that make an item", C.warn) end
      cfg.stock[d.name] = { id = r.id, item = o.item, makes = math.max(1, math.floor((o.count or 1) * (o.chance and o.chance > 0 and o.chance or 1))), n = math.floor(n), inputs = r.inputs }
      save()
      say("Keeps " .. short(n) .. " " .. K.pretty(o.item) .. " in storage")
      app:push("main", "collect", autoCollect)
    end
    P.pane:value("")
  elseif P.view == "recipe" then search(P, d, text:lower():gsub(" ", "_"))
  elseif P.view == "slots" then
    local e = P.slots and P.slots[P.slot or 1]
    if not e or text == "" then return end
    if tonumber(text) then
      if e.fluid then return say("Only item slots have a limit", C.warn) end
      local ok, err = call(d, "setItemSlotLimit", e.i, math.floor(tonumber(text)))
      report(ok, err, "Slot " .. e.i .. " holds up to " .. text)
    else
      local ok, err, name = lockSlot(d, e, text)
      report(ok, err, "Locked to " .. K.pretty(name or text))
      if ok then P.pane:value("") end
    end
  else
    cfg.names[d.name] = text ~= "" and text:sub(1, 32) or nil
    save(); say(text ~= "" and "Now called " .. text or "Back to its normal name")
    P.pane:value("")
  end
end

local function fillOrEmpty(P, d, dir, text, shift)
  local t = P.own and P.own[P.tank or 1]
  if not t then return say("Its tanks can't be reached", C.bad) end
  if not P.other then return say("Put a tank with a wired modem on the cable first", C.warn) end
  local at = keptAt(d, t, dir)
  if shift and at then
    table.remove(cfg.keep[d.name], at)
    if #cfg.keep[d.name] == 0 then cfg.keep[d.name] = nil end
    save()
    return say("No longer kept " .. (dir == "fill" and "full" or "empty"))
  end
  if dir == "fill" and t.kind == "output" then return say("That's an output tank, it can only be emptied", C.warn) end
  if dir == "empty" and t.kind == "input" then return say("That's an input tank, only outputs can be emptied", C.warn) end
  local n, words = parseWant(text)
  local name = t.name or t.only
  if words then
    name = findFluid(dir == "fill" and P.other or t.dev, words)
    if not name then return say(endName(dir == "fill" and P.other or t.dev) .. " has no " .. words, C.warn) end
  end
  if dir == "empty" and not t.name then return say("That tank is empty", C.warn) end
  if not name and isStorage(P.other) then return say("Type what to put in, for example: 5000 steam", C.warn) end
  local m = { dev = t.dev, other = P.other, dir = dir, name = name, tank = t.tank }
  if shift then
    cfg.keep[d.name] = cfg.keep[d.name] or {}
    table.insert(cfg.keep[d.name], m)
    save()
  end
  local got, err = moveFluid { dev = m.dev, other = m.other, dir = dir, name = name, amount = n }
  if shift and not got then return say("Kept from now on, but: " .. tostring(err), C.warn) end
  if shift then return say("Keeps it " .. (dir == "fill" and "full from " or "empty into ") .. endName(P.other)) end
  if got == 0 then return say("Nothing moved: " .. (dir == "fill" and "full, or none of it in " .. endName(P.other) or endName(P.other) .. " can't take it"), C.warn) end
  report(got, err, "Moved " .. short(got or 0) .. " " .. (name and K.pretty(name) or "mB"))
end

local function setLocked(d, id) cfg.locked = cfg.locked or {}; cfg.locked[d.name] = id; save() end
local function paneClick(P, what, who, shift)
  local p, d = P.pane, selected(P)
  local row = tonumber(what:match("^row(%d)$"))
  if row then
    local r = p.list and p.list[(p.at - 1) * K.ROWS + row]
    if not r then return end
    if P.view == "tanks" then P.other = r.key; return redraw(P) end
    if P.view == "recipe" then P.rec, P.asking = r.key, nil; return redraw(P) end
    P.sel, P.view, P.from = r.key, "info", 0
    return redraw(P, true)
  end
  if what == "prev" then p.at = p.at - 1; return redraw(P) end
  if what == "next" then p.at = p.at + 1; return redraw(P) end
  if not d then return end
  local opt, act = tonumber(what:match("^opt(%d)$")), tonumber(what:match("^act(%d)$"))
  if opt and P.view == "set" then
    local o = P.opts and P.opts[opt]
    if o then local ok, err = o.click(shift); report(ok, err) end
  elseif opt and P.view == "slots" then P.slot = P.from + opt
  elseif opt and P.view == "tanks" then P.tank = P.from + opt
  elseif opt and P.view == "items" then
    if opt == 1 then
      local list, at = storages()
      if #list > 1 then cfg.store = list[at % #list + 1].name; save(); P.fedAt, STOCK = nil, nil end
    elseif opt == 2 then cfg.collect[d.name] = not cfg.collect[d.name] or nil; save() end
  elseif act then
    local a = P.acts and P.acts[act]
    if a == "power" then togglePower(d, shift)
    elseif a == "back" then
      if P.view == "tanks" or P.view == "recipe" then p.at = P.listAt or 1 end
      P.view = P.view == "slots" and "set" or "info"
      P.from, P.asking = 0, nil
      return redraw(P, true)
    elseif a == "items" or a == "set" or a == "slots" or a == "core" or a == "tanks" or a == "recipe" then
      if P.view ~= "tanks" and P.view ~= "recipe" then P.listAt = p.at elseif a ~= "tanks" and a ~= "recipe" then p.at = P.listAt or 1 end
      P.view, P.from, P.slot, P.tank, P.asking = a, 0, 1, 1, nil
      if a == "items" then say("Click an item: 64, right: 1, shift: fill")
      elseif a == "tanks" then p.at = 1; say("Pick a tank left, then Fill or Empty")
      elseif a == "recipe" then
        search(P, d, "")
        local now = lockedTo(d) or d.s and d.s.recipe
        for i, r in ipairs(P.recs) do if r.id == now then P.rec, p.at = now, math.ceil(i / K.ROWS) end end
      end
      return redraw(P, true)
    elseif a == "fill" or a == "empty" then fillOrEmpty(P, d, a, app:typed(who, p.id .. "edit"), shift)
    elseif a == "more" then P.from = P.from + K.LINES; if P.view == "slots" then P.slot = P.from + 1 else P.tank = P.from + 1 end
    elseif a == "collect" then
      local n, err = collect(d)
      report(n, err, n == 0 and "Nothing to collect" or n and "Collected " .. short(n) .. (n == 1 and " item" or " items"))
      P.fedAt = nil
    elseif a == "lock" and P.view == "slots" then
      local e = P.slots and P.slots[P.slot or 1]
      if not e then return end
      if e.s.locked then local ok, err = lockSlot(d, e); report(ok, err, "Unlocked"); setLocked(d, nil)
      else
        local text = tostring(app:typed(who, p.id .. "edit")):gsub("^%s+", ""):gsub("%s+$", "")
        if text ~= "" and not tonumber(text) then submit(P, d, text)
        else
          local now = e.s.item and e.s.item.name or e.s.fluid
          if not now then return say("Type what to lock it to first", C.warn) end
          local ok, err = lockSlot(d, e, now); report(ok, err, "Locked to " .. K.pretty(now))
        end
      end
    elseif a == "lock" then
      local r = current(P)
      if r then local ok, err = call(d, "lockRecipe", r.id); if ok then setLocked(d, r.id) end; report(ok, err, "Locked to " .. outName(r)) end
    elseif a == "unlock" then local ok, err = call(d, "unlockRecipe"); if ok then setLocked(d, nil) end; report(ok, err, "Runs any recipe again")
    elseif a == "send" then
      local r = current(P)
      if r then
        local ok, err, some = feed(d, r, shift and 16 or 1)
        if ok then say("Sent " .. (shift and "16x " or "") .. outName(r)) else say((some and "Only partly: " or "") .. tostring(err), some and C.warn or C.bad) end
      end
    elseif a == "stock" then
      P.asking = not P.asking or nil
      redraw(P)
      return p:value(P.asking and cfg.stock[d.name] and cfg.stock[d.name].id == P.rec and cfg.stock[d.name].n or "")
    end
  elseif what == "ok" then submit(P, d, app:typed(who, p.id .. "edit"))
  end
  redraw(P)
end

local PREFIX = {}
local function onButton(id, who, shift)
  local P = PREFIX[id:sub(1, 2)]
  if P then return paneClick(P, id:sub(3), who, shift) end
  if id == "o_stop" then
    local list = {}
    for _, d in pairs(DEV) do if d.kind == "reactor" and not d.basic then list[#list + 1] = d; cfg.auto[d.name] = nil end end
    local n, bad = powerMany(list, false)
    say(bad or "Stopped " .. n .. (n == 1 and " reactor" or " reactors"), bad and C.bad or C.good)
    drawOverview()
  elseif id == "o_off" or id == "o_on" then
    local on, list = id == "o_on", {}
    if not on and not sure("alloff", "Click again to turn off every machine") then return end
    for _, d in ipairs(crafters()) do if isOn(d) ~= on then list[#list + 1] = d end end
    local n, bad = powerMany(list, on)
    say(bad or ((on and "Turned on " or "Turned off ") .. n .. " machines"), bad and C.warn or C.good)
    quick(list); drawOverview()
  else
    local k, i = id:match("^s_(%a)(%d)$")
    local s = i and RULES[tonumber(i)]
    if not s then return end
    if s[1] == "wall" then cfg.wall = not app.wallOn; app:setWall(cfg.wall)
    elseif s.bool then cfg[s[1]] = not cfg[s[1]]
    else
      cfg[s[1]] = math.max(s[4], math.min(s[5], cfg[s[1]] + (k == "p" and 1 or -1) * s[3]))
      if cfg.lo >= cfg.hi then if s[1] == "hi" then cfg.lo = math.max(0, cfg.hi - 5) else cfg.hi = math.min(100, cfg.lo + 5) end end
      if cfg.resumeAt >= cfg.stopAt then if s[1] == "stopAt" then cfg.resumeAt = cfg.stopAt - 5 else cfg.stopAt = math.min(100, cfg.resumeAt + 5) end end
    end
    if s[1] == "guard" then say(cfg.guard and "Reactors are watched" or "Reactors are NOT watched any more", cfg.guard and C.good or C.bad) end
    save(); drawRules()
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
local function onInsert(id, who)
  for s in pairs(app.T.list()) do pcall(app.T.givePlayer, who, s) end
end

---------------------------------------------------------------- refreshing
local function showTab(tab, clear)
  if tab == 1 then quick(everything()); findAlerts(); drawOverview()
  elseif tab == LAST then drawRules()
  elseif PANES[tab] then redraw(PANES[tab], clear) end
end
local function live()
  local tabs = {}
  for _, t in pairs(app.tab) do tabs[t] = true end
  if not next(tabs) and app.wallOn then tabs[1] = true end
  for t in pairs(tabs) do if t ~= LAST then showTab(t) end end
end
local function ticks()
  local n = 0
  while true do
    sleep(1)
    n = n + 1
    if app.T then
      if app:viewers() > 0 and n % 2 == 0 or app.wallOn and n % 5 == 0 then app:push("main", "live", live) end
      if n % 5 == 0 then app:push("main", "battery", batteryRule) end
      if n % 10 == 0 and (next(cfg.collect) or next(cfg.stock)) then app:push("main", "collect", autoCollect) end
      if n % 5 == 0 and next(cfg.keep) then app:push("main", "keep", keepMoving) end
      if n % 15 == 0 and app:viewers() > app:viewers(1) then app:push("main", "sums", function() quick(everything()); findAlerts() end) end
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
      printError("Reactor guard: " .. tostring(err))
    end
    sleep(1)
  end
end

---------------------------------------------------------------- start
print("mi " .. VERSION)
do
  local ok, why = app:connect()
  if not ok then error(why, 0) end
end
app:add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 26, color = 0x4A6FA5, tabs = {
  { item = "minecraft:clock", tooltip = "Overview" },
  { item = "modern_industrialization:electric_macerator", tooltip = "Machines" },
  { item = "modern_industrialization:electric_blast_furnace", tooltip = "Multiblocks and the nuclear reactor" },
  { item = "modern_industrialization:hv_storage_unit", tooltip = "Storage units, generators and boilers" },
  { item = "modern_industrialization:steel_item_input_hatch", tooltip = "Hatches, tanks and chests" },
  { item = "modern_industrialization:redstone_control_module", tooltip = "Reactor auto-stop and other rules" } } }
app:label("count", nil, 180, 7, 72, "")
app:label("msg", nil, 5, 178, 246, "")
app.msgPx = 246
buildOverview(); buildRules()
for tab = 2, 5 do
  local id = "p" .. tab
  local P = { tab = tab, view = "info", from = 0 }
  P.pane = app:pane(id, tab)
  PANES[tab], PREFIX[id] = P, P
end
buildCore()
-- one app per wall: only take it unasked when this is the only Menu Terminal around
app.wallOn = cfg.wall
if app.wallOn == nil then app.wallOn = #K.names("menu_terminal") == 1 and peripheral.find("tm_gpu") ~= nil end
scan()
app:push("main", "live", function() live(); drawRules(); showTab(1) end)

print("Ready on " .. app.TN .. ". Right-click it.")
print(#ORDER .. " Modern Industrialization blocks on the cable")
if missing then printError("The cc_machines add-on isn't on the server: only looking inside and moving items works") end
print(app.wallOn and "Wall mirror on" or "Wall mirror off (last tab turns it on)")

parallel.waitForAny(
  function() app:worker("main") end,
  function() app:events {
    tab = function(who, tab, opened)
      local P = PANES[tab]
      if P and P.view ~= "info" and app:viewers(tab) < 2 then P.pane.at = (P.view == "tanks" or P.view == "recipe") and P.listAt or P.pane.at; P.view, P.asking = "info", nil end   -- nobody was using it
      app:flush(); if opened and app:viewers() == 1 then app:set("msg", { text = "", tooltip = NIL }) end; showTab(tab, true) end,
    button = onButton,
    click = onItem,
    insert = onInsert,
    text = function(id, who, text) local P = PREFIX[id:sub(1, 2)]; local d = P and selected(P); if d and id:sub(3) == "edit" then submit(P, d, text); redraw(P) end end,
    net = function()
      local had = app.TN
      if not app:connect() then return end
      if scan() or app.TN ~= had then live(); drawRules() end
    end } end,
  ticks, guard, function() app:wall() end)

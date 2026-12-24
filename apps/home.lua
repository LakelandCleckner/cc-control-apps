-- home: one Menu Terminal for every control app. Right-click the terminal, pick an app; the icons on the left switch.
--   home                    run it
--   home menu_terminal_1    run it on that Menu Terminal (remembered)
--   home startup            run it, and start it whenever this computer boots
-- Every app runs here all the time, also when nobody looks at it, so its automatic rules (reactor stop, farm rules...) keep going.
-- The apps are not changed for this: each one gets a stand-in for the Menu Terminal, and only what somebody has open is
-- passed on to the real one. Needs the app files and panelkit.lua / menuwall.lua next to it. See docs/home.md.
local VERSION = "1.1.3"
local PROGRAM = shell.getRunningProgram()
local DIR = fs.getDir(PROGRAM)

-- To add an app: put its file next to this one and add a line here, or in homeapps.cfg (same fields, see docs/home.md).
-- Apps without a file are left out. title: at most 16 characters.
local APPS = {
  { id = "storage", title = "Storage", item = "minecraft:chest", tip = "Items, crafting, bags and chests" },
  { id = "apoth", title = "Apotheosis", item = "apotheosis:reforging_table", tip = "Enchant, reforge, augment, gems, salvage" },
  { id = "mek", title = "Mekanism", item = "mekanism:enrichment_chamber", tip = "Reactors, machines, power, tanks, miners" },
  { id = "mi", title = "Modern Industry", item = "modern_industrialization:electric_macerator", tip = "Modern Industrialization machines and reactor" },
  { id = "eio", title = "Ender IO", item = "enderio:alloy_smelter", tip = "Machines, capacitor banks, conduits" },
  { id = "mobfarm", title = "Mob farms", item = "minecraft:zombie_spawn_egg", tip = "Mob Grinding Utils farms" },
  { id = "rft", title = "RFTools and XNet", item = "rftoolsutility:dialing_device", tip = "Teleporters, crafters, builders, XNet" },
  { id = "ars", title = "Ars Nouveau", item = "ars_nouveau:novice_spell_book", tip = "Source, rituals, turrets, helpers" },
  { id = "powah", title = "Powah", item = "powah:reactor_nitro", tip = "Reactors, generators, energy cells, orb" },
  { id = "ench", title = "Enchantments", item = "minecraft:enchanted_book", tip = "Every enchantment, by gear, by mod or by typing" },
}

---------------------------------------------------------------- settings
local SAVE = fs.combine(DIR, "home.sys")
local function readTable(path)
  if not fs.exists(path) then return nil end
  local f = fs.open(path, "r"); local v = textutils.unserialize(f.readAll() or ""); f.close()
  return type(v) == "table" and v or nil
end
local cfg = readTable(SAVE) or {}
cfg.off = cfg.off or {}           -- app id -> true: turned off here
cfg.last = cfg.last or {}         -- player -> app they used last
cfg.open = cfg.open or "home"     -- what a right-click opens: "home" or "last"
cfg.idle = cfg.idle or "home"     -- what the wall shows while nobody has the menu open: "home", an app id, or "off" (never use the wall)
local function save()
  local f = fs.open(SAVE .. ".new", "w")
  if not f then return end
  f.write(textutils.serialize(cfg)); f.close()
  if fs.exists(SAVE) then fs.delete(SAVE) end
  fs.move(SAVE .. ".new", SAVE)
end

local arg1 = ...
if arg1 == "startup" then
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone. Add this line to it: shell.run(\"" .. fs.combine(DIR, "home") .. "\")")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "home") .. '")\n'); f.close()
    print("home will start on boot")
  end
elseif arg1 then cfg.terminal = arg1; save() end

---------------------------------------------------------------- state
local C = { text = 0xE6E6E6, dim = 0xA0A0A0, good = 0x7FCC19, warn = 0xF2B233, bad = 0xFF6B6B, gold = 0xFFD75E }
local R, RN, NAME                 -- the real terminal, its name; the name apps know it by (stays while the terminal is away)
local EACH = false                -- the terminal can show every player their own app (cc_menus 1.4.0)
local X, ORDER = {}, {}           -- app id -> its state; ids in menu order ("home" is not in ORDER)
local ROUTE = {}                  -- player -> id of what they look at
local SHARED = "home"             -- without EACH everyone looks at the same thing
local TABS = {}                   -- player -> { [real tabs id] = n }
local tasks, inbox = {}, {}
local jobs = {}
local say                         -- message on the home page

local function log(...) print(...) end
local function clean(s) return (tostring(s or ""):gsub("^.-:%d+: ", "")) end
local function job(key, fn)       -- terminal calls wait for a server tick, so input only queues them
  if key then for _, j in ipairs(jobs) do if j.key == key then j.fn = fn; return end end end
  jobs[#jobs + 1] = { key = key, fn = fn }
  os.queueEvent("home_job")
end
local function on(id)             -- who looks at this
  local out = {}
  for who, r in pairs(ROUTE) do if r == id then out[#out + 1] = who end end
  table.sort(out)
  return out
end
local function shown(id) for _, r in pairs(ROUTE) do if r == id then return true end end return false end

---------------------------------------------------------------- layouts
-- Ids get the app's name in front ("mek:tab"), so two apps can't mix up their tabs, text boxes and grids.
local serial = 0
local function newRail(id) serial = serial + 1; X[id].rail = "home:rail" .. serial end
local function railList() local l = { "home" }; for _, id in ipairs(ORDER) do l[#l + 1] = id end return l end
local function shallow(t) local o = {}; for k, v in pairs(t) do o[k] = v end return o end
local function dress(id, own)      -- own = the layout an app made for one player (setLayoutFor)
  local x, out = X[id], {}
  local pre = id .. ":"
  local lay = own or x.lay or { title = x.def.title, width = 256, height = 192, theme = "dark", showTitle = false,
    { type = "label", x = 8, y = 90, w = 240, align = "center", text = x.def.title .. " is starting...", color = C.dim } }
  for k, v in pairs(lay) do if type(k) ~= "number" then out[k] = v end end
  for _, w in ipairs(lay) do
    w = shallow(w)
    if w.id then w.id = pre .. w.id end
    if w.type == "itemgrid" and w.search then w.search = pre .. w.search end
    out[#out + 1] = w
  end
  -- the icons on the left. A tabs widget keeps JEI's bookmarks out of the way; a new id each time forgets the old choice.
  local list, tabs = railList(), {}
  local per = math.max(1, math.floor(((lay.height or 192) + 1) / 21))
  for i, a in ipairs(list) do
    local d = X[a].def
    tabs[i] = { item = d.item, tooltip = { d.title, a ~= "home" and X[a].st or nil } }
  end
  -- (one column; if there are ever more apps than fit, the icons get lower)
  local h = #tabs <= per and 20 or math.max(16, math.floor((lay.height or 192) / #tabs) - 1)
  local cur = 1
  for i, a in ipairs(list) do if a == id then cur = i end end
  out[#out + 1] = { type = "tabs", id = x.rail, x = -28, y = 0, h = h, tabWidth = 26, vertical = true, tabs = tabs, selected = cur, color = 0x4A6FA5 }
  if x.notice then out[#out + 1] = { type = "label", id = "home:notice", x = 0, y = -12, text = x.notice, color = C.gold, shadow = true } end
  return out
end
-- Sends what is stored for this app to the players who look at it. Called often; quiet when nobody does.
local function push(id, who)
  if not R or not X[id] then return end
  local ps = who or on(id)
  if EACH then
    if id ~= "home" and #ps == 0 then return end
    local l, rest = dress(id), {}
    if id == "home" then R.setLayout(l) end       -- also what the next right-click opens
    for _, p in ipairs(ps) do
      local m = X[id].mine and X[id].mine[p]
      if m then R.setLayoutFor({ p }, dress(id, m)) else rest[#rest + 1] = p end
    end
    if #rest > 0 then R.setLayoutFor(rest, l) end
  elseif SHARED == id and (#ps > 0 or id == "home") then R.setLayout(dress(id)) end
end

---------------------------------------------------------------- the terminal's 27 slots
-- Several apps move items through them. An app only gets to see what it put there itself (or what a player dropped on its
-- grid), so one app can't sweep up another's items, or somebody's gear in the Salvage row. Storage looks after the rest.
local SLOT = {}                   -- slot -> { app=, item=, at= }
local held = false                -- one app at a time fills slots, or it isn't clear whose is whose
local function lock() while held do sleep(0.05) end held = true end
local function realList()
  local l = R and R.list() or {}
  for s, o in pairs(SLOT) do if not l[s] and os.clock() - o.at > 1 then SLOT[s] = nil end end
  return l
end
local function ownList(id)
  local out = {}
  for s, it in pairs(realList()) do local o = SLOT[s]; if o and o.app == id then out[s] = it end end
  return out
end
local function filling(id, fn)
  lock()
  X[id].filling = true
  local r = table.pack(pcall(function()
    local before = realList()
    local res = table.pack(fn())
    for s, it in pairs(realList()) do
      if not before[s] and not SLOT[s] then SLOT[s] = { app = id, item = it.name, at = os.clock() } end
    end
    return table.unpack(res, 1, res.n)
  end))
  held, X[id].filling = false, nil
  if not r[1] then error(r[2], 0) end
  return table.unpack(r, 2, r.n)
end
local FILLS = { exportItem = true, pushItem = true, pushItems = true }

---------------------------------------------------------------- the stand-in terminal
local function gone() error("The Menu Terminal is not connected", 0) end
local function tabOf(who, id, n)
  local t = TABS[who]
  if not t then return n or 1 end
  if t[id] == nil then
    local ok, v = pcall(R.getTab, who, id)            -- opened before this program started
    t[id] = ok and tonumber(v) or 1
  end
  return t[id]
end
local function standIn(x)
  local id, pre = x.id, x.id .. ":"
  local T, own = {}, {}
  local function widget(wid) for _, w in ipairs(x.lay or {}) do if w.id == wid then return w end end end
  local function touched() x.rev = x.rev + 1 end

  function own.setLayout(l)
    local copy = {}
    for k, v in pairs(l) do copy[k] = type(k) == "number" and type(v) == "table" and shallow(v) or v end
    x.lay = copy
    touched()
    if x.told then x.notice, x.told = nil, nil end
    push(id)
  end
  function own.setLayoutFor(who, l)       -- only there while the terminal has it, see __index
    if type(who) == "string" then who = { who } end
    local n = 0
    for _, p in pairs(who) do
      if ROUTE[p] == id then
        local copy = {}
        for k, v in pairs(l) do copy[k] = type(k) == "number" and type(v) == "table" and shallow(v) or v end
        x.mine = x.mine or {}
        x.mine[p] = copy
        touched(); push(id, { p })
        n = n + 1
      end
    end
    return n
  end
  function own.getLayout()
    local o = {}
    for k, v in pairs(x.lay or {}) do o[k] = type(k) == "number" and shallow(v) or v end
    return o
  end
  function own.getRevision() return x.rev end
  function own.update(wid, props)
    if wid == nil then
      x.lay = x.lay or {}
      for k, v in pairs(props) do if type(k) ~= "number" then x.lay[k] = v end end
      touched(); push(id)
      return true
    elseif type(wid) == "table" then
      local ok = true
      for k, v in pairs(wid) do if type(k) == "string" and not own.update(k, v) then ok = false end end
      return ok
    end
    local w = widget(wid)
    if not w then return false end
    for k, v in pairs(props) do if k ~= "id" and k ~= "_rev" then w[k] = v end end
    if w.type == "textbox" and props.text ~= nil or w.type == "tabs" and props.selected ~= nil then
      w._rev = (w._rev or 0) + 1
      if w.type == "tabs" then for _, who in ipairs(on(id)) do if TABS[who] then TABS[who][pre .. wid] = props.selected end end end
    end
    for _, m in pairs(x.mine or {}) do
      for _, v in ipairs(m) do if v.id == wid then for k, p in pairs(props) do if k ~= "id" and k ~= "_rev" then v[k] = p end end v._rev = w._rev end end
    end
    touched()
    if R and shown(id) then
      props = shallow(props)
      if w.type == "itemgrid" and props.search then props.search = pre .. props.search end
      return R.update(pre .. wid, props)
    end
    return true
  end
  function own.clear(wid, key)
    local w = widget(wid)
    if not w or key == "id" then return false end
    w[key] = nil
    touched(); push(id)
    return true
  end
  function own.getViewers() return on(id) end
  function own.getTab(who, tid)
    if ROUTE[who] ~= id then return nil end
    if not tid then for _, w in ipairs(x.lay or {}) do if w.type == "tabs" then tid = w.id or "tabs"; break end end end
    if not tid then return nil end
    return tabOf(who, pre .. tid)
  end
  function own.getText(who, wid)
    if not R or ROUTE[who] ~= id then return nil end
    return R.getText(who, pre .. wid)
  end
  function own.getSlots(wid, who) if R and shown(id) then return R.getSlots(pre .. wid, who) end end
  function own.getGridView(wid, who) if R and shown(id) then return R.getGridView(pre .. wid, who) end end
  function own.setItems(wid, items) if not R then return 0 end return R.setItems(pre .. wid, items) end
  function own.clearItems(wid) if R then return R.clearItems(pre .. wid) end end
  function own.refresh(wid) if R then return R.refresh(wid and pre .. wid or nil) end end
  function own.listGrid(wid)
    if R and shown(id) then return R.listGrid(pre .. wid) end
    return {}
  end
  -- While nobody looks at the app its grids are not on the terminal. Then a bridge, or the terminal itself, does the moving.
  local function gridSource(wid)
    local w = widget(wid)
    if not w then error("no itemgrid with id " .. tostring(wid), 0) end
    if not w.source then error("grid " .. wid .. " has no reachable source", 0) end
    return w.source, peripheral.hasType(w.source, "rs_bridge") or peripheral.hasType(w.source, "me_bridge")
  end
  function own.gridExtract(wid, item, n, slot)
    if not R then gone() end
    if slot then SLOT[slot] = { app = id, item = item.name, at = os.clock() } end
    if shown(id) then
      local ok, r = pcall(R.gridExtract, pre .. wid, item, n, slot)
      if ok or shown(id) then if not ok then error(r, 0) end return r end      -- the player can leave in between
    end
    local src, br = gridSource(wid)
    if not br then return 0 end
    local got, err = peripheral.call(src, "exportItem", RN, { name = item.name, nbtHash = item.nbtHash, count = n or 64, toSlot = slot })
    if not got and err then error(tostring(err), 0) end
    return tonumber(got) or 0
  end
  function own.gridInsert(wid, slot, n)
    if not R then gone() end
    local o = SLOT[slot]
    if o and o.app ~= id and os.clock() - o.at < 60 then return 0 end          -- another app is moving that
    if shown(id) then
      local ok, r = pcall(R.gridInsert, pre .. wid, slot, n)
      if ok or shown(id) then if not ok then error(r, 0) end return r end
    end
    local src, br = gridSource(wid)
    if not br then return R.pushItems(src, slot, n) end
    local got, err = peripheral.call(src, "importItem", RN, { fromSlot = slot, count = n or 64 })
    if not got and err then error(tostring(err), 0) end
    return tonumber(got) or 0
  end
  -- cc_menus 1.6.0: the same with a source instead of a grid, so it works whether or not anybody looks
  function own.extractFrom(src, item, n, slot)
    if not R then gone() end
    if slot then SLOT[slot] = { app = id, item = item.name, at = os.clock() } end
    return R.extractFrom(src, item, n, slot)
  end
  function own.insertInto(src, slot, n)
    if not R then gone() end
    local o = SLOT[slot]
    if o and o.app ~= id and os.clock() - o.at < 60 then return 0 end          -- another app is moving that
    return R.insertInto(src, slot, n)
  end
  function own.close(who)
    if not R then return end
    if who then if ROUTE[who] == id then return R.close(who) end
    else for _, p in ipairs(on(id)) do R.close(p) end end
  end
  if id == "storage" then
    function own.pullItems(from, slot, n, to)
      if not R then gone() end
      if to then SLOT[to] = { app = id, at = os.clock() } end
      return R.pullItems(from, slot, n, to)
    end
  else
    function own.list() return ownList(id) end
    function own.pullItems(...) if not R then gone() end local a = table.pack(...); return filling(id, function() return R.pullItems(table.unpack(a, 1, a.n)) end) end
  end
  return setmetatable(T, { __index = function(_, k)
    if k == "setLayoutFor" and not EACH then return nil end
    if (k == "extractFrom" or k == "insertInto") and not (R and R[k]) then return nil end
    if own[k] then return own[k] end
    if R and not R[k] then return nil end             -- lets apps ask whether this jar has a method
    return function(...) if not R then gone() end return R[k](...) end
  end, __name = "peripheral", name = NAME, type = "menu_terminal", types = { "menu_terminal", menu_terminal = true } })
end

---------------------------------------------------------------- what an app sees of the cable
local WALLSTUB = { run = function() while true do os.pullEvent("home_never") end end }
local GPUSTUB = setmetatable({}, { __index = function() return function() return 0, 0 end end })
local function cable(x)
  local id = x.id
  local P = setmetatable({}, { __index = peripheral })
  local function isT(n) return n == NAME end
  local function real(n) return n == NAME and RN or n end
  function P.getNames()
    local o, seen = {}, {}
    for _, n in ipairs(peripheral.getNames()) do     -- two modems on one computer list everything twice
      if n == RN then n = NAME end
      if not seen[n] and (isT(n) or not peripheral.hasType(n, "menu_terminal")) then o[#o + 1] = n end   -- other terminals are for other programs
      seen[n] = true
    end
    if not seen[NAME] then o[#o + 1] = NAME end
    return o
  end
  function P.isPresent(n) return isT(n) or peripheral.isPresent(n) end
  function P.hasType(n, t)
    if type(n) == "string" and isT(n) then return t == "menu_terminal" end
    return peripheral.hasType(n, t)
  end
  function P.getType(n)
    if type(n) == "string" and isT(n) then return "menu_terminal" end
    return peripheral.getType(n)
  end
  function P.getName(p) if p == x.T then return NAME end return peripheral.getName(p) end
  function P.getMethods(n) return peripheral.getMethods(real(n)) end
  function P.call(n, fn, ...)
    if isT(n) then
      local f = x.T[fn]
      if not f then error("No such method " .. tostring(fn), 0) end
      return f(...)
    end
    local a = table.pack(...)
    local touches = false
    for i = 1, a.n do if a[i] == NAME then a[i] = RN or NAME; touches = true end end
    if not touches then return peripheral.call(n, fn, ...) end
    if FILLS[fn] then
      if id == "storage" then
        local to = type(a[2]) == "table" and a[2].toSlot
        if to then SLOT[to] = { app = id, at = os.clock() } end
      else return filling(id, function() return peripheral.call(n, fn, table.unpack(a, 1, a.n)) end) end
    elseif fn == "importItem" and type(a[2]) == "table" then
      local f = a[2]
      if id ~= "storage" and not f.fromSlot then     -- "take everything" means everything of this app
        local sum, left = 0, f.count
        for s, it in pairs(ownList(id)) do
          if (not f.name or f.name == it.name) and (not left or left > 0) then
            local got, err = peripheral.call(n, fn, a[1], { name = it.name, fromSlot = s, count = math.min(it.count, left or it.count) })
            if not got then return got, err end
            sum = sum + got
            if left then left = left - got end
          end
        end
        return sum
      elseif f.fromSlot then
        local o = SLOT[f.fromSlot]
        if o and o.app ~= id and os.clock() - o.at < 60 then return 0 end
      end
    end
    return peripheral.call(n, fn, table.unpack(a, 1, a.n))
  end
  function P.wrap(n)
    if isT(n) then return x.T end
    local w = peripheral.wrap(n)
    if not w then return nil end
    local o = setmetatable({}, getmetatable(w))
    for k in pairs(w) do o[k] = function(...) return P.call(n, k, ...) end end
    return o
  end
  function P.find(t, filter)
    local out = {}
    for _, n in ipairs(P.getNames()) do
      if P.hasType(n, t) then local w = P.wrap(n); if not filter or filter(n, w) then out[#out + 1] = w end end
    end
    -- the apps keep their overview fresh for a wall; the home page shows their alerts from it, so there always is one for them
    if t == "tm_gpu" and #out == 0 and x.kit then return GPUSTUB end
    return table.unpack(out)
  end
  return P
end

---------------------------------------------------------------- running the apps
local function resume(t, ev)
  if t.dead or (t.filter ~= nil and t.filter ~= ev[1]) then return end
  local was = term.current()
  if t.win then term.redirect(t.win) end
  local r = table.pack(coroutine.resume(t.co, table.unpack(ev, 1, ev.n)))
  if t.win then t.win = term.current(); term.redirect(was) end
  if not r[1] then t.dead = true; t.err = r[2] else t.filter = r[2] end
  if coroutine.status(t.co) == "dead" then t.dead = true end
  if t.dead and t.done then t.done(t.err) end
end
local function task(fn, win, done)
  local t = { co = coroutine.create(fn), win = win, done = done }
  tasks[#tasks + 1] = t
  return t
end

local draw
local function state(x, st, color) if x.st ~= st then x.st, x.stColor = st, color; job("draw", draw) end end
local function launch(x)
  if x.task and not x.task.dead then return end
  x.again, x.mine = nil, nil
  local path = fs.combine(DIR, x.def.file)
  if not fs.exists(path) then return state(x, "File is gone", C.bad) end
  local f = fs.open(path, "r"); local code = f.readAll(); f.close()
  x.kit = code:find("panelkit", 1, true) ~= nil
  x.T = standIn(x)
  local env = setmetatable({}, { __index = _G })
  env.shell = setmetatable({ getRunningProgram = function() return path end }, { __index = shell })
  env.multishell = multishell
  env.peripheral = cable(x)
  local req, pkg = dofile("rom/modules/main/cc/require.lua").make(env, DIR)
  env.package = pkg
  env.require = function(name)
    if name == "menuwall" then return WALLSTUB end    -- the wall is drawn from here
    local first = pkg.loaded[name] == nil
    local m = req(name)
    if name == "panelkit" and first then
      local new, together = m.new, m.together
      m.new = function(o) o.terminal = nil; return new(o) end                  -- the terminal set for running alone doesn't count here
      m.together = function(list, limit) return together(list, math.min(limit or 40, 20)) end   -- a computer drops events over 256 waiting
    end
    return m
  end
  env.dofile = function(p) local fn, e = loadfile(p, nil, env); if not fn then error(e, 0) end return fn() end
  local fn, err = load(code, "@/" .. path, nil, env)
  if not fn then log(x.id .. ": " .. tostring(err)); return state(x, "Broken file", C.bad) end
  local w, h = term.getSize()
  x.began = os.clock()
  x.task = task(function() fn() end, window.create(term.current(), 1, 1, w, h, false), function(e)
    if x.filling then held, x.filling = false, nil end
    x.fails = os.clock() - x.began > 120 and 1 or (x.fails or 0) + 1
    local wait = x.fails > 3 and 60 or 5
    x.why = clean(e or "it ended")
    x.again = os.clock() + wait
    log(x.def.title .. " stopped: " .. x.why)
    state(x, "Stopped, retrying", C.bad)
    if shown(x.id) then
      x.notice, x.told = x.def.title .. " stopped. Starting it again...", true
      job(nil, function() push(x.id) end)
    end
  end)
  state(x, "Running", C.good)
  resume(x.task, { n = 0 })
end
local function halt(x)
  if x.task then x.task.dead = true end
  x.task, x.again, x.lay, x.mine, x.fails = nil, nil, nil, nil, 0
  x.rev = x.rev + 1
  for s, o in pairs(SLOT) do if o.app == x.id then SLOT[s] = nil end end
  if x.filling then held, x.filling = false, nil end
  state(x, "Turned off", C.dim)
end

-- apps that have a file. Looks again whenever the home page opens, so a new app shows up by itself.
local function find()
  local list, had = {}, #ORDER
  for _, d in ipairs(APPS) do list[#list + 1] = d end
  for _, d in ipairs(readTable(fs.combine(DIR, "homeapps.cfg")) or {}) do
    if type(d) == "table" and type(d.id) == "string" and d.id:find("^[%w_]+$") and d.id ~= "home" then list[#list + 1] = d end
  end
  for _, d in ipairs(list) do
    if not X[d.id] then
      local file = d.file or d.id .. ".lua"
      if fs.exists(fs.combine(DIR, file)) then
        X[d.id] = { id = d.id, rev = 0, st = cfg.off[d.id] and "Turned off" or "Starting", stColor = C.dim,
          def = { title = tostring(d.title or d.id):sub(1, 16), item = d.item or "computercraft:computer_advanced", tip = d.tip, file = file } }
        newRail(d.id)
        ORDER[#ORDER + 1] = d.id
      end
    end
  end
  return #ORDER > had
end

---------------------------------------------------------------- the home page
X.home = { id = "home", rev = 0, def = { title = "Home", item = "computercraft:computer_advanced" } }
newRail("home")
local msg, msgColor, msgAt = "", C.dim, nil
local IDLE = "Shift-click an app to turn it off or on"
local GPU
local function status(x)
  if x.st ~= "Running" then return x.st, x.stColor end
  for _, w in ipairs(x.lay or {}) do
    if w.id == "count" and type(w.text) == "string" and (w.text:find("alert") or w.text:find("add%-on")) then return w.text, w.color end
  end
  return "Running", C.good
end
local homeSig
draw = function()
  local n = #ORDER
  local cols = n > 10 and 3 or 2
  local rows = math.max(1, math.ceil(n / cols))
  local pitch = math.min(34, math.floor(140 / rows))
  local w = math.floor((244 - (cols - 1) * 4) / cols)
  local l = { title = "Home", showTitle = false, theme = "dark", width = 256, height = 192 }
  local function add(t) l[#l + 1] = t end
  add { type = "label", id = "title", x = 6, y = 6, text = "Home", color = C.gold }
  local up = 0
  for _, id in ipairs(ORDER) do if X[id].st == "Running" then up = up + 1 end end
  add { type = "label", id = "up", x = 130, y = 6, w = 120, align = "right", text = up .. " of " .. n .. " running", color = up == n and C.dim or C.warn }
  for i, id in ipairs(ORDER) do
    local x = X[id]
    local px, py = 6 + ((i - 1) % cols) * (w + 4), 19 + math.floor((i - 1) / cols) * pitch
    local st, color = status(x)
    local room = math.floor((w - 20) / 6)
    add { type = "button", id = "app_" .. id, x = px, y = py, w = w, h = pitch >= 31 and 20 or math.min(16, pitch - 2), item = x.def.item, text = x.def.title:sub(1, room),
      tooltip = { x.def.title, x.def.tip or st, x.def.tip and st or nil, x.why and x.st:find("Stopped") and x.why:sub(1, 60) or nil } }
    if pitch >= 27 then add { type = "label", id = "st_" .. id, x = px + 3, y = py + (pitch >= 31 and 21 or 17), w = w - 3, text = #st > 19 and st:sub(1, 17) .. ".." or st, color = color } end
  end
  if n == 0 then add { type = "label", x = 6, y = 40, w = 244, text = "No app files next to home.lua", color = C.warn } end
  add { type = "button", id = "s_open", x = 6, y = 161, w = 120, h = 14, text = cfg.open == "last" and "Opens: last app" or "Opens: this page", tooltip = "What a right-click on the terminal shows first" }
  if GPU then
    local i = cfg.idle == "home" and "Wall idle: Home" or cfg.idle == "off" and "Wall: off" or "Idle: " .. (X[cfg.idle] and X[cfg.idle].def.title:sub(1, 12) or "Home")
    add { type = "button", id = "s_idle", x = 130, y = 161, w = 120, h = 14, text = i, tooltip = { "What the wall shows while nobody has the menu open.", "Off: this program leaves the wall alone." } }
  end
  add { type = "label", id = "msg", x = 6, y = 179, w = 246, text = msg ~= "" and msg or IDLE, color = msg ~= "" and msgColor or C.dim }
  -- the icons carry the apps' state too, so their list is part of what can change
  local sig = textutils.serialize(l, { compact = true })
  if sig == homeSig then return end
  homeSig = sig
  X.home.lay = l
  X.home.rev = X.home.rev + 1
  push("home")
end
say = function(t, color)
  msg, msgColor, msgAt = t:sub(1, 41), color or C.good, os.clock()
  job("draw", draw)
end

---------------------------------------------------------------- who looks at what
local function deliver(id, ...) inbox[#inbox + 1] = { X[id], table.pack(...) } end
local function tell(id, who)      -- the app hears that this player opened it, and which tab their screen is on
  if id == "home" then return end
  deliver(id, "menu_open", NAME, who)
  for _, w in ipairs(X[id].lay or {}) do
    if w.type == "tabs" and w.id then
      local n = tabOf(who, id .. ":" .. w.id)
      if n ~= 1 then deliver(id, "menu_tab", NAME, w.id, who, n) end
      break
    end
  end
end
local function forget(id, who) if X[id].mine then X[id].mine[who] = nil end end
local function move(players, id)
  local go = {}
  for _, who in ipairs(players) do
    local from = ROUTE[who]
    if from and from ~= id then
      if from ~= "home" then forget(from, who); deliver(from, "menu_close", NAME, who) end
      ROUTE[who] = id
      go[#go + 1] = who
      if id ~= "home" then cfg.last[who] = id end
    end
  end
  if not EACH then SHARED = id end
  newRail(id)
  push(id)
  for _, who in ipairs(go) do tell(id, who) end
  if #go > 0 and id ~= "home" then save() end
end
local ask = {}                    -- player -> { id=, at= }: a switch that also moves others needs a second click
local function visit(who, id)
  local x, from = X[id], ROUTE[who]
  if not x or not from then return end
  if from == id then newRail(id); return push(id) end
  if id == "home" then find(); draw() end
  if id ~= "home" and not (x.task and not x.task.dead) then
    if cfg.off[id] then cfg.off[id] = nil; save() end
    launch(x)
  end
  if EACH then return move({ who }, id) end
  local others = {}
  for p in pairs(ROUTE) do if p ~= who then others[#others + 1] = p end end
  if #others > 0 and not (ask[who] and ask[who].id == id and os.clock() - ask[who].at < 8) then
    ask[who] = { id = id, at = os.clock() }
    local text = table.concat(others, ", "):sub(1, 20) .. (#others > 1 and " are" or " is") .. " in here too. Click again to switch for all"
    if from == "home" then say("Click again: it switches for " .. table.concat(others, ", "):sub(1, 14), C.warn)
    else X[from].notice, X[from].noticeAt = text, os.clock() end
    newRail(from)                 -- or their screen would take the second click for no change
    return push(from)
  end
  ask[who] = nil
  if X[from].notice then X[from].notice = nil end
  others[#others + 1] = who
  move(others, id)
end
local function opened(who)
  TABS[who] = TABS[who] or {}
  if find() then job("draw", draw) end
  local id = "home"
  if not EACH and next(ROUTE) then id = SHARED      -- joins whoever is there
  elseif cfg.open == "last" and X[cfg.last[who]] and X[cfg.last[who]].task then id = cfg.last[who] end
  ROUTE[who] = id
  if not EACH then SHARED = id end
  if id ~= "home" or EACH then push(id, EACH and { who } or nil) end
  tell(id, who)
  job("draw", draw)
end
local function closed(who)
  local id = ROUTE[who]
  ROUTE[who], TABS[who], ask[who] = nil, nil, nil
  if id and id ~= "home" then forget(id, who); deliver(id, "menu_close", NAME, who) end
  if not EACH and not next(ROUTE) then
    if X[SHARED] then X[SHARED].notice = nil end
    SHARED = "home"
    push("home")
  end
end

local function onButton(id, who, shift)
  local a = id:match("^app_(.+)$")
  if a and X[a] then
    if not shift then return visit(who, a) end
    if cfg.off[a] then
      cfg.off[a] = nil; save(); launch(X[a]); return say(X[a].def.title .. " is on")
    end
    if not (X[a].sure and os.clock() - X[a].sure < 8) then
      X[a].sure = os.clock()
      return say("Its rules stop too. Shift-click again", C.warn)
    end
    X[a].sure = nil
    if shown(a) then return say("Somebody is using it", C.warn) end
    cfg.off[a] = true; save(); halt(X[a])
    return say(X[a].def.title .. " is off", C.warn)
  elseif id == "s_open" then cfg.open = cfg.open == "last" and "home" or "last"; save(); draw()
  elseif id == "s_idle" then
    local l = railList(); l[#l + 1] = "off"
    local at = 1
    for i, v in ipairs(l) do if v == cfg.idle then at = i end end
    cfg.idle = l[at % #l + 1]; save(); draw(); os.queueEvent("home_wall")
  end
end

---------------------------------------------------------------- events
local heard, heardAt = {}, nil
local function route(ev)          -- returns true if every app may see this event as it is
  local kind, a, b, c, d = ev[1], ev[2], ev[3], ev[4], ev[5]
  if type(kind) ~= "string" or kind:sub(1, 5) ~= "menu_" then return true end
  if a ~= RN then return false end
  -- a computer that touches two modems of the same cable hears everything twice
  if heardAt ~= os.clock() then heard, heardAt = {}, os.clock() end
  local key = {}
  for i = 1, ev.n do key[i] = type(ev[i]) == "table" and tostring(ev[i].name) or tostring(ev[i]) end
  key = table.concat(key, "\0")
  if heard[key] then return false end
  heard[key] = true
  if kind == "menu_open" then job(nil, function() if ROUTE[b] then closed(b) end TABS[b] = {}; opened(b) end); return false
  elseif kind == "menu_close" then job(nil, function() closed(b) end); return false end
  local id, wid = tostring(b):match("^([%w_]+):(.*)$")
  if not id or not X[id] then return false end
  if id == "home" then
    if kind == "menu_button" then job(nil, function() onButton(wid, c, ev[6] == true) end)
    elseif kind == "menu_tab" and wid:sub(1, 4) == "rail" then
      local to = railList()[d]
      if to then job(nil, function() visit(c, to) end) end
    end
    return false
  end
  if kind == "menu_tab" and TABS[c] then TABS[c][b] = d end
  if kind == "menu_insert" then
    if type(d) == "number" then SLOT[d] = { app = id, item = type(ev[7]) == "table" and ev[7].name, at = os.clock() } end
  elseif ROUTE[c] ~= id then return false end       -- a late click from a page they left
  local e = table.pack(table.unpack(ev, 1, ev.n))
  e[2], e[3] = NAME, wid
  inbox[#inbox + 1] = { X[id], e }
  return false
end

local function connect()          -- true if the terminal changed
  local list, seen = {}, {}
  for _, n in ipairs(peripheral.getNames()) do if not seen[n] and peripheral.hasType(n, "menu_terminal") then list[#list + 1] = n; seen[n] = true end end
  table.sort(list)
  local pick
  for _, n in ipairs(list) do if n == (cfg.terminal or RN) then pick = n end end
  if not pick and not cfg.terminal then
    pick = #list == 1 and list[1] or nil
    if #list > 1 then             -- the one used before, else one no other program uses
      local free
      for _, n in ipairs(list) do
        local ok, l = pcall(peripheral.call, n, "getLayout")
        local mark = false
        for _, w in ipairs(ok and type(l) == "table" and l or {}) do if tostring(w.id):find("^home:rail") then mark = true end end
        if mark then pick = n; break end
        if ok and not free and l.title == nil or ok and l.title == "Menu Terminal" then free = free or n end
      end
      pick = pick or free
      if not pick then return false, "All Menu Terminals are in use. Pick one: home " .. list[1] end
    end
  end
  if pick and pick == RN and R then return false end
  if not pick then
    local had = R ~= nil
    R, RN = nil, nil
    return had, cfg.terminal and "Menu Terminal " .. cfg.terminal .. " is not on the cable" or "No Menu Terminal found. Put one next to this computer or on its cable."
  end
  R, RN, NAME = peripheral.wrap(pick), pick, pick
  EACH = R.setLayoutFor ~= nil
  return true
end
local function reconcile()        -- events can get lost; the terminal knows who is there
  if not R then return end
  local there = {}
  for _, who in ipairs(R.getViewers()) do there[who] = true end
  for who in pairs(ROUTE) do if not there[who] then closed(who) end end
  for who in pairs(there) do if not ROUTE[who] then opened(who) end end
end
local function net()
  sleep(0.5)
  local changed, why = connect()
  if not changed then return end
  if not R then
    log(why)
    for who in pairs(ROUTE) do closed(who) end
    return
  end
  log("Menu Terminal: " .. RN)
  for _, id in ipairs(ORDER) do if X[id].T then getmetatable(X[id].T).name = NAME end end
  SHARED = "home"
  homeSig = nil; draw()
  reconcile()
  inbox[#inbox + 1] = { nil, table.pack("peripheral", NAME) }
end

local function worker()
  while true do
    while #jobs > 0 do
      local j = table.remove(jobs, 1)
      if j.fn then
        local ok, err = pcall(j.fn)
        if not ok then log("home: " .. clean(err)) end
      end
    end
    os.pullEvent("home_job")
  end
end
local function ticks()
  local n = 0
  while true do
    sleep(1)
    n = n + 1
    for _, id in ipairs(ORDER) do
      local x = X[id]
      if x.again and os.clock() >= x.again then launch(x) end
      if x.noticeAt and os.clock() - x.noticeAt > 8 then x.noticeAt = nil; if x.notice then x.notice = nil; job(nil, function() push(id) end) end end
    end
    if msgAt and os.clock() - msgAt > 8 then msg, msgAt = "", nil end
    if shown("home") or n % 5 == 0 then job("draw", draw) end
    if n % 10 == 0 then
      job("check", reconcile)
      if (peripheral.find("tm_gpu") ~= nil) ~= (GPU ~= nil) then GPU = peripheral.find("tm_gpu"); os.queueEvent("home_wall") end
    end
  end
end

---------------------------------------------------------------- the wall
-- Shows what the first player looks at, side by side with others in the same app if the wall is wide enough.
local function wall()
  local ok, mw = pcall(require, "menuwall")
  if not ok then log("Wall off: " .. clean(mw)); while true do os.pullEvent("home_never") end end
  local cur = "home"
  local function target()
    local l = {}
    for who in pairs(ROUTE) do l[#l + 1] = who end
    table.sort(l)
    if cur ~= "home" and shown(cur) then return cur end       -- don't jump between two players
    for _, who in ipairs(l) do if ROUTE[who] ~= "home" then return ROUTE[who] end end
    if l[1] then return "home" end
    return X[cfg.idle] and cfg.idle or "home"
  end
  local function lay(who)          -- a player alone in an app is shown with the layout the app made for them
    local l, mine = on(cur), X[cur].mine
    return mine and mine[who or #l == 1 and l[1]] or X[cur].lay
  end
  local function seen(id, who)     -- reading what is not on the shown page only costs server time
    local tid, w
    for _, v in ipairs(lay(who) or {}) do
      if v.type == "tabs" and not tid then tid = v.id end
      if v.id == id then w = v end
    end
    if not who or not w or w.visible == false or ROUTE[who] ~= cur then return false end
    return not w.page or not tid or w.page == tabOf(who, cur .. ":" .. tid)
  end
  local view = {
    getRevision = function() cur = target(); return cur .. X[cur].rev end,
    getLayout = function() return lay() or { title = "", showTitle = false, theme = "dark", width = 256, height = 192 } end,
    getViewers = function() return on(cur) end,
    getTab = function(who) for _, w in ipairs(X[cur].lay or {}) do if w.type == "tabs" then return tabOf(who, cur .. ":" .. w.id) end end return 1 end,
    getText = function(who, id) return R and seen(id, who) and R.getText(who, cur .. ":" .. id) or nil end,
    getSlots = function(id, who) if R and seen(id, who) then return R.getSlots(cur .. ":" .. id, who) end end,
    getGridView = function(id, who) if R and seen(id, who) then return R.getGridView(cur .. ":" .. id, who) end end,
  }
  while true do
    GPU = peripheral.find("tm_gpu")
    if GPU and cfg.idle ~= "off" then
      pcall(GPU.refreshSize); sleep(0.3); pcall(GPU.setSize, 64)
      local wide = GPU.getSize() >= 512
      local ok2, err = pcall(parallel.waitForAny,
        function() mw.run(view, GPU, { icons = "icons", interval = 0.5, split = wide }) end,
        function() os.pullEvent("home_wall") end)
      if not ok2 then log("Wall: " .. clean(err)); sleep(5) end
    else os.pullEvent("home_wall") end
  end
end

---------------------------------------------------------------- start
log("home " .. VERSION)
do
  local ok, why = connect()
  if not ok then
    printError(why)
    print("Waiting for it...")
    repeat os.pullEvent("peripheral"); sleep(0.5) until connect()
  end
end
GPU = peripheral.find("tm_gpu")
find()
task(worker); task(ticks); task(wall)
job(nil, function()
  homeSig = nil; draw()
  reconcile()
  log("Ready on " .. RN .. ". Right-click it.")
  if not EACH then log("Players share one app at a time until the next cc_menus jar is in.") end
end)
for _, id in ipairs(ORDER) do if not cfg.off[id] then launch(X[id]) end end
for i = 1, 3 do resume(tasks[i], { n = 0 }) end

while true do
  local ev = table.pack(os.pullEventRaw())
  if ev[1] == "terminate" then
    if R then pcall(R.setLayout, { title = "Home", width = 176, height = 60, { type = "label", x = 8, y = 20, w = 160, text = "The home program was stopped. Run home on the computer." } }) end
    error("Terminated", 0)
  end
  if ev[1] == "peripheral" or ev[1] == "peripheral_detach" then job("net", net) end
  if route(ev) then for i = 1, #tasks do resume(tasks[i], ev) end end
  local guard = 0
  while #inbox > 0 and guard < 200 do
    guard = guard + 1
    local m = table.remove(inbox, 1)
    if not m[1] then for i = 1, #tasks do resume(tasks[i], m[2]) end
    elseif m[1].task then resume(m[1].task, m[2]) end
  end
  for i = #tasks, 1, -1 do if tasks[i].dead then table.remove(tasks, i) end end
end

-- ars: watch and control Ars Nouveau from a Menu Terminal (cc_menus). Right-click the terminal to open it.
--   ars                    run it
--   ars menu_terminal_1    run it on that Menu Terminal (remembered)
--   ars startup            run it, and start it whenever this computer boots
-- Needs panelkit.lua and menuwall.lua next to it, and the CC Machines add-on on the server (without it only the
-- storage lectern tab works). Every block must be on the computer's cable (wired modem on it, right-clicked).
local VERSION = "1.0.0"
local DIR = fs.getDir(shell.getRunningProgram())
local K = require("panelkit")
local C, NIL, fit, short = K.C, K.NIL, K.fit, K.short

local SAVE = fs.combine(DIR, "ars.sys")
local cfg = K.load(SAVE, {})
for k, v in pairs { lo = 10, hi = 30, warn = 10, chat = true, hold = false } do if cfg[k] == nil then cfg[k] = v end end
cfg.names = cfg.names or {}       -- peripheral name -> the player's own name for it
cfg.off = cfg.off or {}           -- turned off here
cfg.auto = cfg.auto or {}         -- pauses when source runs low
cfg.held = cfg.held or {}         -- paused by that rule
cfg.again = cfg.again or {}       -- brazier -> { ritual=, extras = {item, ...} } to start over when it ends
cfg.feed = cfg.feed or {}         -- imbuement chamber or apparatus -> item it is kept busy with
cfg.every = cfg.every or {}       -- turret without a timer -> seconds between casts
cfg.aim = cfg.aim or {}           -- rotating turret -> { x, y, z, name }
cfg.spots = cfg.spots or {}       -- saved places to aim at: { {x, y, z, name}, ... }
local function save() K.save(SAVE, cfg) end

local arg1 = ...
if arg1 == "startup" then
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone. Add this line to it: shell.run(\"bg ars\")")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "ars") .. '")\n'); f.close()
    print("ars will start on boot")
  end
elseif arg1 then cfg.terminal = arg1; save() end

local app = K.new { id = "ars", title = "Ars Nouveau", width = 256, height = 192, terminal = cfg.terminal, msgPx = 246 }
local function say(t, c) app:say(t, c) end
-- The lectern tab has real slots. If they came and went with the tab, the menu would reopen each time, so they always go along.
function app:flush()
  self.tab["\0lectern"] = 6
  local ok, err = pcall(getmetatable(self).flush, self)
  self.tab["\0lectern"] = nil
  if not ok then error(err, 0) end
end

---------------------------------------------------------------- devices
local DEV, ORDER = {}, {}         -- by peripheral name; sorted names
local TAB = { source = 2, ritual = 3, turret = 4, work = 5 }
local MODS = { ars_nouveau = 1, ars_additions = 1, ars_elemental = 1, ars_technica = 1, ars_controle = 1, ars_elemancy = 1, ars_creo = 1, ars_ocultas = 1, starbunclemania = 1 }
local KINDS = {                   -- kind = { tab, rank in the list }
  jar = { "source", 1 }, relay = { "source", 2 }, link = { "source", 3 },
  brazier = { "ritual", 1 },
  turret = { "turret", 1 }, detector = { "turret", 2 }, sensor = { "turret", 3 }, rune = { "turret", 4 },
  drygmy = { "work", 1 }, sprig = { "work", 2 }, wixie = { "work", 3 }, imbue = { "work", 4 }, apparatus = { "work", 5 }, scribe = { "work", 6 },
  melder = { "work", 7 }, diffuser = { "work", 8 }, potion = { "work", 9 }, mob = { "work", 10 }, other = { "work", 11 },
}
local EVERY = { "jar", "brazier", "drygmy", "sprig", "wixie", "imbue", "apparatus", "scribe", "turret" }  -- shown on the overview, in this order (jars as a sum)
local OV = {}
for i, k in ipairs(EVERY) do OV[k] = i end

local function labelOf(d) return cfg.names[d.name] or d.label end
local function call(d, fn, ...)
  local r = table.pack(pcall(peripheral.call, d.name, fn, ...))
  if not r[1] then return nil, K.err(r[2]) end
  local v = r[2]
  if type(v) == "table" and v.ok == false then return nil, tostring(v.error) end
  return v == nil and true or v
end
-- which kind a block is, told by its functions and status, so add-on blocks work too
local function kindOf(id, m, s)
  if m.startRitual then return "brazier" elseif m.cast then return "turret" elseif m.setDetector then return "detector"
  elseif m.listItems or id:find("storage_lectern") then return "lectern" elseif m.getNeeded then return "scribe"
  elseif id:find("sourcelink") then return "link" elseif s.maxDistance or id:find("relay") then return "relay"
  elseif s.hasWixie ~= nil then return "wixie" elseif s.bonus then return "drygmy" elseif s.mood then return "sprig"
  elseif id:find("imbuement") then return "imbue" elseif id:find("enchanting_apparatus") then return "apparatus"
  elseif s.source then return "jar" elseif s.effects then return "potion" elseif s.ticksLeft then return "diffuser"
  elseif id:find("potion_melder") then return "melder" elseif s.charged ~= nil then return "rune"
  elseif s.onResolve ~= nil then return "sensor" elseif id:find("mob_jar") then return "mob" end
  return "other"
end
local function read(list)         -- fresh status of these devices, side by side
  local jobs = {}
  for _, d in ipairs(list) do
    if d.m.getStatus then jobs[#jobs + 1] = function()
      local ok, s = pcall(peripheral.call, d.name, "getStatus")
      if ok and type(s) == "table" then d.s, d.seen = s, true end
      if d.kind == "scribe" then local n = call(d, "getNeeded"); d.needed = type(n) == "table" and n or {} end
    end end
  end
  K.together(jobs)
end

local function scan()
  local seen, fresh, changed = {}, {}, false
  for _, name in ipairs(peripheral.getNames()) do
    local t = peripheral.getType(name)
    local mod = t and t:match("^([%w_]+):")
    if t and (MODS[mod] or peripheral.hasType(name, "ars_nouveau")) then
      seen[name] = true
      if not DEV[name] or DEV[name].type ~= t then
        local m = {}
        for _, fn in ipairs(peripheral.getMethods(name) or {}) do m[fn] = true end
        fresh[#fresh + 1] = { name = name, type = t, m = m, s = {} }
      end
    end
  end
  for name in pairs(DEV) do if not seen[name] then DEV[name] = nil; changed = true end end
  read(fresh)
  local count = {}
  for _, d in ipairs(fresh) do
    changed = true
    d.kind = kindOf(d.type, d.m, d.s)
    d.bare = not d.m.getStatus            -- the CC Machines add-on isn't there
    local k = KINDS[d.kind]
    d.tab, d.rank = k and TAB[k[1]] or 6, k and k[2] or 1
    d.icon = d.type
    d.endless = d.type:find("creative") ~= nil
    DEV[d.name] = d
  end
  if changed then
    ORDER = {}
    for name in pairs(DEV) do ORDER[#ORDER + 1] = name end
    table.sort(ORDER, function(a, b)
      local as, an = a:match("^(.-)(%d*)$"); local bs, bn = b:match("^(.-)(%d*)$")
      if as ~= bs then return as < bs end
      return (tonumber(an) or 0) < (tonumber(bn) or 0)
    end)
    local many = {}
    for _, n in ipairs(ORDER) do local t = DEV[n].type; many[t] = (many[t] or 0) + 1 end
    for _, n in ipairs(ORDER) do
      local d = DEV[n]
      count[d.type] = (count[d.type] or 0) + 1
      d.base = K.words(d.type):gsub(" Spell Turret", " Turret")
      d.label = d.base .. (many[d.type] > 1 and " " .. count[d.type] or "")
    end
  end
  return changed
end
local function all(kind) local o = {}; for _, n in ipairs(ORDER) do if not kind or DEV[n].kind == kind then o[#o + 1] = DEV[n] end end return o end
-- "sure" = Ars blocks are here but the add-on isn't, "maybe" = nothing to tell it by, nil = fine
local function missing()
  local any = false
  for _, d in pairs(DEV) do
    if not d.bare then return nil end
    any = true
  end
  if any then return "sure" end
  for _, k in ipairs { "enderio_machine", "mi_machine", "mgu_machine", "rftools_machine", "xnet", "supplementaries" } do
    if K.names(k)[1] then return "none" end
  end
  return "maybe"
end
local WHY = {
  sure = "The CC Machines add-on isn't on the server, so Ars blocks can't be controlled. The Storage tab works now.",
  maybe = "No Ars Nouveau blocks found. Either the CC Machines add-on isn't on the server, or no block has a red wired modem on it.",
  none = "No Ars Nouveau blocks found. Put a wired modem on each block, right-click it so it lights red, and join it to this computer with cable.",
}

---------------------------------------------------------------- source
local function pct(x) return math.floor((tonumber(x) or 0) * 100 + 0.5) .. "%" end
local function tank()             -- all jars together; an ender jar's content is the same in each of them, so it counts once
  local have, max, n, endless, ender = 0, 0, 0, false, false
  for _, d in pairs(DEV) do
    local s = d.kind == "jar" and d.s.source
    if s and not (ender and d.type:find("ender_source")) then
      if d.type:find("ender_source") then ender = true end
      if d.endless then endless = true else have, max = have + (s.stored or 0), max + (s.capacity or 0) end
      n = n + 1
    end
  end
  return { have = have, max = max, n = n, fill = endless and 1 or max > 0 and have / max or 0, endless = endless }
end
local track = {}
local function sample()
  local t, now = tank(), os.clock()
  if track.n ~= t.n then track = { n = t.n } end
  if #track == 0 or now - track[#track][1] >= 1 then track[#track + 1] = { now, t.have } end
  while #track > 2 and now - track[1][1] > 60 do table.remove(track, 1) end
end
local function perMinute()
  local a, b = track[1], track[#track]
  if not a or b[1] - a[1] < 8 then return nil end
  return (b[2] - a[2]) / (b[1] - a[1]) * 60
end

---------------------------------------------------------------- rituals: what they burn and which ones can wreck something
local A = "ars_nouveau:"
local TAKES = {
  [A .. "ritual_animal_summon"] = { "minecraft:amethyst_shard" }, [A .. "ritual_awakening"] = { "minecraft:writable_book" },
  [A .. "ritual_challenge"] = { "minecraft:emerald" }, [A .. "ritual_cloudshaping"] = { "minecraft:gunpowder", "minecraft:lapis_block" },
  [A .. "ritual_conjure_island_desert"] = { A .. "source_gem", "terracotta" }, [A .. "ritual_conjure_island_plains"] = { A .. "source_gem", A .. "frostaya_pod" },
  [A .. "ritual_flowering"] = { A .. "source_gem", "minecraft:sand", "minecraft:red_sand" },
  [A .. "ritual_forestation"] = { A .. "source_gem", "minecraft:brown_mushroom", "minecraft:glow_berries" },
  [A .. "ritual_overgrowth"] = { "minecraft:bone_block" }, [A .. "ritual_sanctuary"] = { "minecraft:rotten_flesh" },
  [A .. "ritual_warping"] = { "warp_scroll" }, [A .. "ritual_wilden_summon"] = { A .. "wilden_spike", A .. "wilden_horn", A .. "wilden_wing" },
  ["ars_elemental:ritual_archwood_forest"] = { A .. "source_gem", "_pod" }, ["ars_elemental:ritual_archwood_forestation"] = { A .. "source_gem", "_sapling" },
  ["ars_elemental:ritual_attraction"] = { A .. "earth_essence" }, ["ars_elemental:ritual_repulsion"] = { "minecraft:bone" },
  ["ars_elemental:ritual_squirrels"] = { "minecraft:gold_block" }, ["ars_elemental:ritual_tesla_coil"] = { A .. "air_essence" },
}
for _, id in ipairs { "binding", "burrowing", "containment", "disintegration", "fertility", "flight", "gravity", "harvest", "moonfall", "restoration", "sunrise" } do TAKES[A .. "ritual_" .. id] = {} end
for _, id in ipairs { "detection", "pollination" } do TAKES["ars_elemental:ritual_" .. id] = {} end
local HINT = {
  [A .. "ritual_warping"] = "Needs an inscribed Warp Scroll", [A .. "ritual_scrying"] = "Needs a block to look for",
  ["ars_additions:ritual_locate_structure"] = "Needs the structure's items",
  ["ars_additions:ritual_chunk_loading"] = "A player must stand within 5 blocks, and not have too many chunks loaded already",
}
local CARE = {
  [A .. "ritual_burrowing"] = "digs four holes to bedrock", [A .. "ritual_challenge"] = "starts a raid in a village", [A .. "ritual_wilden_summon"] = "summons Wilden, the boss breaks blocks",
  [A .. "ritual_conjure_island_desert"] = "replaces the land around it", [A .. "ritual_conjure_island_plains"] = "replaces the land around it",
  ["ars_elemental:ritual_archwood_forest"] = "replaces the land around it", ["ars_elemental:ritual_tesla_coil"] = "calls lightning around it",
}
local function ritualName(id) return K.pretty((tostring(id):gsub("ritual_", ""))) end
local function isTablet(name) return name:find(":ritual_") ~= nil and name ~= A .. "ritual_brazier" end
local function matches(name, want)
  for _, w in ipairs(want) do if name == w or not w:find(":") and name:sub(-#w) == w then return true end end
  return false
end

---------------------------------------------------------------- state and switching
local function isOn(d)
  if d.kind == "turret" and d.s.enabled == nil then return not (cfg.off[d.name] or cfg.held[d.name]) end
  return d.s.enabled ~= false
end
-- Sourcelinks have an off flag too, but Ars Nouveau 5.14 only stops their spinning with it, so it isn't offered.
local function canSwitch(d)
  if d.bare or d.kind == "link" then return false end
  return d.s.enabled ~= nil or d.kind == "turret" and cfg.every[d.name] ~= nil
end
local function setOn(d, on)
  if d.s.enabled ~= nil then
    local ok, err = call(d, "setEnabled", on)
    if not ok then return nil, err end
    d.s.enabled = on
  end
  return true
end
local function power(d, on)       -- by hand: remembered
  local ok, err = setOn(d, on)
  if not ok then return nil, err end
  cfg.off[d.name] = not on or nil
  cfg.held[d.name] = nil
  return true
end
local function powerMany(list, on)
  local n, bad, jobs = 0, nil, {}
  for _, d in ipairs(list) do jobs[#jobs + 1] = function() local ok, err = power(d, on); if ok then n = n + 1 else bad = err end end end
  K.together(jobs); save()
  return n, bad
end

local function secs(t) return (string.format("%.1f", t):gsub("%.0$", "")) .. "s" end
local function interval(d)        -- seconds between casts, or nil
  if d.m.setInterval then return (tonumber(d.s.interval) or 0) / 20 end
  return cfg.every[d.name]
end
-- waiting for source for a while, not just between two sips
local function dry(d)
  local s, now = d.s, nil
  if not isOn(d) then now = false
  elseif d.kind == "brazier" then now = s.ritual and s.ritual.running and s.ritual.needsSource
  elseif d.kind == "drygmy" then now = s.needsSource
  elseif d.kind == "imbue" then now = s.recipe ~= nil and not s.crafting and (s.source or {}).stored ~= nil end
  if not now then d.drySince = nil; return false end
  d.drySince = d.drySince or os.clock()
  return os.clock() - d.drySince > 8
end
local again = {}                  -- brazier -> why it can't start over
local function stateOf(d)
  local s, k = d.s, d.kind
  if k ~= "lectern" and d.bare then return "Needs the add-on", C.warn end
  if canSwitch(d) and not isOn(d) then return cfg.held[d.name] and "Paused, low source" or "Off", C.bad end
  if k == "jar" then
    if d.endless then return "Endless", C.good end
    local f = (s.source or {}).capacity and s.source.stored / math.max(1, s.source.capacity) or 0
    return pct(f) .. " full", f < 0.1 and C.warn or C.good
  elseif k == "relay" then return s.to and s.from and "Passing on" or s.to and "Sends" or s.from and "Collects" or "Works", C.good
  elseif k == "link" then local q = s.source or {}; return short(q.stored) .. " to hand over", q.stored == q.capacity and C.warn or C.good
  elseif k == "brazier" then
    local r = s.ritual
    if not r then return again[d.name] or cfg.again[d.name] and "Starting over" or "Empty", again[d.name] and C.warn or C.dim end
    if r.running then if dry(d) then return "Needs source", C.warn end return "Running", C.good end
    if r.done then return "Done", C.dim end
    return r.canStart and "Ready to start" or "Can't start yet", r.canStart and C.gold or C.warn
  elseif k == "turret" then
    if not s.spell then return "No spell", C.warn end
    local t = interval(d)
    return t and t > 0 and "Every " .. secs(t) or "Ready", C.good
  elseif k == "detector" then
    if not s.target then return "Not linked", C.warn end
    local on = (s.powered == true) ~= (s.inverted == true)
    return on and "Signal on" or "Signal off", on and C.good or C.dim
  elseif k == "sensor" then return "Listening", C.good
  elseif k == "rune" then return not s.spell and "No spell" or s.charged and "Charged" or "Charging", not s.spell and C.warn or C.good
  elseif k == "drygmy" then
    if s.animals == 0 then return "No animals near", C.warn end
    if dry(d) then return "Needs source", C.warn end
    return pct(s.progress) .. " to loot", C.good
  elseif k == "sprig" then return "Mood " .. short(s.mood), (s.mood or 0) > 0 and C.good or C.warn
  elseif k == "wixie" then
    if not s.hasWixie then return "No wixie", C.warn end
    if s.needsPotionStorage then return "Needs a potion jar", C.warn end
    return s.craft and s.craft.output and "Making things" or "Nothing to make", s.craft and s.craft.output and C.good or C.dim
  elseif k == "imbue" then
    if s.crafting then return "Imbuing", C.good end
    if s.recipe then return dry(d) and "Needs source" or "Starting", dry(d) and C.warn or C.good end
    return s.item and "Done" or "Empty", s.item and C.gold or C.dim
  elseif k == "apparatus" then return s.crafting and "Enchanting" or s.item and "Done" or "Empty", s.crafting and C.good or s.item and C.gold or C.dim
  elseif k == "scribe" then return s.crafting and "Writing" or s.recipe and "Waiting for items" or "Idle", s.crafting and C.good or s.recipe and C.gold or C.dim
  elseif k == "potion" then return (s.amount or 0) == 0 and "Empty" or pct(s.amount / math.max(1, s.capacity or 1)) .. " full", (s.amount or 0) == 0 and C.dim or C.good
  elseif k == "diffuser" then return not s.jar and "Not linked" or (s.ticksLeft or 0) > 0 and "Working" or "Out of potion", (s.ticksLeft or 0) > 0 and C.good or C.warn
  elseif k == "melder" then return s.to and #(s.from or {}) > 0 and "Melding" or "Not linked", s.to and #(s.from or {}) > 0 and C.good or C.warn
  elseif k == "mob" then return s.mob and s.mob.name or "Empty", s.mob and C.good or C.dim end
  return s.enabled == nil and "" or "On", C.good
end

---------------------------------------------------------------- moving items: storage <-> the terminal's buffer <-> the block
local STORE = { "chest", "barrel", "drawer", "shulker", "crate", "vault", "storage", "repository" }
local function stores()
  local out = {}
  for _, k in ipairs { { "rs_bridge", "RS" }, { "me_bridge", "AE2" } } do
    local l = K.names(k[1])
    for i, n in ipairs(l) do out[#out + 1] = { name = n, kind = "bridge", text = k[2] .. (#l > 1 and " " .. i or "") } end
  end
  for _, d in ipairs(all("lectern")) do if not d.bare then out[#out + 1] = { name = d.name, kind = "lectern", text = labelOf(d) } end end
  for _, n in ipairs(K.names("inventory")) do
    if n ~= app.TN and not (DEV[n] and DEV[n].kind ~= "other") then
      local t = peripheral.getType(n) or ""
      for _, w in ipairs(STORE) do if t:find(w) then out[#out + 1] = { name = n, kind = "chest", text = K.pretty(n) }; break end end
    end
  end
  local at = 1
  for i, s in ipairs(out) do if s.name == cfg.store then at = i end end
  return out, at
end
local function store() local l, at = stores(); return l[at] end
local ERR = { NOT_CONNECTED = "The bridge isn't connected to its network", INVENTORY_NOT_FOUND = "The bridge can't reach the Menu Terminal. Is it on the cable?" }
local function ask(name, fn, ...)
  local ok, r, err = pcall(peripheral.call, name, fn, ...)
  if not ok then return nil, K.err(r) end
  if r == nil or err ~= nil then return nil, ERR[tostring(err)] or tostring(err or "No answer from the storage") end
  return r
end
local function buffer()
  local ok, l = pcall(app.T.list)
  return ok and l or {}
end
local function slotsOf(name) local o = {}; for s, it in pairs(buffer()) do if it.name == name then o[#o + 1] = s end end table.sort(o) return o end
-- up to n of an item into the buffer. Returns how many, or nil and why.
local function fetch(item, n)
  local st = store()
  if not st then return nil, "No storage on the cable. Drop the item on the grid instead." end
  if st.kind == "bridge" then return ask(st.name, "exportItem", app.TN, { name = item.name, nbtHash = item.nbtHash, count = n }) end
  if st.kind == "lectern" then return ask(st.name, "pushItem", app.TN, item.name, n) end
  local l, err = ask(st.name, "list")
  if not l then return nil, err end
  local got = 0
  for slot, it in pairs(l) do
    if got >= n then break end
    if it.name == item.name then local k = ask(app.TN, "pullItems", st.name, slot, n - got); got = got + (k or 0) end
  end
  return got
end
-- everything in the buffer back to storage, or to the player if storage won't have it
local function putBack(who)
  local st, moved = store(), 0
  for slot, it in pairs(buffer()) do
    local n
    if st and st.kind == "bridge" then n = ask(st.name, "importItem", app.TN, { name = it.name, count = it.count })
    elseif st and st.kind == "lectern" then n = ask(st.name, "pullItem", app.TN, slot)
    elseif st then n = ask(app.TN, "pushItems", st.name, slot) end
    moved = moved + (n or 0)
  end
  if who then for slot in pairs(buffer()) do pcall(app.T.givePlayer, who, slot) end end
  return moved
end
-- one item from a buffer slot into the block
local function put(d, slot)
  if d.kind == "brazier" then return call(d, "addItem", app.TN, slot) end
  local n, err = ask(app.TN, "pushItems", d.name, slot, 1)
  if n == 0 then
    return nil, d.kind == "imbue" and "Not empty, or it can't imbue that" or d.kind == "apparatus" and "No recipe for that with these pedestals, too little source, or it's busy" or labelOf(d) .. " doesn't take that now"
  end
  return n, err
end
local function send(d, item, n)
  local got, err = fetch(item, n)
  if not got then return nil, err end
  if got == 0 then return nil, "No " .. K.pretty(item.name) .. " left in storage" end
  local done = 0
  for _, slot in ipairs(slotsOf(item.name)) do
    while done < got and buffer()[slot] do
      local ok, why = put(d, slot)
      if not ok then err = why; break end
      done = done + 1
    end
    if err then break end
  end
  return done > 0 and done or nil, err
end
local function takeOut(d)         -- what lies in a chamber, apparatus or pedestal, into storage
  if not store() then return nil, "No storage on the cable" end
  local n, err = ask(app.TN, "pullItems", d.name, 1)
  if not n then return nil, err end
  return n
end
local function holds(d) return not d.bare and d.m.pushItems ~= nil and (d.kind == "imbue" or d.kind == "apparatus" or d.type:find("pedestal") ~= nil) end

---------------------------------------------------------------- things that run by themselves
local function chat(text)
  local n = cfg.chat and K.names("chat_box")[1]
  if n then pcall(peripheral.call, n, "sendMessage", text, { prefix = "Ars Nouveau" }) end
end
-- low source pauses what has Auto on
local function sourceRule()
  local t = tank()
  if t.n == 0 or t.max == 0 and not t.endless then return end
  local fill, moved = t.fill * 100, {}
  for name in pairs(cfg.auto) do
    local d = DEV[name]
    if d and canSwitch(d) then
      if fill <= cfg.lo and isOn(d) and not cfg.held[name] then
        if setOn(d, false) then cfg.held[name] = true; moved[#moved + 1] = "Paused " .. labelOf(d) end
      elseif fill >= cfg.hi and cfg.held[name] and not cfg.off[name] then
        if setOn(d, true) then cfg.held[name] = nil; moved[#moved + 1] = "Resumed " .. labelOf(d) end
      end
    end
  end
  if #moved > 0 then save(); chat(moved[1] .. (#moved > 1 and " and " .. #moved - 1 .. " more" or "") .. ", source at " .. math.floor(fill) .. "%") end
end
-- a redstone change next to a block switches it as well; "Keep things off" sets it back
local function holdRule()
  if not cfg.hold then return end
  for _, set in ipairs { cfg.off, cfg.held } do
    for name in pairs(set) do local d = DEV[name]; if d and d.s.enabled == true and canSwitch(d) then setOn(d, false) end end
  end
end
local function repeatRituals()
  for name, a in pairs(cfg.again) do
    local d = DEV[name]
    if d and d.seen and isOn(d) and os.clock() >= (d.retry or 0) then
      local r = d.s.ritual
      local why
      if not r then
        local ok, err = send(d, { name = a.ritual }, 1)
        if not ok then why = err else read { d }; r = d.s.ritual end
      end
      if r and not r.running and not r.done and r.id == a.ritual then
        local have = {}
        for _, it in ipairs(r.burned or {}) do have[it.name] = (have[it.name] or 0) + (it.count or 1) end
        for _, want in ipairs(a.extras) do
          if (have[want] or 0) > 0 then have[want] = have[want] - 1
          elseif not why then local ok, err = send(d, { name = want }, 1); if not ok then why = err end end
        end
        if not why then local ok, err = call(d, "startRitual"); if not ok then why = err end end
      end
      if why then
        putBack()
        d.retry = os.clock() + 30
        if not again[name] then chat(labelOf(d) .. " can't start over: " .. why) end
      end
      again[name] = why
    elseif d and not isOn(d) then again[name] = nil end
  end
end
local feeding = {}
local function feedMachines()
  for name, item in pairs(cfg.feed) do
    local d = DEV[name]
    if d and d.seen and os.clock() >= (d.retry or 0) and not d.s.crafting and not (d.kind == "imbue" and d.s.recipe) then
      local why
      if d.s.item then
        local n, err = takeOut(d)
        if n and n > 0 then putBack(); if next(buffer()) then why = "Storage is full" end else why = err or "Can't take the result out" end
      end
      if not why then local ok, err = send(d, { name = item }, 1); if not ok then why = err; putBack() end end
      if why then d.retry = os.clock() + 20 end
      feeding[name] = why
    end
  end
end
local function rules()
  local list, got = all("jar"), {}
  for _, d in ipairs(list) do got[d.name] = true end
  for _, set in ipairs { cfg.auto, cfg.again, cfg.feed, cfg.hold and cfg.off or {}, cfg.held } do
    for name in pairs(set) do if DEV[name] and not got[name] then got[name] = true; list[#list + 1] = DEV[name] end end
  end
  read(list); sample()
  sourceRule(); holdRule(); repeatRituals(); feedMachines()
end
-- casts for turrets that have no timer of their own
local function caster()
  local last = {}
  while true do
    sleep(0.25)
    local jobs = {}
    for name, every in pairs(cfg.every) do
      local d = DEV[name]
      if d and every > 0 and isOn(d) and os.clock() - (last[name] or 0) >= every then
        last[name] = os.clock()
        jobs[#jobs + 1] = function() pcall(peripheral.call, name, "cast") end
      end
    end
    K.together(jobs)
  end
end

---------------------------------------------------------------- the panes
local PANES = {}                  -- by tab: { pane, sel=, view="info"|"items"|"aim", from=, opt= }
local function bar(l, have, max, text, color) l[#l + 1] = { bar = max > 0 and have / max or 0, text = text, color = color } end
local function at(p) return p and p.x .. " " .. p.y .. " " .. p.z or "nothing" end
local function autoLine(l, d) l[#l + 1] = { opt = true, act = "auto", text = "On low source: " .. (cfg.auto[d.name] and "stop" or "go"), tip = { "Stop: pauses it when all jars together are below " .. cfg.lo .. "%,", "and starts it again at " .. cfg.hi .. "%. Change that on the last tab." } } end
local function count(list)        -- { {name, n}, ... } in order of first appearance
  local by, out = {}, {}
  for _, it in ipairs(list or {}) do
    local e = by[it.name]
    if not e then e = { it.name, 0 }; by[it.name] = e; out[#out + 1] = e end
    e[2] = e[2] + (it.count or 1)
  end
  return out
end
local function itemText(it) return (it.count or 1) > 1 and it.count .. " " .. (it.displayName or K.pretty(it.name)) or it.displayName or K.pretty(it.name) end
local INFO = {}
function INFO.jar(d, l)
  local s = d.s.source or {}
  if d.endless then l[1] = { text = "Never runs out", color = C.good }
  else bar(l, s.stored or 0, s.capacity or 0, short(s.stored) .. " of " .. short(s.capacity), 0x9B59D0) end
end
function INFO.relay(d, l)
  local s = d.s.source or {}
  if s.capacity then bar(l, s.stored or 0, s.capacity, short(s.stored) .. " of " .. short(s.capacity), 0x9B59D0) end
  l[#l + 1] = { text = "From " .. at(d.s.from), color = d.s.from and C.text or C.dim }
  l[#l + 1] = { text = "To " .. at(d.s.to), color = d.s.to and C.text or C.dim }
  if s.transferRate then l[#l + 1] = { text = "Up to " .. short(s.transferRate) .. "/s", color = C.dim } end
  l[#l + 1] = { text = "Reach " .. tostring(d.s.maxDistance or "?") .. " blocks", color = C.dim, tip = "Link it with a Dominion Wand" }
end
function INFO.link(d, l)
  local s = d.s.source or {}
  bar(l, s.stored or 0, s.capacity or 0, short(s.stored) .. " of " .. short(s.capacity), 0x9B59D0)
  l[#l + 1] = { text = "Needs a jar within 5", color = C.dim, tip = "It fills jars within 5 blocks every 5 seconds" }
  l[#l + 1] = { text = "Has no off switch", color = C.dim, tip = { "Ars Nouveau has no way to stop a sourcelink.", "Turn off what feeds it instead." } }
end
function INFO.brazier(d, l)
  local r = d.s.ritual
  if not r then
    l[1] = { text = "No tablet in it", color = C.dim }; l[2] = { text = "Items: put one in", color = C.dim }
  else
    l[1] = { text = ritualName(r.id), color = C.gold }
    if (r.sourceCost or 0) > 0 then l[2] = { text = "Source: " .. short(r.sourceCost), color = r.running and r.needsSource and C.warn or C.text, tip = { "What it takes each time, from jars within 6 blocks" } } end
    local b = count(r.burned)
    if #b > 0 then
      local t = {}
      for _, e in ipairs(b) do t[#t + 1] = e[2] .. " " .. K.pretty(e[1]) end
      l[#l + 1] = { text = "Used " .. table.concat(t, ", ") }
    end
    if not r.running then
      local want = TAKES[r.id]
      if want and #want > 0 then
        local t = {}
        for _, w in ipairs(want) do t[#t + 1] = K.pretty((w:gsub("^_", ""))) end
        l[#l + 1] = { text = "Takes " .. table.concat(t, ", "), color = C.dim, tip = { "Optional items for a stronger or different ritual:", table.concat(t, ", ") } }
      end
      if HINT[r.id] then l[#l + 1] = { text = HINT[r.id], color = r.canStart and C.dim or C.warn } end
    elseif (r.progress or 0) > 0 then l[#l + 1] = { text = "Step " .. short(r.progress), color = C.dim } end
  end
  if again[d.name] then l[#l + 1] = { text = again[d.name], color = C.warn } end
  if r or cfg.again[d.name] then
    local a = cfg.again[d.name]
    l[#l + 1] = { opt = true, act = "again", text = "When done: " .. (a and "repeat" or "stop"), tip = a and { "Loads this again from storage and starts it:", ritualName(a.ritual) .. (#a.extras > 0 and " with " .. #a.extras .. " items" or "") } or
      { "Repeat: takes the same tablet and items", "from storage and starts it again when it ends" } }
  end
  autoLine(l, d)
end
function INFO.turret(d, l)
  local s = d.s.spell
  if s then
    local g = {}
    for _, x in ipairs(s.glyphs or {}) do g[#g + 1] = K.pretty((x:gsub("glyph_", ""))) end
    local name = s.name and s.name ~= "" and s.name or table.concat(g, " ")
    l[1] = { text = name, color = C.gold, tip = K.wrap(table.concat(g, " > "), 240) }
    l[2] = { text = "Source: " .. short(s.sourceCost), tip = "Per cast, from jars within 10 blocks or the linked one" }
  else l[1] = { text = "No spell yet", color = C.warn }; l[2] = { text = "Use a parchment on it", color = C.dim } end
  local t = interval(d)
  l[#l + 1] = { opt = true, act = "every", text = "Casts: " .. (t and t > 0 and "every " .. secs(t) or "by hand"), tip = { "Click, then type the seconds below.", d.m.setInterval and "" or "0 = only by hand or redstone. Runs while this program does." } }
  if d.m.aimAt then local a = cfg.aim[d.name]; l[#l + 1] = { opt = true, act = "aim", text = "Aims at: " .. (a and (a[4] or a[1] .. " " .. a[2] .. " " .. a[3]) or "?"), tip = "Pick where it points" } end
  if s and canSwitch(d) then autoLine(l, d) end
  l[#l + 1] = { opt = true, act = "name", text = "Rename" }
end
function INFO.detector(d, l)
  local s = d.s
  l[1] = { text = "Watches " .. at(s.target), color = s.target and C.text or C.warn, tip = "Link it with a Dominion Wand" }
  l[2] = { opt = true, act = "filter", text = "Item: " .. (s.filter and (s.filter.displayName or K.pretty(s.filter.name)) or "empty slots"), tip = { "Click, then type an item id below, like diamond", "or create:brass_ingot. Empty: counts empty slots." } }
  l[3] = { opt = true, act = "count", text = "Amount: " .. short(s.count), tip = "Click, then change it below" }
  l[4] = { opt = true, act = "invert", text = "Signal: " .. (s.inverted and "up to it" or "above it"), tip = { "Above it: signal when there is more than the amount.", "Up to it: signal when there is that much or less." } }
  l[5] = { opt = true, act = "name", text = "Rename" }
end
function INFO.sensor(d, l)
  l[1] = { text = "Range " .. tostring(d.s.range) .. " blocks" }; l[2] = { text = "Signal " .. tostring(d.s.strength) .. " for " .. secs((d.s.duration or 0) / 20) }
  l[3] = { text = d.s.onResolve and "When a spell hits" or "When a spell is cast" }
  l[4] = { text = "Set with the wand", color = C.dim }
end
function INFO.rune(d, l) l[1] = { text = d.s.spell and d.s.spell ~= "" and d.s.spell or d.s.spell and "Has a spell" or "No spell yet", color = C.gold } end
function INFO.drygmy(d, l)
  bar(l, d.s.progress or 0, 1, pct(d.s.progress) .. " to loot", 0x57A64E)
  l[2] = { text = d.s.animals .. (d.s.animals == 1 and " animal" or " animals") .. " near", tip = "Within 10 blocks, jarred ones too" }
  l[3] = { text = "Bonus " .. short(d.s.bonus), tip = "More kinds and more animals give more loot" }
  l[4] = { text = d.s.needsSource and "Waiting for source" or "Has its source", color = d.s.needsSource and C.warn or C.dim }
  autoLine(l, d)
end
function INFO.sprig(d, l)
  l[1] = { text = "Mood " .. short(d.s.mood), tip = "More plants around it make it happier and faster" }; l[2] = { text = "Diversity " .. short(d.s.diversity), tip = "More kinds of plants give more per harvest" }
  l[3] = { text = "Progress " .. short(d.s.progressPoints), color = C.dim }
  autoLine(l, d)
end
function INFO.wixie(d, l)
  local c = d.s.craft
  if c and c.output then
    l[1] = { text = "Makes " .. itemText(c.output), color = C.gold }
    for i, e in ipairs(count(c.needed)) do if i <= 3 then l[#l + 1] = { text = "Needs " .. (e[2] > 1 and e[2] .. " " or "") .. K.pretty(e[1]) } end end
  else l[1] = { text = "Nothing to make", color = C.dim, tip = "Use the item it should make on the cauldron" } end
  l[#l + 1] = { text = #(d.s.inventories or {}) .. " inventories", color = C.dim, tip = "Chests it takes from" }
  autoLine(l, d)
end
function INFO.imbue(d, l)
  if d.s.source then l[1] = { text = "Holds " .. short(d.s.source.stored) .. " source" } end
  l[#l + 1] = { text = d.s.item and itemText(d.s.item) or "Nothing in it", color = d.s.item and C.gold or C.dim }
  local p = count(d.s.pedestals)
  if #p > 0 then local t = {}; for _, e in ipairs(p) do t[#t + 1] = e[2] .. " " .. K.pretty(e[1]) end l[#l + 1] = { text = "Around: " .. table.concat(t, ", ") } end
  if feeding[d.name] then l[#l + 1] = { text = feeding[d.name], color = C.warn } end
  l[#l + 1] = { opt = true, act = "feed", text = "Keep making: " .. (cfg.feed[d.name] and "on" or "off"), off = not cfg.feed[d.name],
    tip = cfg.feed[d.name] and { "Puts in " .. K.pretty(cfg.feed[d.name]) .. " again and again", "and stores the results. Click to stop." } or { "Click Items, then shift-click an item:", "it keeps going with that item" } }
end
INFO.apparatus = function(d, l) INFO.imbue(d, l) end
function INFO.scribe(d, l)
  if not d.s.recipe then l[1] = { text = "No glyph picked", color = C.dim, tip = "Pick one at the table with your spell book" }; return end
  l[1] = { text = K.pretty((d.s.recipe:gsub("glyph_", ""))), color = C.gold }
  local need = {}
  for _, o in ipairs(d.needed or {}) do need[#need + 1] = { name = o[1] or "?" } end
  local c = count(need)
  for i, e in ipairs(c) do if i <= 5 then l[#l + 1] = { text = "Needs " .. (e[2] > 1 and e[2] .. " " or "") .. K.pretty(e[1]) } end end
  if #c > 0 then l[#l + 1] = { text = "Takes from chests", color = C.dim, tip = "It takes them by itself from chests within 6 blocks" } end
end
function INFO.potion(d, l)
  bar(l, d.s.amount or 0, d.s.capacity or 0, short(d.s.amount) .. " of " .. short(d.s.capacity), 0xC05A9B)
  for i, e in ipairs(d.s.effects or {}) do if i <= 4 then l[#l + 1] = { text = K.pretty(e.name) .. ((e.level or 1) > 1 and " " .. e.level or "") .. " " .. K.time(math.max(0, e.duration or 0)) } end end
  if d.s.locked then l[#l + 1] = { text = "Keeps its potion", color = C.dim } end
end
function INFO.diffuser(d, l)
  l[1] = { text = "Jar at " .. at(d.s.jar) }; l[2] = { text = (d.s.ticksLeft or 0) > 0 and K.time(d.s.ticksLeft / 20) .. " left" or "Nothing left", color = C.dim }
end
function INFO.melder(d, l)
  for _, p in ipairs(d.s.from or {}) do l[#l + 1] = { text = "From " .. at(p) } end
  l[#l + 1] = { text = "To " .. at(d.s.to) }
  autoLine(l, d)
end
function INFO.mob(d, l) l[1] = { text = d.s.mob and K.pretty(d.s.mob.type) or "Nobody in it", color = d.s.mob and C.gold or C.dim } end
function INFO.other(d, l)
  if d.m.list then
    local items = ask(d.name, "list") or {}
    local c = {}
    for _, it in pairs(items) do c[#c + 1] = it end
    for i, e in ipairs(count(c)) do if i <= 5 then l[#l + 1] = { text = e[2] .. " " .. K.pretty(e[1]) } end end
    if #l == 0 then l[1] = { text = "Empty", color = C.dim } end
  end
end

local function selected(P)
  local d = P.sel and DEV[P.sel]
  if d and d.tab == P.tab then return d end
end
local function editTarget(P, d)
  if P.view == "items" then return "search" elseif P.view == "aim" then return "spot" end
  return P.opt or d.kind == "turret" and "every" or d.kind == "detector" and "count" or "name"
end

local function drawDetail(P)
  local p, d = P.pane, selected(P)
  if not d then
    local why = #ORDER == 0 and WHY[missing()]
    p:head(why and "Nothing found" or #(p.list or {}) > 0 and "Pick one" or "", "")
    local l = {}
    for i, t in ipairs(why and K.wrap(why, 120, 7) or {}) do l[i] = { text = t, color = C.warn, tip = K.wrap(why, 240) } end
    p:lines(l); p:editor(nil); return p:acts({})
  end
  local lines, acts = {}, {}
  if d.bare then
    for i, t in ipairs(K.wrap("The CC Machines add-on isn't on the server.", 120, 7)) do lines[i] = { text = t, color = C.warn } end
  elseif P.view == "aim" then
    if P.from >= #cfg.spots then P.from = 0 end
    for i = 1, K.LINES do
      local s = cfg.spots[P.from + i]
      if s then lines[i] = { opt = true, act = "spot" .. P.from + i, text = s[4] or s[1] .. " " .. s[2] .. " " .. s[3], tip = { (s[4] and s[4] .. ": " or "") .. s[1] .. " " .. s[2] .. " " .. s[3], P.forget and "Click to forget it" or "Click to aim there, shift-click for every turret" } } end
    end
    if #cfg.spots == 0 then for i, t in ipairs { "No places yet. Type", "one below:", "120 64 -300 Gate" } do lines[i] = { text = t, color = C.dim } end end
    acts = { { "back", "Back" }, K.names("player_detector")[1] and { "me", "At me", tip = "Aims at where you stand now. Shift: every turret" } or nil }
    if #cfg.spots > 0 then acts[#acts + 1] = { "forget", P.forget and "Forget: on" or "Forget", tip = "Then click the place to remove" } end
    if #cfg.spots > K.LINES then acts[#acts + 1] = { "more", "More" } end
  elseif P.view == "items" then
    local list, i = stores()
    lines[1] = { opt = true, act = "store", text = "From: " .. (list[i] and list[i].text or "none"), off = #list < 2, tip = list[i] and "Which storage to use" or { "Needs an RS Bridge, ME Bridge, Storage Lectern", "or chest on the cable" } }
    local r = d.s.ritual
    if d.kind == "brazier" then
      local some = r and not r.running and TAKES[r.id]
      if not r or r.running or some then lines[2] = { opt = true, act = "every_item", text = "Show: " .. (P.show and "everything" or some and "what it takes" or "tablets") } end
      lines[#lines + 1] = r and { text = ritualName(r.id), color = C.gold } or { text = "Pick a tablet", color = C.dim }
      if some and #some == 0 then lines[#lines + 1] = { text = "Takes no extra items", color = C.dim } end
      for n, e in ipairs(count(r and r.burned)) do if n <= 2 then lines[#lines + 1] = { text = "Used " .. e[2] .. " " .. K.pretty(e[1]) } end end
    else
      local more = {}
      INFO.imbue(d, more)
      for _, l in ipairs(more) do lines[#lines + 1] = l end
    end
    while #lines > 5 do table.remove(lines) end
    lines[#lines + 1] = { text = "or drop it there", color = C.dim, tip = "Pick it up with the mouse and click the grid with it" }
    acts = { { "back", "Back" }, d.kind == "brazier" and r and not r.running and { "start", "Start" } or d.kind ~= "brazier" and { "take", "Take out", tip = "Puts what lies in it in storage" } or nil }
  else
    INFO[d.kind](d, lines)
    if d.kind == "brazier" then
      local r = d.s.ritual
      acts[1] = { "start", "Start", off = not (r and not r.running and not r.done and r.canStart and isOn(d)), tip = r and CARE[r.id] and "Careful: " .. CARE[r.id] or "Starts the ritual" }
      acts[2] = { "items", "Items", tip = "Put in a tablet, or things for it to burn" }
    elseif d.kind == "turret" then acts[1] = { "cast", "Cast", off = not d.s.spell or not isOn(d), tip = "Once, for its normal source. Shift-click: every turret" }
    elseif holds(d) then acts[1] = { "items", "Items", tip = "Put something in" }; acts[2] = { "take", "Take out", tip = "Puts what lies in it in storage" } end
    if canSwitch(d) then acts[#acts + 1] = { "power", isOn(d) and "Turn off" or "Turn on", tip = { "Shift-click: every " .. d.base .. " at once.", "A redstone change next to it switches it too." } } end
  end
  local text, color = stateOf(d)
  p:head(labelOf(d), text, color)
  p:lines(lines)
  P.lineActs = {}
  for i, l in ipairs(lines) do P.lineActs[i] = l.act end
  local a = {}
  P.acts = {}
  for i = 1, 4 do local x = acts[i]; if x then a[i] = { text = x[2], tip = x.tip, off = x.off }; P.acts[i] = x[1] end end
  p:acts(a)
  local e = editTarget(P, d)
  if d.bare then p:editor(nil)
  elseif e == "name" then p:editor { hint = "New name", tip = { "Type a name for it and press Enter.", "Empty: back to the normal name." } }
  elseif e == "search" then p:editor { hint = "Search..", ok = false, tip = "Finds items in the storage" }
  elseif e == "spot" then p:editor { hint = "x y z name", tip = { "Type x y z, a name after it if you like,", "and press Enter: it aims there and keeps the place" } }
  elseif e == "every" then p:editor { hint = "Seconds", steps = true, tip = { "Seconds between casts.", "- and + change it by 1, with shift by 10" } }
  elseif e == "count" then p:editor { hint = "Amount", steps = true, tip = { "- and + change it by 1, with shift by 64" } }
  elseif e == "filter" then p:editor { hint = "Item id", tip = { "Like diamond or create:brass_ingot.", "Empty: counts empty slots" } } end
end

local EMPTY = { [2] = "No jars", [3] = "No braziers", [4] = "No turrets", [5] = "None yet" }
local function drawList(P)
  local list = {}
  for i, name in ipairs(ORDER) do local d = DEV[name]; if d.tab == P.tab then list[#list + 1] = d; d.at = i end end
  table.sort(list, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end if labelOf(a):gsub("%d", "") ~= labelOf(b):gsub("%d", "") then return labelOf(a) < labelOf(b) end return a.at < b.at end)
  if not selected(P) then P.sel = list[1] and list[1].name; P.view, P.opt, P.from = "info", nil, 0 end
  local rows = {}
  for _, d in ipairs(list) do
    local t, c = stateOf(d)
    local name, no = labelOf(d):match("^(.-)( ?%d*)$")      -- keep the number when the name is cut
    local room = d.name == P.sel and 15 or 16
    if #name + #no > room then name = fit(name, (room - #no) * 6) end
    rows[#rows + 1] = { key = d.name, text = name .. no, item = d.icon, color = c, tip = { labelOf(d), t, d.name } }
  end
  P.pane:rows(rows, P.sel, EMPTY[P.tab])
end
local function prefill(P)
  local d = selected(P)
  if not d then return end
  local e = editTarget(P, d)
  P.pane:value(e == "every" and (string.format("%.2f", interval(d) or 0):gsub("%.?0+$", "")) or e == "count" and (d.s.count or 0) or e == "filter" and d.s.filter and d.s.filter.name or "")
end
-- the storage in the item grid; asked again every 10 seconds, or at once after moving something
local function feedGrid(P, d)
  if P.fedAt and os.clock() - P.fedAt < 10 then return end
  local st, items, err = store(), {}, nil
  if st then items, err = ask(st.name, st.kind == "bridge" and "getItems" or st.kind == "lectern" and "listItems" or "list", st.kind == "bridge" and {} or nil) end
  local out = {}
  local r = d.s.ritual
  local want = d.kind == "brazier" and r and not r.running and TAKES[r.id]
  for _, it in pairs(items or {}) do
    if d.kind ~= "brazier" or P.show or (not r or r.running) and isTablet(it.name) or r and not r.running and (not want or matches(it.name, want)) then out[#out + 1] = it end
  end
  app:flush()                      -- the grid has to be on the terminal before it can be filled
  app.T.setItems(P.pane.id .. "grid", out)
  P.fedAt = os.clock()
  if err then say(err, C.bad) end
end
local function redraw(P, fill)
  if not selected(P) then P.view = "info" end
  P.pane:cover(P.view == "items", store() and "Nothing found" or "No storage")
  drawList(P)
  local list = {}
  for _, k in ipairs(P.pane:shown()) do if DEV[k] then list[#list + 1] = DEV[k] end end
  if P.covered or P.view == "items" then list = { selected(P) } end
  read(list)
  drawDetail(P); drawList(P)
  if P.view == "items" and selected(P) then feedGrid(P, selected(P)) else P.fedAt = nil end
  if fill then prefill(P) end
end

---------------------------------------------------------------- overview (tab 1)
local ROWS, ALERTS = 6, 3
local alerts, told = {}, {}
local function findAlerts()
  local out, now = {}, {}
  local function add(d, text, color) out[#out + 1] = { text = (d and labelOf(d) .. ": " or "") .. text, color = color or C.warn }; now[d and d.name or "source"] = text end
  local t = tank()
  if t.max > 0 and not t.endless and t.fill * 100 <= cfg.warn then add(nil, "Source is low, " .. pct(t.fill), C.bad) end
  for _, name in ipairs(ORDER) do
    local d = DEV[name]
    if d.seen then
      if again[name] and cfg.again[name] then add(d, again[name])
      elseif feeding[name] and cfg.feed[name] then add(d, feeding[name])
      elseif dry(d) then add(d, "needs source")
      elseif d.kind == "drygmy" and d.s.animals == 0 then add(d, "no animals near")
      elseif d.kind == "wixie" and d.s.needsPotionStorage then add(d, "needs a potion jar") end
    end
  end
  if now.source and not told.source then chat(now.source) end
  told = now
  alerts = out
  app:set("count", { text = #out == 0 and "" or #out .. (#out == 1 and " alert" or " alerts"), color = #out > 0 and out[1].color or C.dim })
end
local function buildOverview()
  app:add { type = "bar", id = "o_bar", page = 1, x = 5, y = 22, w = 246, h = 13, value = 0, text = "", color = 0x9B59D0 }
  app:label("o_rate", 1, 5, 38, 122, "", C.dim); app:label("o_time", 1, 129, 38, 122, "", C.dim)
  app:label("o_rit", 1, 5, 49, 122, "", C.dim); app:label("o_tur", 1, 129, 49, 122, "", C.dim)
  for i = 1, ROWS do
    local y = 63 + (i - 1) * 11
    app:add { type = "rect", id = "o_led" .. i, page = 1, x = 5, y = y, w = 3, h = 8, color = C.dim, visible = false }
    app:label("o_name" .. i, 1, 11, y, 114, ""); app:label("o_state" .. i, 1, 129, y, 122, "")
  end
  for i = 1, ALERTS do app:label("o_al" .. i, 1, 5, 130 + (i - 1) * 10, 246, "") end
  app:button("o_tstop", 1, 5, 160, 80, 13, "Turrets off", "Stops every turret that casts by itself")
  app:button("o_off", 1, 88, 160, 80, 13, "All off", "Click twice: turns off everything that can be turned off")
  app:button("o_on", 1, 171, 160, 80, 13, "Back on", "Turns on what was turned off here")
end
local function drawOverview()
  local t = tank()
  local rate = perMinute()
  app:set("o_bar", { value = t.fill, text = t.n == 0 and "No source jars on the cable" or t.max == 0 and "Endless source" or short(t.have) .. " of " .. short(t.max) .. " source (" .. pct(t.max > 0 and t.have / t.max or 0) .. ")",
    color = t.n > 0 and t.fill < 0.1 and 0xCC4C4C or 0x9B59D0 })
  app:set("o_rate", { text = t.n > 0 and fit(t.n .. (t.n == 1 and " jar" or " jars") .. (rate and ", " .. (rate > 0 and "+" or "") .. short(math.floor(rate)) .. "/min" or ""), 122) or "" })
  local left = rate and t.max > 0 and (rate > 0 and (t.max - t.have) / rate or rate < 0 and t.have / -rate) or nil
  app:set("o_time", { text = not rate and "" or rate == 0 and "Steady" or (rate > 0 and "Full in " or "Empty in ") .. K.time(left * 60), color = rate and rate < 0 and C.warn or C.good })
  local run, br, tn, ton, off, on = 0, 0, 0, 0, 0, 0
  local list = {}
  for _, n in ipairs(ORDER) do
    local d = DEV[n]
    if d.kind == "brazier" then br = br + 1; if d.s.ritual and d.s.ritual.running and isOn(d) then run = run + 1 end end
    if d.kind == "turret" then tn = tn + 1; if isOn(d) and (interval(d) or 0) > 0 then ton = ton + 1 end end
    if canSwitch(d) then if isOn(d) then on = on + 1 end end
    if cfg.off[n] then off = off + 1 end
    if OV[d.kind] and d.kind ~= "jar" and (d.kind ~= "turret" or (interval(d) or 0) > 0) then list[#list + 1] = d; d.at = #list end
  end
  app:set("o_rit", { text = br > 0 and run .. "/" .. br .. " rituals running" or "" })
  app:set("o_tur", { text = tn > 0 and ton .. "/" .. tn .. " turrets on" or "" })
  table.sort(list, function(a, b) if OV[a.kind] ~= OV[b.kind] then return OV[a.kind] < OV[b.kind] end return a.at < b.at end)
  for i = 1, ROWS do
    local d = list[i]
    if i == ROWS and #list > ROWS then
      app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "+" .. (#list - ROWS + 1) .. " more", color = C.dim }); app:set("o_state" .. i, { text = "", tooltip = NIL })
    elseif d then
      local text, c = stateOf(d)
      if d.kind == "brazier" and d.s.ritual then text = ritualName(d.s.ritual.id) .. (c == C.good and "" or ": " .. text) end
      app:set("o_led" .. i, { visible = true, color = c }); app:set("o_name" .. i, { text = fit(labelOf(d), 114), color = C.text }); app:set("o_state" .. i, { text = fit(text, 122), color = c, tooltip = { labelOf(d), text } })
    else app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "" }); app:set("o_state" .. i, { text = "", tooltip = NIL }) end
  end
  local why = missing()
  if why then
    local w = K.wrap(WHY[why], 246, 6)
    for i = 1, ROWS do
      app:set("o_led" .. i, { visible = false }); app:set("o_state" .. i, { text = "" })
      app:set("o_name" .. i, { text = "", w = 114 })
    end
    for i = 1, ALERTS do app:set("o_al" .. i, { text = "", tooltip = NIL }) end
    app:set("o_why", { visible = true, text = table.concat(w, "\n") })
  else
    app:set("o_why", { visible = false })
    for i = 1, ALERTS do
      local a = alerts[i]
      if i == ALERTS and #alerts > ALERTS then a = { text = "and " .. (#alerts - ALERTS + 1) .. " more", color = C.dim } end
      app:set("o_al" .. i, { text = a and fit(a.text, 246) or i == 1 and "No alerts" or "", color = a and a.color or C.dim, tooltip = a and #a.text > 40 and K.wrap(a.text, 240) or NIL })
    end
  end
  app:set("o_tstop", { enabled = ton > 0 }); app:set("o_off", { enabled = on > 0 }); app:set("o_on", { enabled = off > 0 })
end

---------------------------------------------------------------- storage lectern (tab 6): the grid reads and moves items by itself
local SORTS = { "count", "name", "mod" }
local function buildLectern()
  app:button("l_which", 6, 5, 22, 118, 14, "", "Click for the next lectern")
  app:add { type = "textbox", id = "l_find", page = 6, x = 126, y = 22, w = 125, h = 14, text = "", placeholder = "Search...", maxLength = 64 }
  app:add { type = "itemgrid", id = "l_grid", page = 6, x = 5, y = 39, cols = 12, rows = 3, search = "l_find", sort = "count", interval = 20, emptyText = "Nothing found" }
  app:add { type = "slots", id = "l_inv", page = 6, source = "player", x = 5, y = 97 }
  app:button("l_sort", 6, 172, 97, 79, 14, "", "How the items are ordered")
  local tips = { "Shift-click:", "moves a stack", "Wheel: scroll" }
  for i, t in ipairs(tips) do app:label("l_tip" .. i, 6, 172, 118 + (i - 1) * 11, 79, t, C.dim) end
end
local function drawLectern()
  local l = all("lectern")
  local d = DEV[cfg.lectern or ""]
  if not d or d.kind ~= "lectern" then d = l[1] end
  app:set("l_which", { text = d and fit(labelOf(d), 114) or "No lectern", enabled = #l > 1 })
  app:set("l_grid", { source = d and d.name or NIL, sort = cfg.sort or "count", emptyText = d and "Nothing found" or "Put a wired modem on a lectern" })
  app:set("l_sort", { text = "By " .. (cfg.sort or "count") })
end

---------------------------------------------------------------- rules (tab 7)
local SAFE = {
  { "lo", "Pause below", 5, 0, 95, "%", tip = { "Things set to stop on low source pause", "when all jars together are below this" } },
  { "hi", "Start again at", 5, 5, 100, "%", tip = "They start again when the jars are this full" },
  { "warn", "Low source alert", 5, 0, 95, "%" },
  { "hold", "Keep things off", bool = true, tip = { "A redstone change next to an Ars block switches it on again.", "With this on, what you turned off here goes back off within 5 seconds." } },
  { "chat", "Chat alerts", bool = true, tip = "Needs an Advanced Peripherals Chat Box on the cable" },
  { "wall", "Show on the wall", bool = true, tip = "Mirrors this menu on the Tom's Peripherals wall. Only one app can use a wall." },
}
app.wallOn = false
local function buildRules()
  for i, s in ipairs(SAFE) do
    local y = 24 + (i - 1) * 18
    app:add { type = "label", id = "s_l" .. i, page = 7, x = 5, y = y + 3, w = 130, h = 10, text = s[2], color = C.text, tooltip = s.tip }
    if s.bool then app:button("s_b" .. i, 7, 137, y, 114, 14, "", s.tip)
    else
      app:button("s_m" .. i, 7, 137, y, 20, 14, "-"); app:button("s_p" .. i, 7, 231, y, 20, 14, "+")
      app:add { type = "label", id = "s_v" .. i, page = 7, x = 159, y = y + 3, w = 70, h = 10, align = "center", text = "" }
    end
  end
  app:label("s_help1", 7, 5, 138, 246, "On a ritual, turret or helper, click", C.dim)
  app:label("s_help2", 7, 5, 148, 246, "\"On low source\" to make it pause.", C.dim)
  app:label("s_help3", 7, 5, 160, 246, "Rules only work while this program runs.", C.dim)
end
local function drawRules()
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
local function sure(key, text)    -- true on the second click within 5 seconds
  if armed[key] and os.clock() - armed[key] < 5 then armed = {}; return true end
  armed = { [key] = os.clock() }
  say(text, C.warn)
  return false
end
local function report(ok, err, good)
  if ok then if good then say(good) end else say(err or "That didn't work", C.bad) end
end
local function aim(d, spot, shift)
  local list, n, bad = shift and {} or { d }, 0, nil
  if shift then for _, x in ipairs(all("turret")) do if x.m.aimAt then list[#list + 1] = x end end end
  local jobs = {}
  for _, x in ipairs(list) do jobs[#jobs + 1] = function()
    local ok, err = call(x, "aimAt", spot[1] + 0.5, spot[2] + 0.5, spot[3] + 0.5)
    if ok then n = n + 1; cfg.aim[x.name] = { spot[1], spot[2], spot[3], spot[4] } else bad = err end
  end end
  K.together(jobs); save()
  report(n > 0, bad, (n > 1 and n .. " turrets aim" or labelOf(list[1]) .. " aims") .. " at " .. (spot[4] or spot[1] .. " " .. spot[2] .. " " .. spot[3]))
end
local function setEvery(d, v)
  if d.m.setInterval then
    local ok, err = call(d, "setInterval", math.max(1, math.min(72000, math.floor(v * 20 + 0.5))))
    return ok, err
  end
  cfg.every[d.name] = v > 0 and math.max(0.5, math.min(3600, v)) or nil
  if v <= 0 then cfg.off[d.name], cfg.held[d.name] = nil, nil end
  save()
  return true
end
local function submit(P, d, text)
  text = tostring(text or ""):match("^%s*(.-)%s*$")
  local e = editTarget(P, d)
  if e == "name" then
    cfg.names[d.name] = text ~= "" and text:sub(1, 40) or nil; save()
    say(text ~= "" and "Named it " .. text or "Back to the normal name")
    P.opt = nil; prefill(P)
  elseif e == "every" then
    local v = tonumber((text:gsub(",", "."):gsub("s$", "")))
    if not v or v ~= v or v < 0 then return say("Type the seconds, like 5 or 0.5", C.bad) end
    if v < 0.05 and d.m.setInterval then return say("A timer needs 0.05s or more. Turn it off instead", C.bad) end
    local ok, err = setEvery(d, v)
    read { d }
    report(ok, err, (interval(d) or 0) > 0 and "Casts every " .. secs(interval(d)) or "Casts only by hand now")
    prefill(P)
  elseif e == "count" then
    local v = tonumber(text)
    if not v or v ~= math.floor(v) or v < 0 or v > 2147483647 then return say("Type a whole number", C.bad) end
    local ok, err = call(d, "setDetector", { count = v })
    report(ok, err, "Amount set to " .. short(v))
  elseif e == "filter" then
    local id = text:lower():gsub(" ", "_")
    local ok, err = call(d, "setDetector", { filter = id })
    report(ok, err, id == "" and "Counts empty slots now" or "Looks for " .. K.pretty(id))
  elseif e == "spot" then
    local x, y, z, name = text:match("^(%-?%d+)[%s,]+(%-?%d+)[%s,]+(%-?%d+)%s*(.-)$")
    if not x then return say("Type it like 120 64 -300 Gate", C.bad) end
    local s = { tonumber(x), tonumber(y), tonumber(z), name ~= "" and name:sub(1, 30) or nil }
    for i = #cfg.spots, 1, -1 do local o = cfg.spots[i]; if o[1] == s[1] and o[2] == s[2] and o[3] == s[3] or s[4] and o[4] == s[4] then table.remove(cfg.spots, i) end end
    cfg.spots[#cfg.spots + 1] = s
    aim(d, s); prefill(P)
  end
end
local function start(d)
  local r = d.s.ritual
  if not r then return say("Put a tablet in first", C.warn) end
  if CARE[r.id] and not sure("start" .. d.name, "Careful, it " .. CARE[r.id] .. ". Click again") then return end
  local ok, err = call(d, "startRitual")
  if not ok and tostring(err):find("already running") then ok = true end   -- "repeat" was faster
  if not ok and HINT[r.id] then err = HINT[r.id] end
  report(ok, err, ritualName(r.id) .. " started")
end
local function lineAct(P, d, a, shift, who)
  if a == "auto" then
    cfg.auto[d.name] = not cfg.auto[d.name] or nil
    if not cfg.auto[d.name] and cfg.held[d.name] then if setOn(d, true) then cfg.held[d.name] = nil end end
    save()
    say(cfg.auto[d.name] and (tank().n > 0 and "Pauses below " .. cfg.lo .. "% source" or "Needs a source jar on the cable") or "Keeps going when source is low", cfg.auto[d.name] and tank().n == 0 and C.warn or C.good)
  elseif a == "again" then
    again[d.name], d.retry = nil, nil
    if cfg.again[d.name] then cfg.again[d.name] = nil; say("Stops when it's done")
    else
      local r = d.s.ritual
      if not r then return end
      if CARE[r.id] and not sure("again" .. d.name, "Careful, it " .. CARE[r.id] .. " every time. Click again") then return end
      local x = {}
      for _, e in ipairs(count(r.burned)) do for _ = 1, e[2] do x[#x + 1] = e[1] end end
      cfg.again[d.name] = { ritual = r.id, extras = x }
      say(store() and "Starts over by itself when it's done" or "Needs a storage with tablets on the cable", store() and C.good or C.warn)
    end
    save()
  elseif a == "feed" then cfg.feed[d.name], feeding[d.name] = nil, nil; save(); say("Stops after this one")
  elseif a == "aim" then P.view, P.from, P.forget = "aim", 0, nil; return true
  elseif a == "every" or a == "count" or a == "filter" or a == "name" then P.opt = a; return true
  elseif a == "invert" then report(call(d, "setDetector", { inverted = not d.s.inverted }))
  elseif a == "store" then
    local l, i = stores()
    if #l > 1 then cfg.store = l[(i - 1 + (shift and -1 or 1)) % #l + 1].name; save(); P.fedAt = nil end
  elseif a == "every_item" then P.show = not P.show; P.fedAt = nil
  elseif a:find("^spot") then
    local i = tonumber(a:match("%d+"))
    local s = cfg.spots[i]
    if not s then return end
    if P.forget then table.remove(cfg.spots, i); P.forget = nil; save(); say("Forgot " .. (s[4] or "that place")) else aim(d, s, shift) end
  end
end
local function paneClick(P, what, who, shift)
  local p, d = P.pane, selected(P)
  local row = tonumber(what:match("^row(%d)$"))
  if row then
    local r = p.list and p.list[(p.at - 1) * K.ROWS + row]
    if r then P.sel, P.view, P.opt, P.from, P.show = r.key, "info", nil, 0, nil; return redraw(P, true) end
    return
  end
  if what == "prev" then p.at = p.at - 1; return redraw(P) end
  if what == "next" then p.at = p.at + 1; return redraw(P) end
  if not d or d.bare then return end
  local opt, act = tonumber(what:match("^opt(%d)$")), tonumber(what:match("^act(%d)$"))
  if opt then
    local a = P.lineActs and P.lineActs[opt]
    if a and lineAct(P, d, a, shift, who) then return redraw(P, true) end
  elseif act then
    local a = P.acts and P.acts[act]
    if a == "power" then
      local on = not isOn(d)
      local list = { d }
      if shift then list = {}; for _, x in ipairs(all(d.kind)) do if x.type == d.type and canSwitch(x) and isOn(x) ~= on then list[#list + 1] = x end end end
      local n, bad = powerMany(list, on)
      report(n > 0, bad, (shift and n .. " x " .. d.base or labelOf(d)) .. (on and " on" or " off"))
    elseif a == "start" then start(d); if P.view == "items" and d.s.ritual then P.view = "info" end
    elseif a == "items" then P.view, P.opt, P.show = "items", nil, nil
      say(d.kind == "brazier" and "Click: put one in. Shift: up to 16" or "Click: put in. Shift: keep making")
      return redraw(P, true)
    elseif a == "back" then P.view, P.opt, P.from = "info", nil, 0; return redraw(P, true)
    elseif a == "more" then P.from = P.from + K.LINES
    elseif a == "forget" then P.forget = not P.forget
    elseif a == "me" then
      local ok, r = pcall(peripheral.call, K.names("player_detector")[1], "getPlayerPos", who)
      if ok and type(r) == "table" and r.x then aim(d, { math.floor(r.x), math.floor(r.y) + 1, math.floor(r.z), who }, shift) else say("The Player Detector can't see you", C.bad) end
    elseif a == "cast" then
      local list, n, bad, jobs = shift and all("turret") or { d }, 0, nil, {}
      for _, x in ipairs(list) do if not shift or x.s.spell and isOn(x) then jobs[#jobs + 1] = function() local ok, err = call(x, "cast"); if ok then n = n + 1 else bad = err end end end end
      K.together(jobs)
      report(n > 0, bad or "No turret is ready", n > 1 and n .. " turrets cast" or "Cast")
    elseif a == "take" then
      if cfg.feed[d.name] then cfg.feed[d.name], feeding[d.name] = nil, nil; save() end
      local n, err = takeOut(d)
      if n and n > 0 then putBack(who) end
      report(n, err, n == 0 and "Nothing to take out" or "Put it in storage")
      P.fedAt = nil
    end
  elseif what == "minus" or what == "plus" then
    local e, sign = editTarget(P, d), what == "plus" and 1 or -1
    if e == "every" then
      submit(P, d, tostring(math.max(d.m.setInterval and 0.05 or 0, (interval(d) or 0) + sign * (shift and 10 or 1))))
    elseif e == "count" then submit(P, d, tostring(math.max(0, (d.s.count or 0) + sign * (shift and 64 or 1)))); read { d }; prefill(P) end
  elseif what == "ok" then submit(P, d, app:typed(who, p.id .. "edit"))
  end
  redraw(P)
end

local PREFIX = {}
local function onButton(id, who, shift)
  local P = PREFIX[id:sub(1, 2)]
  if P then return paneClick(P, id:sub(3), who, shift) end
  if id == "l_which" then
    local l = all("lectern")
    for i, d in ipairs(l) do if d.name == (DEV[cfg.lectern or ""] and cfg.lectern or l[1].name) then cfg.lectern = l[i % #l + 1].name; break end end
    save(); return drawLectern()
  elseif id == "l_sort" then
    for i, s in ipairs(SORTS) do if s == (cfg.sort or "count") then cfg.sort = SORTS[i % #SORTS + 1]; break end end
    save(); return drawLectern()
  elseif id == "o_tstop" or id == "o_off" or id == "o_on" then
    local on, list = id == "o_on", {}
    if id == "o_off" and not sure("alloff", "Click again to turn off everything") then return end
    for _, d in ipairs(all()) do
      if canSwitch(d) and (on and cfg.off[d.name] or not on and isOn(d) and (id == "o_off" or d.kind == "turret")) then list[#list + 1] = d end
    end
    local n, bad = powerMany(list, on)
    say(bad or ((on and "Turned on " or "Turned off ") .. n), bad and C.warn or C.good)
    read(list); return drawOverview()
  end
  local k, i = id:match("^s_(%a)(%d)$")
  local s = i and SAFE[tonumber(i)]
  if not s then return end
  if s[1] == "wall" then cfg.wall = not app.wallOn; app:setWall(cfg.wall)
  elseif s.bool then cfg[s[1]] = not cfg[s[1]]
  else
    cfg[s[1]] = math.max(s[4], math.min(s[5], cfg[s[1]] + (k == "p" and 1 or -1) * s[3]))
    if cfg.lo >= cfg.hi then if s[1] == "hi" then cfg.lo = math.max(0, cfg.hi - 5) else cfg.hi = math.min(100, cfg.lo + 5) end end
  end
  save(); drawRules()
end

local function onItem(id, who, item, button, shift)
  local P = PREFIX[id:sub(1, 2)]
  local d = P and selected(P)
  if not d or P.view ~= "items" or type(item) ~= "table" or button == "middle" then return end
  local n, err = send(d, item, d.kind == "brazier" and shift and not isTablet(item.name) and math.min(16, tonumber(item.count) or 16) or 1)
  putBack(who)
  if n and shift and holds(d) and d.kind ~= "other" then
    cfg.feed[d.name], feeding[d.name], d.retry = item.name, nil, nil; save()
    say("Keeps going with " .. K.pretty(item.name))
  else report(n, err, (n and n > 1 and n .. " x " or "") .. K.pretty(item.name) .. " is in") end
  P.fedAt = nil
  redraw(P)
end
-- someone dropped an item from their mouse on the grid: it sits in the terminal's buffer
local function onInsert(id, who, slot, n)
  local P = PREFIX[id:sub(1, 2)]
  local d = P and selected(P)
  local name = (buffer()[slot] or {}).name
  local ok, err
  if d and name and P.view == "items" then
    ok, err = put(d, slot)
    report(ok, err, K.pretty(name) .. " is in")
  end
  for s in pairs(buffer()) do pcall(app.T.givePlayer, who, s) end      -- the rest goes back to the player
  if P then P.fedAt = nil; redraw(P) end
end

---------------------------------------------------------------- refreshing
local function showTab(tab, fill)
  if tab == 1 then read(all()); sample(); findAlerts(); drawOverview()
  elseif tab == 6 then drawLectern()
  elseif tab == 7 then drawRules()
  elseif PANES[tab] then redraw(PANES[tab], fill) end
end
local function live()
  local tabs = {}
  for _, t in pairs(app.tab) do tabs[t] = true end
  if not next(tabs) and app.wallOn then tabs[1] = true end
  for t in pairs(tabs) do if t < 6 then showTab(t) end end
end
local function ticks()
  local n = 0
  while true do
    sleep(1)
    n = n + 1
    if app.T then
      if app:viewers() > 0 and n % 2 == 0 or app.wallOn and n % 5 == 0 then app:push("main", "live", live) end
      if n % 5 == 0 then app:push("main", "rules", rules) end
      if n % 15 == 0 then app:push("main", "sums", function() read(all()); findAlerts() end) end
      if app.msgAt and os.clock() - app.msgAt > 10 then app.msgAt = nil; app:push("main", "msg", function() app:set("msg", { text = "", tooltip = NIL }) end) end
    end
    if n % 30 == 0 then app:push("main", "scan", function() if app.T and scan() then live() end end) end
  end
end

---------------------------------------------------------------- start
print("ars " .. VERSION)
do
  local ok, why = app:connect()
  if not ok then error(why, 0) end
end
app:add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 26, color = 0x6E4A9E, tabs = {
  { item = "ars_nouveau:novice_spell_book", tooltip = "Overview" },
  { item = "ars_nouveau:source_jar", tooltip = "Source: jars, relays, sourcelinks" },
  { item = "ars_nouveau:ritual_brazier", tooltip = "Rituals" },
  { item = "ars_nouveau:basic_spell_turret", tooltip = "Turrets, runes, detectors and sensors" },
  { item = "ars_nouveau:enchanting_apparatus", tooltip = "Helpers, crafting and potions" },
  { item = "ars_nouveau:storage_lectern", tooltip = "Storage Lectern" },
  { item = "minecraft:clock", tooltip = "Rules and settings" } } }
app:label("count", nil, 196, 7, 56, "")
app:label("msg", nil, 5, 178, 246, "")
buildOverview(); buildLectern(); buildRules()
app:add { type = "label", id = "o_why", page = 1, x = 5, y = 63, w = 246, h = 60, text = "", color = C.warn, visible = false }
for tab = 2, 5 do
  local id = "p" .. tab
  local P = { tab = tab, view = "info", from = 0 }
  P.pane = app:pane(id, tab)
  PANES[tab], PREFIX[id] = P, P
end
-- one app per wall: only take it unasked when this is the only Menu Terminal around
app.wallOn = cfg.wall
if app.wallOn == nil then app.wallOn = #K.names("menu_terminal") == 1 and peripheral.find("tm_gpu") ~= nil end
scan()
app:push("main", "live", function() live(); drawLectern(); drawRules(); showTab(1) end)

print("Ready on " .. app.TN .. ". Right-click it.")
do
  local why = missing()
  if why then printError(WHY[why]) else print(#ORDER .. " Ars Nouveau blocks on the cable") end
end
print(app.wallOn and "Wall mirror on" or "Wall mirror off (last tab turns it on)")

parallel.waitForAny(
  function() app:worker("main") end,
  function() app:events {
    tab = function(who, tab, opened)
      local P = PANES[tab]
      if P and P.view ~= "info" and app:viewers(tab) < 2 then P.view, P.opt, P.from = "info", nil, 0 end   -- nobody was using it
      app:flush(); if opened and app:viewers() == 1 then app:set("msg", { text = "", tooltip = NIL }) end; showTab(tab, true) end,
    button = onButton,
    click = onItem,
    insert = onInsert,
    text = function(id, who, text) local P = PREFIX[id:sub(1, 2)]; local d = P and selected(P); if d and id:sub(3) == "edit" then submit(P, d, text); redraw(P) end end,
    net = function()
      local had = app.TN
      if not app:connect() then return end
      if scan() or app.TN ~= had then live(); drawLectern(); drawRules() end
    end } end,
  ticks, caster, function() app:wall() end)

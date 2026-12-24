-- rft: control RFTools and XNet from a Menu Terminal (cc_menus). Right-click the terminal to open it.
--   rft                    run it
--   rft menu_terminal_1    run it on that Menu Terminal (remembered)
--   rft startup            run it, and start it whenever this computer boots
-- Needs panelkit.lua and menuwall.lua next to it, and the CC Machines add-on on the server. Everything it controls must be
-- on the computer's cable (wired modem on the block, right-clicked), or touch the computer.
local VERSION = "1.0.0"
local DIR = fs.getDir(shell.getRunningProgram())
local K = require("panelkit")
local C, NIL, fit, short = K.C, K.NIL, K.fit, K.short

local SAVE = fs.combine(DIR, "rft.sys")
local cfg = K.load(SAVE, {})
cfg.names = cfg.names or {}       -- peripheral name -> the player's own name for it
cfg.off = cfg.off or {}           -- turned off here -> redstone mode to go back to
local function save() K.save(SAVE, cfg) end

local arg1 = ...
if arg1 == "startup" then
  if fs.exists("startup.lua") then print("startup.lua already exists, leaving it alone. Add this line to it: shell.run(\"bg rft\")")
  else
    local f = fs.open("startup.lua", "w")
    f.write('shell.run("' .. fs.combine(DIR, "rft") .. '")\n'); f.close()
    print("rft will start on boot")
  end
elseif arg1 then cfg.terminal = arg1; save() end

local app = K.new { id = "rft", title = "RFTools", width = 256, height = 192, terminal = cfg.terminal, msgPx = 246 }
local function say(t, c) app:say(t, c) end

---------------------------------------------------------------- blocks
local DEV, ORDER = {}, {}         -- by peripheral name; sorted names
local noAddon = false             -- RFTools blocks are there, but the server has no CC Machines
local TELE, CRAFT, BUILD, STORE, XNET, OTHER = 2, 3, 4, 5, 6, 7

local function call(d, fn, ...)
  local r = table.pack(pcall(peripheral.call, d.name, fn, ...))
  -- a block that just changed its looks is reconnected to the computer, and the first read after that comes back empty
  if r[1] and r[2] == nil and fn:find("^get") then sleep(0.1); r = table.pack(pcall(peripheral.call, d.name, fn, ...)) end
  if not r[1] then
    if tostring(r[2]):find("Terminated", 1, true) then error(r[2], 0) end
    return nil, K.err(r[2])
  end
  if type(r[2]) == "table" and r[2].ok == false then return nil, r[2].error or "That didn't work" end
  return r[2] == nil and true or r[2]
end
-- a list from a block, empty if it can't be read
local function listOf(d, fn, ...) local l, err = call(d, fn, ...); return type(l) == "table" and l or {}, err end

local function labelOf(d) return cfg.names[d.name] or d.label end
local NICE = { dialing_device = "Dialing device", storage_scanner = "Storage scanner", crafter1 = "Crafter 1", crafter2 = "Crafter 2", crafter3 = "Crafter 3",
  coalgenerator = "Coal generator", dimensionalcell = "Dimensional cell", cell1 = "Power cell 1", cell2 = "Power cell 2", cell3 = "Power cell 3",
  controller = "XNet controller", connector = "XNet connector", advanced_connector = "XNet adv. connector", router = "XNet router" }
local function classify(id)
  local mod, b = id:match("^(.-):(.*)$")
  if b == "dialing_device" then return TELE, "dialer"
  elseif b:find("^crafter%d") then return CRAFT, "crafter"
  elseif b == "builder" then return BUILD, "builder"
  elseif b:find("^shield_block") then return BUILD, "shield"
  elseif b == "storage_scanner" then return STORE, "scanner"
  elseif id == "xnet:controller" then return XNET, "xnet" end
  return OTHER, b:find("^cell%d") and "cell" or b == "dimensionalcell" and "cell" or mod == "xnet" and b:find("connector$") and "connector" or b == "environmental_controller" and "env" or b == "spawner" and "spawner" or "other"
end

local function scan()
  local seen, changed = {}, false
  noAddon = false
  for _, name in ipairs(peripheral.getNames()) do
    local id
    for _, t in ipairs { peripheral.getType(name) } do if t:find("^rftools%a*:") or t:find("^xnet:") then id = t end end
    if id then
      if peripheral.hasType(name, "rftools_machine") then
        seen[name] = true
        if not DEV[name] or DEV[name].id ~= id then
          local d = { name = name, id = id, icon = id, m = {}, st = {} }
          for _, m in ipairs(peripheral.getMethods(name) or {}) do d.m[m] = true end
          d.tab, d.kind = classify(id)
          local b = id:gsub("^.*:", "")
          d.label = (NICE[b] or b:find("^shield_block") and "Shield " .. b:match("%d*$") or K.pretty(b)) .. (name:match("_(%d+)$") and " #" .. name:match("_(%d+)$") or "")
          DEV[name] = d; changed = true
        end
      else noAddon = true end
    end
  end
  for name in pairs(DEV) do if not seen[name] then DEV[name] = nil; changed = true end end
  ORDER = {}
  for name in pairs(DEV) do ORDER[#ORDER + 1] = name end
  table.sort(ORDER, function(a, b)
    local x, y = DEV[a], DEV[b]
    if x.kind ~= y.kind then return x.kind < y.kind end
    local xn, yn = tonumber(a:match("%d+$")) or 0, tonumber(b:match("%d+$")) or 0
    if xn ~= yn then return xn < yn end
    return a < b
  end)
  return changed
end

-- reads the state of some blocks side by side
local function refresh(list)
  local jobs = {}
  for _, d in ipairs(list) do
    jobs[#jobs + 1] = function() local s = call(d, "getStatus"); d.st = type(s) == "table" and s or {}; d.gone = type(s) ~= "table" end
    if d.m.getEnergy and d.m.getEnergyCapacity then
      jobs[#jobs + 1] = function() d.e = tonumber(call(d, "getEnergy")) end
      jobs[#jobs + 1] = function() d.emax = tonumber(call(d, "getEnergyCapacity")) end
    end
    if d.kind == "builder" then jobs[#jobs + 1] = function()
      local b = call(d, "getBuilder")
      d.b = type(b) == "table" and b or {}
      local p = d.b.position
      local at = p and p.x .. "," .. p.y .. "," .. p.z
      if at ~= d.at then d.at, d.since = at, os.clock() end
    end end
    if d.kind == "xnet" then jobs[#jobs + 1] = function() d.ch = listOf(d, "getChannels") end end
    if d.kind == "dialer" then jobs[#jobs + 1] = function() d.tr = listOf(d, "getTransmitters") end end
  end
  K.together(jobs)
end
local function all(tab, kind)
  local o = {}
  for _, n in ipairs(ORDER) do local d = DEV[n]; if (not tab or d.tab == tab) and (not kind or d.kind == kind) then o[#o + 1] = d end end
  return o
end

local function isOn(d) return d.st.enabled end          -- nil when it can't be switched
local function stuck(d) return d.b and d.b.position and isOn(d) and d.since and os.clock() - d.since > 10 end
local function noPower(d) return d.e and d.emax and d.emax > 0 and d.e <= 0 end
local function percent(x) return math.floor((x or 0) * 100) .. "%" end
local function stateOf(d)
  if d.gone then return "Can't be read", C.bad end
  if d.kind == "builder" then
    local b = d.b or {}
    if not b.card then return "No card in it", C.dim end
    if b.error and b.error ~= "" and (isOn(d) or not b.position) then return b.error, C.bad end
    if b.position then
      if not isOn(d) then return "Paused at " .. percent(b.progress), C.warn end
      if noPower(d) then return "No power", C.bad end
      if stuck(d) then return "Stuck at " .. percent(b.progress), C.warn end
      return "Working, " .. percent(b.progress), C.good
    end
    return "Not working", C.dim
  elseif d.kind == "shield" then
    local i = d.st.details or {}
    if not i.isShieldComposed then return "Not built", C.dim end
    if noPower(d) then return "No power", C.bad end
    if i.isShieldActive then return "Up", C.good end
    return "Down", C.warn
  elseif d.kind == "xnet" then
    if noPower(d) then return "No power", C.bad end
    return #(d.ch or {}) .. " of 8 channels", C.good
  elseif d.kind == "dialer" then local n = #(d.tr or {}); return n .. (n == 1 and " transmitter" or " transmitters"), C.good end
  if isOn(d) == false then return "Off", C.dim end
  if d.kind ~= "cell" and d.id ~= "rftoolspower:coalgenerator" and d.id ~= "rftoolspower:blazing_generator" and noPower(d) then return "No power", C.bad end
  if isOn(d) then return "On", C.good end
  return "Ready", C.text
end

-- RFTools has no real off switch: "off" is a redstone mode the signal doesn't meet. Going on puts the old mode back if that runs it.
local function power(d, on)
  if on then
    local mode = cfg.off[d.name]
    cfg.off[d.name] = nil; save()
    if mode and mode ~= "ignored" then
      call(d, "setRedstoneMode", mode)
      if call(d, "isEnabled") == true then return true end
    end
    return call(d, "setEnabled", true)
  end
  local mode = call(d, "getRedstoneMode")
  local ok, err = call(d, "setEnabled", false)
  if ok and type(mode) == "string" and cfg.off[d.name] == nil then cfg.off[d.name] = mode; save() end
  return ok, err
end

---------------------------------------------------------------- storage for the item grids
local function storages()
  local out = {}
  for _, k in ipairs { { "rs_bridge", "RS" }, { "me_bridge", "AE2" } } do
    for i, n in ipairs(K.names(k[1])) do out[#out + 1] = { name = n, text = k[2] .. (i > 1 and " " .. i or ""), read = function() return peripheral.call(n, "getItems", {}) end } end
  end
  for _, d in ipairs(all(STORE)) do out[#out + 1] = { name = d.name, text = labelOf(d), read = function() return peripheral.call(d.name, "listItems") end } end
  return out
end

---------------------------------------------------------------- panes
local PANES, PREFIX = {}, {}      -- { tab=, pane=, view=, sel=, pick= option being edited, from= page of the lines, id= device picked }
local VIEW = {}                   -- VIEW[tab][view](P, d) -> { name, state, color, lines, acts, edit, grid, cells }
local draw

local armed = {}
-- true on the second click within 5 seconds
local function sure(key, text)
  if armed[key] and os.clock() - armed[key] < 5 then armed = {}; return true end
  armed = { [key] = os.clock() }
  say(text .. ". Click again", C.warn)
  return false
end
local function report(ok, err, good)
  if ok then if good then say(good) end else say(err or "That didn't work", C.bad) end
  return ok
end
local function did(good, ok, err) return report(ok, err, good) end
local function go(P, view) P.view, P.from, P.pick, P.refill = view, 0, nil, true end
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function itemId(s) s = trim(s):lower():gsub(" ", "_"); return s:find(":") and s or "minecraft:" .. s end
local function pos(p) return p.x .. " " .. p.y .. " " .. p.z end

local function shown(v) if v == true then return "Yes" elseif v == false then return "No" elseif v == nil or v == "" then return "-" end return tostring(v) end
-- One setting as a line. o = { key=, text=, value=, list={values}, names={[value]=text}, min=, max=, step=, clear=true, str=true, tip=, set=function(v) }
-- Lists and yes/no change on click; numbers and texts are picked and changed in the edit row.
local function option(P, o)
  local val = o.names and o.names[o.value] or shown(o.value)
  local editing = o.step or o.str
  local tip = { o.text .. ": " .. val }
  for _, t in ipairs(type(o.tip) == "table" and o.tip or { o.tip }) do tip[#tip + 1] = t end
  tip[#tip + 1] = editing and "Click, then change it below" or "Click for the next one, shift for the one before"
  return { opt = true, option = o, tip = tip, off = o.off, text = (editing and P.pick == o.key and ">" or "") .. o.text .. ": " .. val, fn = function(who, shift)
    if editing then P.pick, P.refill = o.key, true; return end
    local v
    if o.list then
      local at = shift and 1 or 0
      for i, x in ipairs(o.list) do if x == o.value then at = i end end
      v = o.list[(at - 1 + (shift and -1 or 1)) % #o.list + 1]
    else v = not o.value end
    report(o.set(v))
  end }
end
local function optionEdit(o)
  local function put(v)
    if o.str then return report(o.set(trim(v))) end
    if trim(v) == "" and o.clear then return report(o.set("")) end
    local n = tonumber((tostring(v):gsub(",", "")))
    if not n then return say("Type a number", C.warn) end
    n = math.floor(n / (o.grid or 1) + 0.5) * (o.grid or 1)
    local ok = report(o.set(math.max(o.min or 0, math.min(o.max or 2000000000, n))))
    return ok
  end
  return { hint = o.clear and "None" or o.text, steps = o.step ~= nil, value = o.value == nil and "" or o.value, keep = true,
    tip = o.step and { o.text .. (o.max and ", " .. (o.min or 0) .. " to " .. o.max or ""), "- and + change it by " .. o.step .. ", with shift by " .. o.step * 10 } or o.tip or o.text,
    submit = put, step = o.step and function(dir, shift) put((tonumber(o.value) or 0) + dir * o.step * (shift and 10 or 1)) end }
end
local function options(P, list) local out = {}; for i, o in ipairs(list) do out[i] = option(P, o) end return out end
local function rename(d)
  return { hint = "New name", tip = { "Type a name for it and press Enter.", "Empty: back to the normal name." }, submit = function(text)
    text = trim(text)
    cfg.names[d.name] = text ~= "" and text:sub(1, 32) or nil; save()
    say(text ~= "" and "Now called " .. text or "Back to its normal name")
  end }
end
local SIGNAL = { ignored = "ignored", on = "needed", off = "stops it" }
local function redstone(d, before)
  return { key = "rs", text = "Signal", value = d.st.redstoneMode, list = { "ignored", "off", "on" }, names = SIGNAL, tip = "What a redstone signal does to it", set = function(v)
    if before and not before() then return true end
    cfg.off[d.name] = nil; save()
    return call(d, "setRedstoneMode", v)
  end }
end
local function energyLine(d, l) if d.e and d.emax and d.emax > 0 then l[#l + 1] = { bar = d.e / d.emax, text = short(d.e) .. "/" .. short(d.emax) .. " FE", color = d.e <= 0 and 0xCC4C4C or 0x57A64E } end end
local function powerAct(d) return isOn(d) ~= nil and { isOn(d) and "Turn off" or "Turn on", function() local on = not isOn(d); report(power(d, on)) end, tip = "RFTools has no off switch, so this uses its redstone mode" } or nil end
local function back(P, view) return { "Back", function() go(P, view or "info") end } end

local function settle(P)           -- the picked block, or the first one
  local list = all(P.tab)
  for _, d in ipairs(list) do if d.name == P.sel then return d, list end end
  P.sel = list[1] and list[1].name
  go(P, "info")
  return list[1], list
end
-- most tabs list their blocks on the left
local function deviceRows(P)
  local d, list = settle(P)
  local rows = {}
  for _, x in ipairs(list) do
    local t, c = stateOf(x)
    rows[#rows + 1] = { key = x.name, text = labelOf(x), item = x.icon, color = c, tip = { labelOf(x), t, x.name } }
  end
  return rows, d
end

---------------------------------------------------------------- teleporters
local function placeName(n, p) return n and n ~= "" and n or p and "At " .. p.x .. " " .. p.z or "No name" end
local function teleRows(P)
  local rows, pick = {}, nil
  for _, d in ipairs(all(TELE)) do
    for _, t in ipairs(d.tr or {}) do
      local key = d.name .. "|" .. pos(t.pos)
      local row = { key = key, text = placeName(t.name, t.pos), item = "rftoolsutility:matter_transmitter", color = t.dialed and C.good or C.dim, dev = d, tr = t,
        tip = { placeName(t.name, t.pos), "At " .. pos(t.pos), t.dialed and "Goes to " .. placeName(t.dialed.name, t.dialed) or "Not dialed", labelOf(d) } }
      rows[#rows + 1] = row
      if key == P.sel then pick = row end
    end
  end
  if not pick then pick = rows[1]; go(P, "info") end
  P.sel = pick and pick.key
  return rows, pick, #all(TELE) == 0 and "No dialer" or "No transmitter"
end
VIEW[TELE] = { info = function(P, r)
  local d, t = r.dev, r.tr
  local list, err = listOf(d, "getReceivers")
  local find = (P.find or ""):lower()
  table.sort(list, function(a, b) return placeName(a.name, a):lower() < placeName(b.name, b):lower() end)
  local lines = {}
  for _, x in ipairs(list) do
    local name = placeName(x.name, x)
    local here = t.dialed and t.dialed.x == x.x and t.dialed.y == x.y and t.dialed.z == x.z and t.dialed.dimension == x.dimension
    if name:lower():find(find, 1, true) then lines[#lines + 1] = { opt = true, text = (here and ">" or "") .. name, tip = { name, pos(x) .. " in " .. K.pretty(x.dimension or "?"), "Click to dial" .. (P.once and ", for one trip" or "") }, fn = function()
      local ok, e = call(d, "dial", t, x, P.once or false)
      report(ok, e, "Dialed " .. name .. (P.once and " for one trip" or ""))
    end } end
  end
  if #lines == 0 then lines[1] = { text = err or find ~= "" and "None called that" or "No receivers", color = C.dim, tip = err } end
  return { name = placeName(t.name, t.pos), state = t.dialed and "To " .. placeName(t.dialed.name, t.dialed) or "Not dialed", color = t.dialed and C.good or C.dim, lines = lines,
    acts = { { "Hang up", function() local ok, e = call(d, "interrupt", t); report(ok, e, "Hung up") end, off = not t.dialed },
      { "Once: " .. (P.once and "on" or "off"), function() P.once = not P.once end, tip = "On: the next dial works for one trip" } },
    edit = { hint = "Find..", tip = "Type part of a receiver's name, then Enter", value = P.find or "", submit = function(s) P.find = trim(s); P.from = 0 end, keep = true } }
end }

---------------------------------------------------------------- crafters
local MODES = { Ext = "output slots", Int = "for next recipe", ExtC = "both" }
VIEW[CRAFT] = {}
VIEW[CRAFT].info = function(P, d)
  local t, c = stateOf(d)
  local lines = {}
  P.recipes = listOf(d, "getRecipes")
  local bySlot, last = {}, tonumber((d.st.details or {}).supportedRecipes) or 2 * 2 ^ ((tonumber(d.id:match("%d$")) or 1) - 1)
  for _, r in ipairs(P.recipes) do bySlot[r.slot] = r end
  for i = 1, last do
    local r = bySlot[i]
    local has = r and r.grid and next(r.grid)
    local text = has and (r.result and K.pretty(r.result.name) or "No such recipe") or "empty"
    lines[i] = { opt = true, text = i .. ": " .. text, tip = { "Recipe " .. i .. ": " .. text, has and "Result goes to " .. (MODES[r.mode] or r.mode) or nil, "Click to change it" }, fn = function()
      P.slot, P.grid, P.cell = i, {}, 1
      for k, v in pairs(has and r.grid or {}) do P.grid[tonumber(k)] = v end
      P.mode, P.keepOne, P.result = r and r.mode or "Ext", r and r.keep or "All", has and r.result or nil
      go(P, "recipe")
    end }
  end
  local speed = (d.st.settings or {}).speedMode
  return { name = labelOf(d), state = t, color = c, lines = lines, edit = rename(d),
    acts = { powerAct(d), { "Fast: " .. (speed == "Fast" and "on" or "off"), function() report(call(d, "setSetting", "speedMode", speed == "Fast" and "Slow" or "Fast")) end, tip = "Crafts faster, for more power" },
      { "Set up", function() go(P, "set") end, tip = "Redstone and power" } } }
end
VIEW[CRAFT].set = function(P, d)
  local l = options(P, { redstone(d) })
  energyLine(d, l)
  return { name = labelOf(d), state = "Set up", lines = l, acts = { back(P) } }
end
VIEW[CRAFT].recipe = function(P, d)
  local cells = {}
  for i = 1, 9 do
    local it = P.grid[i]
    cells[i] = { item = it, x = 131 + (i - 1) % 3 * 21, y = 43 + math.floor((i - 1) / 3) * 19, text = not it and (i == P.cell and "*" or "") or nil,
      tip = { "Cell " .. i .. ": " .. (it and K.pretty(it) or "empty"), "Click: pick this cell. Shift-click: empty it" }, fn = function(_, shift) P.cell = i; if shift then P.grid[i] = nil; P.result = nil end end }
  end
  local r = P.result
  local cur = P.grid[P.cell]
  local lines = {}
  lines[6] = { text = "Cell " .. P.cell .. ": " .. (cur and K.pretty(cur) or "empty"), color = C.dim }
  lines[7] = option(P, { key = "mode", text = "To", value = P.mode, list = { "Ext", "Int", "ExtC" }, names = MODES, tip = "Where the result goes: the output slots, back in for the next recipe, or both", set = function(v) P.mode = v; return true end })
  local function put(id) P.grid[P.cell] = id; P.cell = P.cell % 9 + 1; P.result = nil end
  return { name = "Recipe " .. P.slot, state = r and K.pretty(r.name) .. (r.count and r.count > 1 and " x" .. r.count or "") or "Click items", color = r and C.good or C.dim, lines = lines, cells = cells, result = r and r.name or false,
    grid = true, onItem = function(item) put(item.name) end,
    edit = { hint = "Search..", tip = { "Finds items in storage. For one you don't have:", "type its full id, like minecraft:stick, and press Enter" }, noOk = true, submit = function(s)
      if trim(s):find(":") then put(itemId(s)); P.refill = true end
    end },
    acts = { back(P), { "Save", function()
      if not next(P.grid) then return say("The grid is empty", C.warn) end
      local res, err = call(d, "setRecipe", P.slot, P.grid, { mode = P.mode, keep = P.keepOne })
      if not res then return report(nil, err) end
      P.result = type(res) == "table" and res.result or nil
      say("Saved: makes " .. (P.result and K.pretty(P.result.name) or "nothing"))
    end }, { "Keep: " .. (P.keepOne == "Keep" and "1" or "0"), function() P.keepOne = P.keepOne == "Keep" and "All" or "Keep" end, tip = { "1: leaves one of each ingredient in the crafter", "0: uses everything" } },
      { "Erase", function() if sure("erase" .. d.name .. P.slot, "Removes this recipe") then if did("Recipe removed", call(d, "clearRecipe", P.slot)) then go(P, "info") end end end } } }
end

---------------------------------------------------------------- builders and shields
local function boxOf(b)
  if b.area then return b.area.min, b.area.max, b.area.size end
  if b.min and b.max then return b.min, b.max, { x = b.max.x - b.min.x + 1, y = b.max.y - b.min.y + 1, z = b.max.z - b.min.z + 1 } end
end
local function cardName(b)
  local n = b.card and (b.card.displayName or K.pretty(b.card.name)) or "No card"
  return n:match("^Shape Card %((.+)%)$") or n
end
local function digs(b) return b.card and (b.card.name:find("quarry") or b.card.name:find("void") or b.card.name:find("pump")) end
local function isChamber(b) return b.card and b.card.name:find("space_chamber") end
-- Pausing: a space chamber job without loop ignores the redstone mode, so that one has to be cancelled.
local function stopBuilder(d)
  local ok, err = power(d, false)
  if ok and d.b and isChamber(d.b) and not d.b.loop then call(d, "restart") end
  return ok, err
end
local function cancelBuilder(d)
  local ok, err = power(d, false)
  if not ok then return ok, err end
  if d.b.loop then
    call(d, "setBuilder", { loop = false }); ok, err = call(d, "restart"); call(d, "setBuilder", { loop = true })
    return ok, err
  end
  return call(d, "restart")
end
local function startBuilder(d, fresh)
  if fresh then local ok, err = cancelBuilder(d); if not ok then return ok, err end end
  cfg.off[d.name] = nil; save()
  local ok, err = call(d, "setEnabled", true)
  if not ok then return ok, err end
  local b = call(d, "getBuilder")
  if type(b) == "table" and b.position then return true end
  return call(d, "restart")       -- on a running job this would stop it, so only without one
end
VIEW[BUILD] = {}
VIEW[BUILD].info = function(P, d)
  local t, c = stateOf(d)
  local lines = {}
  if d.kind == "builder" then
    local b = d.b or {}
    local lo, hi, size = boxOf(b)
    lines[1] = { text = cardName(b), tip = b.card and { cardName(b), b.card.name } }
    if b.position then lines[#lines + 1] = { bar = b.progress or 0, text = "At " .. pos(b.position), color = isOn(d) and 0x57A64E or 0xD9902F } end
    if size and b.card then
      lines[#lines + 1] = { text = "Area " .. size.x .. "x" .. size.y .. "x" .. size.z, color = C.dim, tip = { "From " .. pos(lo), "to " .. pos(hi) } }
      lines[#lines + 1] = { text = "Height " .. lo.y .. " to " .. hi.y, color = C.dim }
    end
    energyLine(d, lines)
    if stuck(d) then lines[#lines + 1] = { text = "Can't go on", color = C.warn, tip = { "It has been at the same block for a while.", "Its chest may be missing or full, or it needs blocks to place." } } end
    if not b.card then lines[#lines + 1] = { text = "Put in a shape card", color = C.dim }; lines[#lines + 1] = { text = "or a chamber card", color = C.dim } end
    local busy = b.position and isOn(d)
    return { name = labelOf(d), state = t, color = c, lines = lines, edit = rename(d), acts = {
      busy and { isChamber(b) and "Stop" or "Pause", function() report(stopBuilder(d)); say(isChamber(b) and "Stopped" or "Paused") end, tip = isChamber(b) and "This kind of job can't be paused" or "Keeps its place" }
        or { b.position and "Go on" or "Start", function() P.fresh = false; go(P, "confirm"); P.asked = os.clock() end, off = not b.card, tip = "Shows what it will do first" },
      { "Settings", function() go(P, "set") end },
      -- the last place is where "Start now" appears, so nothing that leads there may sit in it
      b.position and not busy and { "Restart", function() P.fresh = true; go(P, "confirm"); P.asked = os.clock() end, tip = "From the beginning" } or nil,
      b.position and { "Cancel", function() if sure("cancel" .. d.name, "Forgets how far it got") then local ok, e = cancelBuilder(d); report(ok, e, "Cancelled") end end, tip = "Stops and forgets how far it got. Click twice" } or nil } }
  end
  local s, i = d.st.settings or {}, d.st.details or {}
  P.filters = listOf(d, "getFilters")
  lines[1] = { text = i.isShieldComposed and "Built" or "Not built", color = i.isShieldComposed and C.text or C.dim }
  lines[2] = { text = "Looks: " .. (({ [0] = "invisible", "shield", "mimic", "see-through", "solid" })[s.shieldVisMode] or "?"), color = C.dim }
  lines[3] = { text = #P.filters .. (#P.filters == 1 and " filter" or " filters"), color = C.dim }
  energyLine(d, lines)
  local built = i.isShieldComposed
  return { name = labelOf(d), state = t, color = c, lines = lines, edit = rename(d), acts = {
    powerAct(d),
    { built and "Take down" or "Build", function()
      if built and not sure("shield" .. d.name, "Takes the whole shield down") then return end
      local ok, e = call(d, "setComposed", not built); report(ok, e, built and "Shield taken down" or "Shield built")
    end, tip = built and "Turns it back into template blocks. Click twice" or "Uses the template blocks touching the projector" },
    { "Settings", function() go(P, "set") end }, { "Filters", function() go(P, "filters") end, tip = "Who gets through, who is stopped, who gets hurt" } } }
end
VIEW[BUILD].confirm = function(P, d)
  local b = d.b or {}
  if d.kind ~= "builder" or not b.card or b.position and isOn(d) then go(P, "info"); return VIEW[BUILD].info(P, d) end
  local lo, hi, size = boxOf(b)
  local verb = isChamber(b) and ({ Copy = "Copies blocks", Move = "Moves blocks", Swap = "Swaps blocks", Back = "Moves blocks back", Collect = "Collects blocks" })[b.mode] or digs(b) and "DIGS OUT BLOCKS" or b.card.name:find("liquid") and "Places liquid" or "Places blocks"
  local lines = { { text = verb, color = digs(b) and C.bad or C.warn }, { text = cardName(b) } }
  if size then
    lines[3] = { text = size.x .. " x " .. size.y .. " x " .. size.z .. " blocks" }
    lines[4] = { text = "From " .. pos(lo) }
    lines[5] = { text = "to " .. pos(hi) }
  else lines[3] = { text = "Area not known yet", color = C.warn } end
  if b.position and not P.fresh then lines[6] = { text = "Goes on at " .. percent(b.progress), color = C.dim } end
  if b.loop then lines[7] = { text = "Then starts again", color = C.warn, tip = "Loop is on in its settings" } end
  return { name = labelOf(d), state = "Start this?", color = C.warn, lines = lines, acts = { back(P), nil, nil,
    { "Start now", function()
      if os.clock() - (P.asked or 0) < 0.5 then return end        -- the tail of a double click
      go(P, "info")
      local ok, e = startBuilder(d, P.fresh); report(ok, e, labelOf(d) .. " started")
    end } } }
end
local ANCHOR = { ["0"] = "front left", ["90"] = "front right", ["180"] = "top left", ["270"] = "top right" }
VIEW[BUILD].set = function(P, d)
  local l
  if d.kind == "builder" then
    local b = d.b or {}
    -- Mode, anchor and rotation make RFTools begin again, so they are only changed on a builder that is off and has no job.
    local function careful(key) return function(v)
      if b.position then return nil, "Cancel the job first" end
      local mode, on = d.st.redstoneMode, isOn(d)
      if on then call(d, "setEnabled", false) end
      local ok, err = call(d, "setBuilder", { [key] = v })
      if on then
        if b.loop then say("Turned off, so it doesn't start by itself", C.warn); cfg.off[d.name] = nil; save(); return ok, err end
        call(d, "setRedstoneMode", mode)
      end
      return ok, err
    end end
    local function plain(key) return function(v) return call(d, "setBuilder", { [key] = v }) end end
    l = {}
    if isChamber(b) then
      l[#l + 1] = { key = "mode", text = "Mode", value = b.mode, list = { "Copy", "Move", "Swap", "Back", "Collect" }, set = careful("mode") }
      l[#l + 1] = { key = "rotate", text = "Rotate", value = b.rotate, list = { "0", "90", "180", "270" }, set = careful("rotate") }
      l[#l + 1] = { key = "entities", text = "Move mobs too", value = b.entities, set = plain("entities") }
    end
    l[#l + 1] = { key = "anchor", text = "Anchor", value = b.anchor, list = { "0", "90", "180", "270" }, names = ANCHOR, tip = "Which corner of the area the builder is at. Changing it moves the area", set = careful("anchor") }
    l[#l + 1] = { key = "wait", text = "Wait if stuck", value = b.wait, tip = "Yes: waits when its chest is full or empty. No: skips the block", set = plain("wait") }
    l[#l + 1] = { key = "loop", text = "Loop", value = b.loop, tip = "Starts over when it is done", set = careful("loop") }
    l[#l + 1] = { key = "support", text = "Show area", value = b.support, tip = "Marks the area with see-through support blocks", set = careful("support") }
    l[#l + 1] = { key = "highlight", text = "Outline", value = b.highlight, tip = "Outlines the block it is working on", set = plain("highlight") }
    l[#l + 1] = { key = "silent", text = "Silent", value = b.silent, set = plain("silent") }
    l[#l + 1] = redstone(d, function() return not b.position or sure("signal" .. d.name, "It may go on digging") end)
  else
    local s = d.st.settings or {}
    local function put(key) return function(v) return call(d, "setSetting", key, v) end end
    l = { { key = "vis", text = "Looks", value = s.shieldVisMode, list = { 0, 1, 2, 3, 4 }, names = { [0] = "invisible", "shield", "mimic", "clear", "solid" }, set = put("shieldVisMode") },
      { key = "tex", text = "Pattern", value = s.shieldTexture, list = { 0, 1 }, names = { [0] = "shield", "rain" }, set = put("shieldTexture") },
      { key = "dmg", text = "Hurts as", value = s.damageMode, list = { 0, 1 }, names = { [0] = "generic", "player" }, tip = "Player damage makes mobs drop XP and rare loot, but costs more", set = put("damageMode") },
      { key = "light", text = "Gives light", value = s.light, set = put("light") },
      { key = "color", text = "Colour", str = true, value = string.format("%06X", s.color or 0), tip = "Six digits, like FF8800", set = function(v)
        local n = tonumber(v, 16); if not n or #v ~= 6 then return nil, "Type six digits, like FF8800" end
        return call(d, "setSetting", "color", n)
      end }, redstone(d) }
  end
  return { name = labelOf(d), state = "Settings", lines = options(P, l), acts = { back(P) } }
end
local WHO = { "default", "animal", "hostile", "item", "player" }
local WHON = { default = "Anything", animal = "Animals", hostile = "Monsters", item = "Items", player = "Players" }
local DOES = { [0] = "pass", "stop", "hurt", "stop+hurt" }
VIEW[BUILD].filters = function(P, d)
  if d.kind ~= "shield" then go(P, "info"); return VIEW[BUILD].info(P, d) end
  local list = listOf(d, "getFilters")
  P.what, P.does = P.what or "hostile", P.does or 1
  if P.filter and P.filter > #list then P.filter = nil end
  local lines = {}
  for i, f in ipairs(list) do
    local who = f.player and f.player ~= "" and f.player or WHON[f.type] or K.pretty(f.type)
    lines[i] = { opt = true, text = (P.filter == i and ">" or "") .. who .. ": " .. (DOES[f.action] or f.action), tip = { who .. ": " .. (DOES[f.action] or f.action), "The first one that fits counts.", "Click to pick it" }, fn = function() P.filter = P.filter ~= i and i or nil end }
  end
  local function run(cmd, p) return report(call(d, "runCommand", "shield." .. cmd, p)) end
  if P.filter then
    return { name = "Filters", state = "Top one counts first", color = C.dim, lines = lines, acts = { { "Back", function() P.filter = nil end },
      { "Remove", function() run("delFilter", { selected = P.filter - 1 }); P.filter = nil end },
      { "Up", function() run("upFilter", { selected = P.filter - 1 }); P.filter = P.filter - 1 end, off = P.filter == 1 },
      { "Down", function() run("downFilter", { selected = P.filter - 1 }); P.filter = P.filter + 1 end, off = P.filter == #list } } }
  end
  if #list == 0 then lines[1] = { text = "No filters: nothing", color = C.dim }; lines[2] = { text = "is stopped or hurt", color = C.dim } end
  local function add(player)
    if P.what == "player" and trim(player) ~= "" then player = trim(player) else player = "" end
    if run("addFilter", { action = P.does, type = P.what, player = player, selected = -1 }) then say("Added: " .. (player ~= "" and player or WHON[P.what]) .. ", " .. DOES[P.does]) end
  end
  return { name = "Filters", state = "Top one counts first", color = C.dim, lines = lines,
    edit = P.what == "player" and { hint = "Name", tip = "One player's name, or empty for all players", submit = add } or nil,
    acts = { back(P), { "Add", function(who) add(P.what == "player" and app:typed(who, P.pane.id .. "edit") or "") end, tip = "Adds the choice below: " .. WHON[P.what] .. ", " .. DOES[P.does] },
      { fit(WHON[P.what], 54), function(_, back) for i, x in ipairs(WHO) do if x == P.what then P.what = WHO[(i - 1 + (back and -1 or 1)) % #WHO + 1]; break end end end, tip = "Who the new filter is about" },
      { DOES[P.does], function() P.does = (P.does + 1) % 4 end, tip = "What the shield does to them" } } }
end

---------------------------------------------------------------- storage scanners
VIEW[STORE] = {}
VIEW[STORE].info = function(P, d)
  local t, c = stateOf(d)
  local n, kinds = 0, 0
  for _, it in ipairs(P.items or {}) do n, kinds = n + (it.count or 0), kinds + 1 end
  local lines = { { text = short(n) .. " items", tip = n .. " items" }, { text = kinds .. " kinds", color = C.dim }, { text = "Radius " .. ((d.st.settings or {}).radius or "?"), color = C.dim } }
  energyLine(d, lines)
  lines[#lines + 1] = { text = "Click: a stack", color = C.dim, tip = { "Click an item: a stack goes to your inventory.", "Right-click: one. Shift-click: nine stacks.", "Drop an item on the grid to store it." } }
  lines[#lines + 1] = { text = "Right-click: one", color = C.dim }
  lines[#lines + 1] = { text = "Drop to store", color = C.dim }
  local list = all(STORE)
  return { name = labelOf(d), state = t, color = c, lines = lines, grid = true, scanner = d, edit = { hint = "Search..", noOk = true, tip = "Finds items. @mod works too.", submit = function() end }, acts = {
    { "Stores", function() go(P, "stores") end, tip = "The inventories it found, and which ones may be filled" }, { "Settings", function() go(P, "set") end },
    #list > 1 and { "Next", function() for i, x in ipairs(list) do if x == d then P.sel = list[i % #list + 1].name; P.fedAt = nil; break end end end, tip = "The next storage scanner" } or nil } ,
    onItem = function(item, who, button, shift)
      local want = math.min(button == "right" and 1 or shift and 576 or 64, item.count or 64)
      local got, err = call(d, "pushItem", app.TN, item.name, want)
      if not tonumber(got) then return report(nil, err) end
      local left = 0
      for s, it in pairs(app.T.list()) do
        pcall(app.T.givePlayer, who, s)
      end
      for s, it in pairs(app.T.list()) do left = left + it.count; pcall(peripheral.call, d.name, "pullItem", app.TN, s) end
      P.fedAt = nil
      if left > 0 then return say("Your inventory is full, " .. left .. " went back", C.warn) end
      say(got == 0 and "Got nothing, is there power?" or "Got " .. got .. " " .. K.pretty(item.name), got == 0 and C.warn or C.good)
    end }
end
VIEW[STORE].stores = function(P, d)
  local list = listOf(d, "getInventories")
  local lines = {}
  for i, s in ipairs(list) do
    lines[i] = { opt = true, text = (s.routable and "+" or "-") .. " " .. K.pretty(s.block), tip = { K.pretty(s.block) .. " at " .. pos(s.pos), s.routable and "New items may go in" or "Nothing is put in", "Click to change that" },
      fn = function() report(call(d, "setRoutable", s.pos, not s.routable)) end }
  end
  if #lines == 0 then lines[1] = { text = "None in its radius", color = C.warn } end
  return { name = "Stores", state = "+ may be filled", color = C.dim, lines = lines, acts = { back(P) } }
end
VIEW[STORE].set = function(P, d)
  local s = d.st.settings or {}
  return { name = labelOf(d), state = "Settings", edit = rename(d), acts = { back(P) }, lines = options(P, {
    { key = "radius", text = "Radius", value = s.radius, step = 1, min = 0, max = 20, set = function(v) return call(d, "setSetting", "radius", v) end },
    { key = "export", text = "To its own grid", value = s.export, set = function(v) return call(d, "setSetting", "export", v) end },
    { key = "wide", text = "Wide screen", value = s.openWideView, set = function(v) return call(d, "setSetting", "openWideView", v) end } }) }
end

---------------------------------------------------------------- XNet
local TYPES = { ["xnet.item"] = "Items", ["xnet.fluid"] = "Fluids", ["xnet.energy"] = "Energy", ["xnet.logic"] = "Logic", ["rftools.storage"] = "Storage" }
local TICON = { ["xnet.item"] = "minecraft:chest", ["xnet.fluid"] = "minecraft:water_bucket", ["xnet.energy"] = "minecraft:redstone", ["xnet.logic"] = "minecraft:repeater", ["rftools.storage"] = "rftoolsstorage:storage_scanner" }
local MODEKEY = { ["xnet.item"] = "itemMode", ["xnet.fluid"] = "fluidMode", ["xnet.energy"] = "energyMode" }
local COLORS = { "OFF", "WHITE", "RED", "GREEN", "BLUE", "YELLOW", "CYAN", "PURPLE", "ORANGE" }
local SENSOR = { "OFF", "ITEM", "FLUID", "ENERGY", "RS" }
local OPS = { "EQUAL", "NOTEQUAL", "LESS", "GREATER", "LESSOREQUAL", "GREATOROREQUAL" }
local OPN = { EQUAL = "=", NOTEQUAL = "not", LESS = "<", GREATER = ">", LESSOREQUAL = "<=", GREATOROREQUAL = ">=" }
local LOW = setmetatable({}, { __index = function(_, k) return type(k) == "string" and k:lower():gsub("_", " ") or nil end })
local function xnetRows(P)
  local rows, pick = {}, nil
  local ctrl = all(XNET)
  for _, d in ipairs(ctrl) do
    for _, c in ipairs(d.ch or {}) do
      local name = c.name and c.name ~= "" and c.name or (TYPES[c.type] or c.type)
      local r = { key = d.name .. "|" .. c.channel, dev = d, ch = c, text = c.channel .. " " .. name, item = TICON[c.type], color = c.enabled and C.good or C.dim,
        tip = { "Channel " .. c.channel .. ": " .. name, (TYPES[c.type] or c.type) .. ", " .. #c.connectors .. " connectors, " .. (c.enabled and "on" or "off"), labelOf(d) } }
      rows[#rows + 1] = r
      if r.key == P.sel then pick = r end
    end
    if #(d.ch or {}) < 8 then
      local r = { key = d.name .. "|new", dev = d, text = "+ Channel" .. (#ctrl > 1 and " " .. (d.name:match("%d+$") or d.name) or ""), color = C.blue, tip = { "Make a channel on " .. labelOf(d), stateOf(d) } }
      rows[#rows + 1] = r
      if r.key == P.sel then pick = r end
    end
  end
  if not pick then pick = rows[1]; go(P, "info") end
  P.sel = pick and pick.key
  return rows, pick, "No controller"
end
local function same(a, b) return a and b and a.x == b.x and a.y == b.y and a.z == b.z and a.side == b.side end
local function setCh(r, t) local ok, e = call(r.dev, "setChannel", r.ch.channel, t); return ok, e end
local function blocksOf(d)
  local list, err = listOf(d, "getConnectedBlocks")
  for _, b in ipairs(list) do b.text = b.name and b.name ~= "" and b.name or b.block end
  return list, err
end
local function doesWhat(ch, s)
  local m = s and s[MODEKEY[ch.type] or ""] or s and s.energymode
  if ch.type == "xnet.logic" and s then return s.logicMode == "OUTPUT" and "signal" or "sensor" end
  return m == "EXT" and "out" or m == "INS" and "in" or ""
end
VIEW[XNET] = {}
VIEW[XNET].info = function(P, r)
  local d, ch = r.dev, r.ch
  if not ch then
    local lines = {}
    local free, used = nil, {}
    for _, c in ipairs(d.ch or {}) do used[c.channel] = true end
    for i = 8, 1, -1 do if not used[i] then free = i end end
    for _, t in ipairs(listOf(d, "getChannelTypes")) do if t ~= "xnet.none" then lines[#lines + 1] = { opt = true, text = TYPES[t] or t, fn = function()
      if did("Channel " .. free .. " made. Now add blocks to it", call(d, "createChannel", free, t)) then P.sel = d.name .. "|" .. free; go(P, "add") end
    end } end end
    energyLine(d, lines)
    return { name = labelOf(d), state = "New channel " .. tostring(free), color = C.blue, lines = lines, edit = rename(d), acts = {} }
  end
  local blocks, lines = blocksOf(d), {}
  for _, c in ipairs(ch.connectors) do
    local text = pos(c)
    for _, b in ipairs(blocks) do if same(b, c) then text = b.text end end
    local does = doesWhat(ch, c.settings)
    lines[#lines + 1] = { opt = true, text = fit(text, 114 - (does ~= "" and #does * 6 + 12 or 0)) .. (does ~= "" and ": " .. does or ""), tip = { text .. (does ~= "" and ", " .. does or ""), "At " .. pos(c) .. ", its " .. c.side .. " side", "Click for its settings" },
      fn = function() P.con = { x = c.x, y = c.y, z = c.z, side = c.side, text = text }; go(P, "con") end }
  end
  if #lines == 0 then lines[1] = { text = "No blocks on it yet", color = C.warn } end
  return { name = r.text, state = (TYPES[ch.type] or ch.type) .. (ch.enabled and ", on" or ", off"), color = ch.enabled and C.good or C.dim, lines = lines,
    edit = { hint = "Name", value = ch.name or "", keep = true, tip = "The channel's name", submit = function(s) report(setCh(r, { name = trim(s) })) end }, acts = {
      { ch.enabled and "Turn off" or "Turn on", function() report(setCh(r, { enabled = not ch.enabled })) end }, { "Add block", function() go(P, "add") end },
      (ch.settings or {}).mode and { "Order", function() go(P, "chan") end, tip = "By priority or in turns" } or { "Power", function() go(P, "chan") end, tip = "The controller's power" },
      { "Remove", function() if sure("chan" .. r.key, "Removes the whole channel") then did("Channel removed", call(d, "removeChannel", ch.channel)) end end, tip = "Click twice" } } }
end
VIEW[XNET].chan = function(P, r)
  if not r.ch then go(P, "info"); return VIEW[XNET].info(P, r) end
  local l, m = {}, (r.ch.settings or {}).mode
  if m then l = options(P, { { key = "mode", text = "Order", value = m, list = { "PRIORITY", "ROUNDROBIN" }, names = { PRIORITY = "priority", ROUNDROBIN = "in turns" }, set = function(v) return setCh(r, { settings = { mode = v } }) end } }) end
  energyLine(r.dev, l)
  return { name = r.text, state = "Channel settings", lines = l, acts = { back(P) } }
end
VIEW[XNET].add = function(P, r)
  if not r.ch then go(P, "info"); return VIEW[XNET].info(P, r) end
  local blocks, err = blocksOf(r.dev)
  local lines = {}
  for _, b in ipairs(blocks) do
    local on = false
    for _, c in ipairs(r.ch.connectors) do if same(b, c) then on = true end end
    if not on then lines[#lines + 1] = { opt = true, text = b.text, tip = { b.text, "At " .. pos(b) .. ", its " .. b.side .. " side", "Click to add it" }, fn = function()
      if did("Added " .. b.text, call(r.dev, "setConnector", r.ch.channel, b)) then P.con = { x = b.x, y = b.y, z = b.z, side = b.side, text = b.text }; go(P, "con") end
    end } end
  end
  if #lines == 0 then lines[1] = { text = err or #blocks > 0 and "All are on it" or "No blocks connected", color = C.warn, tip = err or "The controller has to touch an XNet connector" } end
  return { name = r.text, state = "Which block?", color = C.blue, lines = lines, acts = { back(P) } }
end
local function conOf(P, r)
  for _, c in ipairs(r.ch and r.ch.connectors or {}) do if same(c, P.con) then return c end end
end
local function conSet(P, r, t) return call(r.dev, "setConnector", r.ch.channel, P.con, t) end
local INOUT = { INS = "put in", EXT = "take out" }
local function common(s, put)
  local l = { { key = "rsmode", text = "Signal", value = s.rsmode, list = { "IGNORED", "OFF", "ON", "PULSE" }, names = LOW, tip = "Works always, without, with, or once per redstone signal", set = put("rsmode") } }
  for i = 0, 3 do l[#l + 1] = { key = "color" .. i, text = "If colour " .. i + 1, value = s["color" .. i], list = COLORS, names = LOW, tip = "Only works while a logic channel sends this colour", set = put("color" .. i) } end
  return l
end
local CON = {}
CON["xnet.item"] = function(s, put, adv)
  local ext = s.itemMode == "EXT"
  local l = { { key = "m", text = "Does", value = s.itemMode, list = { "INS", "EXT" }, names = INOUT, set = put("itemMode") } }
  if ext then
    l[#l + 1] = { key = "stack", text = "Takes", value = s.stackMode, list = { "SINGLE", "STACK", "COUNT" }, names = { SINGLE = "one", STACK = "a stack", COUNT = "a number" }, set = put("stackMode") }
    if s.stackMode == "COUNT" then l[#l + 1] = { key = "n", text = "How many", value = s.extractAmount, step = 1, min = 1, max = 64, clear = true, set = put("extractAmount") } end
    l[#l + 1] = { key = "speed", text = "Every", value = (s.speed or 2) * 5, list = adv and { 5, 10, 20, 60, 100, 200 } or { 10, 20, 60, 100, 200 }, names = { [5] = "5 ticks", [10] = "10 ticks", [20] = "1 second", [60] = "3 seconds", [100] = "5 seconds", [200] = "10 seconds" }, set = function(v) return put("speed")(v / 5) end }
    l[#l + 1] = { key = "order", text = "Slots", value = s.extractMode, list = { "FIRST", "RND", "ORDER" }, names = { FIRST = "first", RND = "random", ORDER = "in turns" }, set = put("extractMode") }
  else l[#l + 1] = { key = "prio", text = "Priority", value = s.priority, step = 1, min = -100000, clear = true, tip = "Higher is filled first", set = put("priority") } end
  l[#l + 1] = { key = "count", text = ext and "Leave" or "Stop at", value = s.count, step = 16, clear = true, tip = ext and "Keeps this many in it" or "Doesn't go over this many", set = put("count") }
  l[#l + 1] = { key = "black", text = "Filter", value = s.blacklist, names = { [true] = "all but", [false] = "only" }, set = put("blacklist") }
  l[#l + 1] = { key = "tags", text = "By tag", value = s.tagsMode, set = put("tagsMode") }
  l[#l + 1] = { key = "meta", text = "Match damage", value = s.metaMode, set = put("metaMode") }
  l[#l + 1] = { key = "nbt", text = "Match data", value = s.nbtMode, set = put("nbtMode") }
  return l
end
CON["xnet.fluid"] = function(s, put, adv)
  local ext = s.fluidMode == "EXT"
  local l = { { key = "m", text = "Does", value = s.fluidMode, list = { "INS", "EXT" }, names = INOUT, set = put("fluidMode") },
    { key = "rate", text = "mB a time", value = s.rate, step = 100, min = 1, max = adv and 5000 or 1000, clear = true, set = put("rate") } }
  if ext then l[#l + 1] = { key = "speed", text = "Every", value = (s.speed or 2) * 10, list = adv and { 10, 20, 60, 100, 200 } or { 20, 60, 100, 200 }, names = { [10] = "10 ticks", [20] = "1 second", [60] = "3 seconds", [100] = "5 seconds", [200] = "10 seconds" }, set = function(v) return put("speed")(v / 10) end }
  else l[#l + 1] = { key = "prio", text = "Priority", value = s.priority, step = 1, min = -100000, clear = true, tip = "Higher is filled first", set = put("priority") } end
  l[#l + 1] = { key = "minmax", text = ext and "Leave mB" or "Stop at mB", value = s.minmax, step = 1000, clear = true, set = put("minmax") }
  return l
end
CON["xnet.energy"] = function(s, put, adv)
  local k = s.energymode ~= nil and "energymode" or "energyMode"
  local ext = s[k] == "EXT"
  local l = { { key = "m", text = "Does", value = s[k], list = { "INS", "EXT" }, names = INOUT, set = put(k) },
    { key = "rate", text = "FE/t", value = s.rate, step = 1000, min = 1, clear = true, tip = "Empty: as much as the connector can", set = put("rate") } }
  if not ext then l[#l + 1] = { key = "prio", text = "Priority", value = s.priority, step = 1, min = -100000, clear = true, tip = "Higher is filled first", set = put("priority") } end
  l[#l + 1] = { key = "minmax", text = ext and "Leave FE" or "Stop at FE", value = s.minmax, step = 10000, clear = true, set = put("minmax") }
  return l
end
local RSF = { "DIRECT", "INVERTED", "OR", "AND", "NOR", "NAND", "XOR", "XNOR", "LATCH", "COUNTER", "TIMER", "STATIC" }
local function logicLines(P, r, c, put)
  local s = c.settings
  local l = { option(P, { key = "m", text = "Does", value = s.logicMode, list = { "SENSOR", "OUTPUT" }, names = { SENSOR = "watch it", OUTPUT = "give a signal" }, set = put("logicMode") }) }
  if s.logicMode == "OUTPUT" then
    local o = s.output or {}
    local function out(k) return function(v) local n = {}; for a, b in pairs(o) do n[a] = b end n[k] = v; return conSet(P, r, { output = n }) end end
    l[#l + 1] = option(P, { key = "f", text = "Logic", value = o.RSFilter, list = c.advanced and RSF or { "DIRECT" }, names = LOW, tip = c.advanced and "How the two colours make the signal" or "The others need an advanced connector", set = out("RSFilter") })
    for i = 1, 2 do if i == 1 or c.advanced then l[#l + 1] = option(P, { key = "c" .. i, text = "Colour " .. i, value = o["RSChannel" .. i], list = COLORS, names = LOW, set = out("RSChannel" .. i) }) end end
    if o.RSFilter == "COUNTER" then l[#l + 1] = option(P, { key = "cnt", text = "Count", value = o.RSCountingHolder, step = 1, set = out("RSCountingHolder") }) end
    if o.RSFilter == "TIMER" then l[#l + 1] = option(P, { key = "tck", text = "Ticks", value = o.RSTicksHolder, step = 5, min = 5, set = out("RSTicksHolder") }) end
    l[#l + 1] = option(P, { key = "rs", text = "Strength", value = o.rsout, step = 1, min = 0, max = 15, set = out("rsout") })
  else
    for i, x in ipairs(s.sensors or {}) do
      local text = x.sensorMode == "OFF" and "off" or LOW[x.sensorMode] .. " " .. (OPN[x.operator] or "?") .. " " .. short(x.amount)
      l[#l + 1] = { opt = true, text = i .. ": " .. text, tip = { "Sensor " .. i .. ": " .. text, "Gives " .. tostring(LOW[x.outputcolor]) .. " when true", "Click to change it" }, fn = function() P.sensor = i; go(P, "sensor") end }
    end
  end
  return l
end
local FILTERS = { ["xnet.item"] = 18, ["xnet.fluid"] = 1 }
VIEW[XNET].con = function(P, r)
  local c = conOf(P, r)
  if not c then go(P, "info"); return VIEW[XNET].info(P, r) end
  local function put(k) return function(v) return conSet(P, r, { [k] = v }) end end
  local s, lines = c.settings or {}, nil
  if r.ch.type == "xnet.logic" then lines = logicLines(P, r, c, put)
  elseif CON[r.ch.type] then lines = options(P, CON[r.ch.type](s, put, c.advanced))
  else lines = {} end
  if c.settings then for _, o in ipairs(options(P, common(s, put))) do lines[#lines + 1] = o end
  else lines = { { text = "Nothing to set here", color = C.dim } } end
  local n = FILTERS[r.ch.type]
  return { name = P.con.text, state = "Channel " .. r.text .. (c.advanced and ", adv." or ""), color = C.dim, lines = lines,
    edit = { hint = "Name", tip = "Names this connector", value = "", submit = function(text)
      text = trim(text)
      if did(text == "" and "Name removed" or "Now called " .. text, call(r.dev, "nameConnector", P.con, text)) and text ~= "" then P.con.text = text end
    end },
    acts = { back(P), n and { "Filter", function() go(P, "filter") end, tip = "Which " .. (n == 1 and "fluid" or "items") } or nil,
      { "Remove", function() if sure("con" .. pos(P.con) .. P.con.side, "Takes it off this channel") then if did("Removed", call(r.dev, "removeConnector", r.ch.channel, P.con)) then go(P, "info") end end end, tip = "Click twice" } } }
end
local function filterId(v) if type(v) == "table" then return v.id or v.item or v.name end return v ~= "" and v or nil end
VIEW[XNET].filter = function(P, r)
  local c = conOf(P, r)
  local n = FILTERS[r.ch and r.ch.type or ""]
  if not c or not n then go(P, "info"); return VIEW[XNET].info(P, r) end
  local cells, free = {}, nil
  local function key(i) return n == 1 and "flt" or "flt" .. (i - 1) end
  for i = 1, n do
    local id = filterId(c.settings[key(i)])
    if not id and not free then free = i end
    cells[i] = { item = id, x = 131 + (i - 1) % 6 * 20, y = 43 + math.floor((i - 1) / 6) * 19, tip = id and { K.pretty(id), "Click to take it out" } or { "Empty" }, fn = function() if id then report(conSet(P, r, { [key(i)] = "" })) end end }
  end
  local function add(id)
    if n == 1 then free = 1 end
    if not free then return say("All 18 places are used", C.warn) end
    did("Added " .. K.pretty(id), conSet(P, r, { [key(free)] = id }))
  end
  local lines = {}
  lines[6] = { text = n == 1 and "Pick a full bucket" or "Click items to add", color = C.dim }
  if n > 1 then lines[7] = option(P, { key = "b", text = "Filter", value = c.settings.blacklist, names = { [true] = "all but", [false] = "only" }, set = function(v) return conSet(P, r, { blacklist = v }) end }) end
  return { name = P.con.text, state = n == 1 and "Which fluid" or "Which items", color = C.dim, lines = lines, cells = cells, grid = true, onItem = function(item) add(item.name) end,
    edit = { hint = "Search..", noOk = true, tip = { "Finds items in storage. For one you don't have:", "type its full id, like minecraft:stick, and press Enter" }, submit = function(s) if trim(s):find(":") then add(itemId(s)); P.refill = true end end },
    acts = { back(P, "con") } }
end
VIEW[XNET].sensor = function(P, r)
  local c = conOf(P, r)
  local all4 = c and c.settings.sensors
  local x = all4 and all4[P.sensor or 1]
  if not x then go(P, "info"); return VIEW[XNET].info(P, r) end
  local function put(k) return function(v)
    local n = {}
    for i, o in ipairs(all4) do n[i] = {}; for a, b in pairs(o) do n[i][a] = b end end
    n[P.sensor][k] = v
    return conSet(P, r, { sensors = n })
  end end
  local l = { { key = "m", text = "Watches", value = x.sensorMode, list = SENSOR, names = { OFF = "nothing", ITEM = "items", FLUID = "fluid", ENERGY = "energy", RS = "redstone" }, set = put("sensorMode") } }
  if x.sensorMode ~= "OFF" then
    l[2] = { key = "o", text = "True if", value = x.operator, list = OPS, names = OPN, set = put("operator") }
    l[3] = { key = "a", text = "Amount", value = x.amount, step = 1, min = 0, set = put("amount") }
    l[4] = { key = "c", text = "Then gives", value = x.outputcolor, list = COLORS, names = LOW, tip = "The colour other connectors can wait for", set = put("outputcolor") }
    if x.sensorMode == "ITEM" or x.sensorMode == "FLUID" then
      local id = filterId(x.filter)
      l[5] = { key = "f", text = "Of", str = true, value = id or "", names = { [""] = "anything" }, tip = x.sensorMode == "ITEM" and "An item id, like minecraft:stick. Empty: anything" or "A bucket's id, like minecraft:lava_bucket. Empty: anything",
        set = function(v) return put("filter")(v ~= "" and itemId(v) or "") end }
    end
  end
  return { name = P.con.text, state = "Sensor " .. P.sensor, color = C.dim, lines = options(P, l), acts = { back(P, "con") } }
end

---------------------------------------------------------------- everything else
local WORDS = { maxy = "Highest Y", miny = "Lowest Y", endstate = "End signal", stepcount = "Steps", endState = "End signal", totalRfPerTick = "FE/t", rfPerTick = "FE/t", rfPerTickPerSide = "FE/t a side" }
local SKIP = { rank = true, tier = true, hudPos = true, storageScannerPos = true, craftingGridContainerPos = true, version = true, channel = false }
VIEW[OTHER] = {}
VIEW[OTHER].info = function(P, d)
  local t, c = stateOf(d)
  local lines = {}
  if d.kind == "cell" then
    local n = call(d, "getNetwork")
    if type(n) == "table" and n.capacity then
      lines[1] = { bar = n.capacity > 0 and n.stored / n.capacity or 0, text = short(n.stored) .. "/" .. short(n.capacity) .. " FE", color = 0x57A64E }
      lines[2] = { text = n.blocks .. (n.blocks == 1 and " cell" or " cells"), color = C.dim }
      if n.inserted then lines[3] = { text = "In all " .. short(n.inserted), color = C.dim, tip = "Everything ever put in" }; lines[4] = { text = "Out all " .. short(n.extracted), color = C.dim, tip = "Everything ever taken out" } end
    else lines[1] = { text = "Not linked", color = C.warn, tip = "Needs a card from another dimensional cell" } end
  else
    energyLine(d, lines)
    if d.kind == "spawner" then for _, m in ipairs(listOf(d, "getMatter")) do
      if type(m) == "table" then lines[#lines + 1] = { text = K.pretty(m.name or m.item or m.type or "Matter") .. " " .. short(m.amount or m.stored or m.count or 0), color = C.dim } else lines[#lines + 1] = { text = "Matter " .. #lines .. ": " .. short(m), color = C.dim } end
    end end
    local set, keys = d.st.settings or {}, {}
    for k, v in pairs(d.st.details or {}) do if not SKIP[k] and type(v) ~= "table" and v ~= "" then keys[#keys + 1] = k end end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local v = d.st.details[k]
      local text = (WORDS[k] or K.words((k:gsub("^is(%u)", "%1")))) .. ": " .. (type(v) == "number" and short(v) or shown(v))
      lines[#lines + 1] = { text = text, color = C.dim, tip = text }
    end
  end
  if #lines == 0 then lines[1] = { text = "Nothing to show", color = C.dim } end
  return { name = labelOf(d), state = t, color = c, lines = lines, edit = rename(d), acts = {
    powerAct(d) or { "Rename", function() say("Type the new name in the box, then Enter", C.text) end }, (d.st.redstoneMode or next(d.st.settings or {})) and { "Settings", function() go(P, "set") end } or nil,
    (d.m.getSideModes or d.m.getSides) and { "Sides", function() go(P, "sides") end } or d.kind == "env" and { "Players", function() go(P, "players") end, tip = "Who it works on, or leaves alone" } or nil } }
end
VIEW[OTHER].set = function(P, d)
  local list = call(d, "getSettingOptions")
  local vals, l, keys = d.st.settings or {}, {}, {}
  for k in pairs(type(list) == "table" and list or {}) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local o = list[k]
    l[#l + 1] = { key = k, text = WORDS[k] or K.words(k), value = vals[k], list = o.options, step = o.type == "number" and 1 or nil, min = -64, str = o.type == "string" and not o.options or nil, set = function(v) return call(d, "setSetting", k, v) end }
  end
  if d.st.redstoneMode then l[#l + 1] = redstone(d) end
  local lines = options(P, l)
  if #lines == 0 then lines[1] = { text = "Nothing to set here", color = C.dim } end
  return { name = labelOf(d), state = "Settings", lines = lines, acts = { back(P) } }
end
VIEW[OTHER].sides = function(P, d)
  local modes = d.m.getSideModes ~= nil
  local now = listOf(d, modes and "getSideModes" or "getSides")
  local l = {}
  for _, s in ipairs { "up", "down", "north", "south", "east", "west" } do if now[s] ~= nil then
    l[#l + 1] = { key = s, text = K.pretty(s), value = now[s], list = modes and { "none", "input", "output" } or nil, set = function(v) return call(d, modes and "setSideMode" or "setSide", s, v) end }
  end end
  return { name = labelOf(d), state = modes and "Power per side" or "Connects on", lines = options(P, l), acts = { back(P) } }
end
VIEW[OTHER].players = function(P, d)
  local names, lines = {}, {}
  for i, p in ipairs(listOf(d, "runCommand", "rftoolsutility.env.getPlayers")) do names[i] = type(p) == "table" and (p.name or p[1]) or tostring(p) end
  table.sort(names)
  for i, name in ipairs(names) do
    lines[i] = { opt = true, text = name, tip = "Click twice to remove", fn = function() if sure("env" .. name, "Removes " .. name) then
      table.remove(names, i); did("Removed " .. name, call(d, "setPlayers", names))
    end end }
  end
  if #lines == 0 then lines[1] = { text = "Nobody on the list", color = C.dim } end
  return { name = labelOf(d), state = K.pretty((d.st.settings or {}).mode or "Players"), color = C.dim, lines = lines, acts = { back(P) },
    edit = { hint = "Add..", tip = "A player's name, then Enter", submit = function(s) if trim(s) ~= "" then names[#names + 1] = trim(s); did("Added " .. trim(s), call(d, "setPlayers", names)) end end } }
end

---------------------------------------------------------------- drawing a pane
local ROWS = { [TELE] = teleRows, [XNET] = xnetRows }
local EMPTY = { [CRAFT] = "No crafters", [BUILD] = "No builders", [STORE] = "No scanner", [OTHER] = "Nothing else" }
local CELLS = 18
local function buildCells(P)
  local id = P.pane.id
  for i = 1, CELLS do app:button(id .. "cell" .. i, P.tab, 131, 43, 20, 18, "").visible = false end
  app:label(id .. "arrow", P.tab, 197, 66, 12, "=").visible = false
  app:add { type = "icon", id = id .. "result", page = P.tab, x = 212, y = 62, w = 16, h = 16, item = "minecraft:barrier", visible = false }
end
local function feed(P, v)
  if P.fedAt and os.clock() - P.fedAt < 10 and P.fedFrom == P.view .. tostring(P.sel) then return end
  local src
  if v.scanner then src = { read = function() return peripheral.call(v.scanner.name, "listItems") end }
  else src = storages()[1] end
  local items, err = {}, nil
  if src then
    local ok, l, why = pcall(src.read)
    if ok and type(l) == "table" then items = l else err = ok and why or not ok and K.err(l) or nil end
  end
  P.items = items
  app:flush()                      -- the grid has to be on the terminal before it can be filled
  app.T.setItems(P.pane.id .. "grid", items)
  P.fedAt, P.fedFrom = os.clock(), P.view .. tostring(P.sel)
  if err then say(tostring(err), C.bad) end
end
function draw(P)
  local p = P.pane
  local rows, pick, empty
  local function list()
    if ROWS[P.tab] then rows, pick, empty = ROWS[P.tab](P) else rows, pick = deviceRows(P); empty = EMPTY[P.tab] end
  end
  if ROWS[P.tab] then refresh(all(P.tab)); list()
  else
    list()                                             -- which page is shown decides which blocks are read
    p:rows(rows, P.sel, empty)
    local want, seen = {}, {}
    for _, k in ipairs(p:shown()) do if DEV[k] then want[#want + 1] = DEV[k]; seen[k] = true end end
    if pick and not seen[pick.name] then want[#want + 1] = pick end
    refresh(want); list()
  end
  local v
  if pick then
    P.view = VIEW[P.tab][P.view] and P.view or "info"
    v = VIEW[P.tab][P.view](P, pick)
  else
    v = { name = "", lines = {}, acts = {} }
    local t = noAddon and "The CC Machines add-on isn't on the server." or "Put a wired modem on the block and right-click it, so it turns red."
    for i, s in ipairs(K.wrap(t, 120, K.LINES)) do v.lines[i] = { text = s, color = noAddon and C.warn or C.dim } end
  end
  P.v = v
  p:cover(v.grid == true, #storages() == 0 and "No storage" or "Nothing found")
  p:rows(rows, P.sel, empty)
  p:head(v.name or "", v.state or "", v.color)
  -- more than fit: six a page, and a button for the next page
  local n = 0
  for i in pairs(v.lines) do n = math.max(n, i) end
  P.shown = {}
  if n > K.LINES then
    local per = K.LINES - 1
    local pages = math.ceil(n / per)
    P.from = (P.from or 0) % pages
    for i = 1, per do P.shown[i] = v.lines[P.from * per + i] end
    P.shown[K.LINES] = { opt = true, text = "More " .. P.from + 1 .. "/" .. pages, tip = "The next page", fn = function(_, shift) P.from = P.from + (shift and -1 or 1) end }
  else for i = 1, n do P.shown[i] = v.lines[i] end end
  local e = v.edit
  for _, l in pairs(v.lines) do if l.option and P.pick == l.option.key and (l.option.step or l.option.str) then e = optionEdit(l.option) end end
  P.e = e
  p:lines(P.shown)
  P.act = {}
  local acts = {}
  for i = 1, 4 do local a = v.acts[i]; if a then acts[#acts + 1] = { text = a[1], tip = a.tip, off = a.off }; P.act[#acts] = a end end
  if P.view == "confirm" and #acts == 2 then             -- "Start now" sits away from where Start was
    acts = { acts[1], nil, nil, acts[2] }; P.act = { P.act[1], nil, nil, P.act[2] }
  end
  p:acts(acts)
  for i = 1, CELLS do
    local c = v.cells and v.cells[i]
    app:set(p.id .. "cell" .. i, c and { visible = true, x = c.x, y = c.y, item = c.item or NIL, text = c.text or "", tooltip = c.tip } or { visible = false })
  end
  app:set(p.id .. "arrow", { visible = v.result ~= nil and v.result ~= false })
  app:set(p.id .. "result", { visible = v.result ~= nil and v.result ~= false, item = v.result or "minecraft:barrier" })
  p:editor(e and { hint = e.hint, tip = e.tip, steps = e.steps, ok = not e.noOk } or nil)
  if P.refill then P.refill = nil; p:value(e and e.value or "") end
  if v.grid then feed(P, v) else P.fedAt = nil end
end

---------------------------------------------------------------- overview
local ROW1 = 11
local function buildOverview()
  for i = 1, ROW1 do
    local y = 22 + (i - 1) * 11
    app:add { type = "rect", id = "o_led" .. i, page = 1, x = 5, y = y, w = 3, h = 8, color = C.dim, visible = false }
    app:label("o_name" .. i, 1, 11, y, 122, ""); app:label("o_state" .. i, 1, 135, y, 116, "")
  end
  app:label("o_note", 1, 5, 146, 246, "", C.dim)
  app:button("o_off", 1, 5, 160, 80, 13, "All off", { "Click twice: turns off crafters, builders,", "generators and the rest. Shields stay up." })
  app:button("o_on", 1, 88, 160, 80, 13, "All on", { "Turns on what was turned off here,", "but never a builder: those only start from their own page." })
  app:button("o_wall", 1, 171, 160, 80, 13, "Wall: off", { "Mirrors this menu on the Tom's Peripherals wall.", "Only one app can use a wall." })
end
local RANK = { builder = 1, shield = 2, crafter = 3, xnet = 4, scanner = 5, dialer = 6 }
local function drawOverview()
  local list = all()
  refresh(list)
  local offn, onn = 0, 0
  for _, d in ipairs(list) do
    d.bad = select(2, stateOf(d)) == C.bad
    if d.kind ~= "shield" then if isOn(d) then onn = onn + 1 end; if cfg.off[d.name] and d.kind ~= "builder" then offn = offn + 1 end end
  end
  local at = {}
  for i, d in ipairs(list) do at[d] = i end
  table.sort(list, function(a, b)
    if a.bad ~= b.bad then return a.bad end
    local x, y = RANK[a.kind] or 9, RANK[b.kind] or 9
    if x ~= y then return x < y end
    return at[a] < at[b]
  end)
  local help = {}
  if #list == 0 then
    help = noAddon and K.wrap("The CC Machines add-on isn't on the server, so nothing here can be controlled.", 242, 7)
      or K.wrap("No RFTools or XNet blocks found. Put a wired modem on each block, right-click it so it turns red, and join it to this computer with networking cable. If you did that, the CC Machines add-on isn't on the server.", 242, 8)
  end
  for i = 1, ROW1 do
    local d = list[i]
    if #help > 0 or #list == 0 then
      app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = help[i] or "", w = 242, color = C.warn }); app:set("o_state" .. i, { text = "", visible = false })
    elseif i == ROW1 and #list > ROW1 then
      app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "+" .. #list - ROW1 + 1 .. " more", w = 122, color = C.dim }); app:set("o_state" .. i, { text = "", visible = true })
    elseif d then
      local t, c = stateOf(d)
      app:set("o_led" .. i, { visible = true, color = c }); app:set("o_name" .. i, { text = fit(labelOf(d), 122), w = 122, color = C.text })
      app:set("o_state" .. i, { text = fit(t, 116), color = c, visible = true, tooltip = { labelOf(d), t } })
    else app:set("o_led" .. i, { visible = false }); app:set("o_name" .. i, { text = "", w = 122 }); app:set("o_state" .. i, { text = "", tooltip = NIL, visible = true }) end
  end
  app:set("o_note", { text = #list > 0 and noAddon and "Some blocks need the CC Machines add-on" or "" })
  app:set("o_off", { enabled = onn > 0 }); app:set("o_on", { enabled = offn > 0 })
  app:set("o_wall", { text = "Wall: " .. (app.wallOn and (peripheral.find("tm_gpu") and "on" or "none") or "off") })
end

---------------------------------------------------------------- clicks
local function onButton(id, who, shift)
  if id == "o_wall" then cfg.wall = not app.wallOn; save(); app:setWall(cfg.wall); return drawOverview() end
  if id == "o_off" or id == "o_on" then
    local on = id == "o_on"
    if not on and not sure("alloff", "Turns off all but the shields") then return end
    local n, bad = 0, nil
    for _, d in ipairs(all()) do
      local due
      if on then due = cfg.off[d.name] and d.kind ~= "builder" else due = isOn(d) and d.kind ~= "shield" end
      if due then
        local ok, err
        if d.kind == "builder" then ok, err = stopBuilder(d) else ok, err = power(d, on) end
        if ok then n = n + 1 else bad = labelOf(d) .. ": " .. tostring(err) end
      end
    end
    say(bad or (on and "Turned on " or "Turned off ") .. n, bad and C.warn or C.good)
    return drawOverview()
  end
  local P = PREFIX[id:sub(1, 2)]
  if not P then return end
  local what = id:sub(3)
  local kind, i = what:match("^(%a+)(%d+)$")
  i = tonumber(i)
  if kind == "row" then
    local r = P.pane.list and P.pane.list[(P.pane.at - 1) * K.ROWS + i]
    if r then P.sel = r.key; P.fedAt = nil; go(P, "info") end
  elseif what == "prev" or what == "next" then P.pane.at = P.pane.at + (what == "next" and 1 or -1)
  elseif kind == "opt" then local l = P.shown and P.shown[i]; if l and l.fn then l.fn(who, shift) end
  elseif kind == "act" then local a = P.act and P.act[i]; if a and not a.off then a[2](who, shift) end
  elseif kind == "cell" then local c = P.v and P.v.cells and P.v.cells[i]; if c then c.fn(who, shift) end
  elseif (what == "minus" or what == "plus") and P.e and P.e.step then P.e.step(what == "plus" and 1 or -1, shift); P.refill = true
  elseif what == "ok" and P.e then P.e.submit(app:typed(who, P.pane.id .. "edit"), who); P.refill = true end
  draw(P)
end
local function onText(id, who, text)
  local P = PREFIX[id:sub(1, 2)]
  if not P or not P.e then return end
  P.e.submit(text, who)
  if not P.e.noOk then P.refill = true end
  draw(P)
end
local function onItem(id, who, item, button, shift)
  local P = PREFIX[id:sub(1, 2)]
  if not P or not P.v or not P.v.onItem or type(item) ~= "table" or button == "middle" then return end
  P.v.onItem(item, who, button, shift)
  draw(P)
end
-- someone dropped an item on the grid: it sits in the terminal. Store it, or hand it back.
local function onInsert(id, who)
  local P = PREFIX[id:sub(1, 2)]
  local d = P and P.v and P.v.scanner
  local n = 0
  if d then
    for s in pairs(app.T.list()) do local got = call(d, "pullItem", app.TN, s); n = n + (tonumber(got) or 0) end
    P.fedAt = nil
  end
  local left = false
  for s in pairs(app.T.list()) do left = true; pcall(app.T.givePlayer, who, s) end
  if d then say(n > 0 and "Stored " .. n or "Couldn't store it. Is a store set to be filled?", n > 0 and C.good or C.warn) elseif left then say("Click an item in the grid to use it", C.dim) end
  if P then draw(P) end
end

---------------------------------------------------------------- refreshing
local function showTab(tab)
  if tab == 1 then drawOverview() elseif PANES[tab] then draw(PANES[tab]) end
end
local function live()
  local tabs = {}
  for _, t in pairs(app.tab) do tabs[t] = true end
  if not next(tabs) and app.wallOn then tabs[1] = true end
  for t in pairs(tabs) do showTab(t) end
end
local function ticks()
  local n = 0
  while true do
    sleep(1)
    n = n + 1
    if app.T then
      if app:viewers() > 0 and n % 2 == 0 or app.wallOn and n % 5 == 0 then app:push("main", "live", live) end
      if app.msgAt and os.clock() - app.msgAt > 10 then app.msgAt = nil; app:push("main", "msg", function() app:set("msg", { text = "", tooltip = NIL }) end) end
    end
    if n % 30 == 0 then app:push("main", "scan", function() if app.T and scan() then live() end end) end
  end
end

---------------------------------------------------------------- start
print("rft " .. VERSION)
do
  local ok, why = app:connect()
  if not ok then error(why, 0) end
end
app:add { type = "tabs", id = "tab", x = 4, y = 3, h = 16, tabWidth = 26, color = 0x4A6FA5, tabs = {
  { item = "minecraft:clock", tooltip = "Overview" },
  { item = "rftoolsutility:dialing_device", tooltip = "Teleporters" },
  { item = "rftoolsutility:crafter1", tooltip = "Crafters" },
  { item = "rftoolsbuilder:builder", tooltip = "Builders and shields" },
  { item = "rftoolsstorage:storage_scanner", tooltip = "Storage scanner" },
  { item = "xnet:controller", tooltip = "XNet channels" },
  { item = "rftoolspower:cell1", tooltip = "Power cells, generators, timers and the rest" } } }
app:label("count", nil, 196, 7, 56, "RFTools", C.dim)
app:label("msg", nil, 5, 178, 246, "")
buildOverview()
for tab = 2, 7 do
  local id = "p" .. tab
  local P = { tab = tab, view = "info", from = 0, pane = app:pane(id, tab) }
  PANES[tab], PREFIX[id] = P, P
  if tab == CRAFT or tab == XNET then buildCells(P) end
end
-- one app per wall: only take it unasked when this is the only Menu Terminal around
app.wallOn = cfg.wall
if app.wallOn == nil then app.wallOn = #K.names("menu_terminal") == 1 and peripheral.find("tm_gpu") ~= nil end
scan()
app:push("main", "live", function() showTab(1); live() end)
print("Ready on " .. app.TN .. ". Right-click it.")
print(#ORDER .. " RFTools and XNet blocks on the cable")
if noAddon then printError("The CC Machines add-on isn't on the server") end
print(app.wallOn and "Wall mirror on" or "Wall mirror off (first tab turns it on)")

parallel.waitForAny(
  function() app:worker("main") end,
  function() app:events {
    tab = function(who, tab, opened)
      local P = PANES[tab]
      if P then P.refill = true; if app:viewers(tab) < 2 then go(P, "info") end end      -- nobody was using it
      if opened and app:viewers() == 1 then app:set("msg", { text = "", tooltip = NIL }) end
      app:flush(); showTab(tab)
    end,
    button = onButton, click = onItem, insert = onInsert, text = onText,
    net = function()
      local had = app.TN
      if not app:connect() then return end
      if scan() or app.TN ~= had then live() end
    end } end,
  ticks, function() app:wall() end)

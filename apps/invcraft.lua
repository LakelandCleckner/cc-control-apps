-- invcraft.lua  -  "craft anything" turtle crafter for inv (loaded by inv.lua, keep next to it)
-- Uses the cc_recipes server mod (global `recipes` API) for the server's real crafting-table
-- recipes, plans the whole chain (crafts missing sub-parts first), then for each step the RS
-- Bridge drops the ingredients straight into a Crafting Turtle's grid slots, the turtle
-- (running `invcrafter`) crafts, and everything goes back into RS.
local M = { VERSION = "1.2.0" }

local PROTO = "inv_crafter"
local TSLOT = { 1, 2, 3, 5, 6, 7, 9, 10, 11 }   -- 3x3 grid slot -> turtle slot
local MAX_DEPTH = 8                              -- sub-craft levels
local MAX_RECIPES = 4                            -- recipes tried per item
local MAX_OPTS = 4                               -- tag options tried for sub-crafts
local MAX_STEPS = 64

local ctx = {}        -- { rs = side bridge, isSide = fn, ptype = "rs_bridge" or "me_bridge" }
local seq = 0
local names, nameSet  -- recipes.list() cache
local rcache = {}     -- recipes.get cache
M.turtle = nil        -- { id, name, bridge, version }
M.state = "unknown"   -- unknown | ready | missing | error
M.err = nil

---------------------------------------------------------------- setup
local function openModems()
  for _, side in ipairs(redstone.getSides()) do
    if peripheral.hasType(side, "modem") and not rednet.isOpen(side) then pcall(rednet.open, side) end
  end
end

function M.init(c)
  ctx = c or {}
  openModems()
end

-- use another storage: its bridge type and the bridge itself. The turtle is looked up again.
function M.setBridge(ptype, br)
  ctx.ptype, ctx.rs, ctx.types = ptype, br, nil
  M.turtle, M.state, M.err = nil, "unknown", nil
end

-- several storages as one: their bridge types, and home(items) = for each item the type of the bridge it goes back to
function M.setBridges(types, home)
  ctx.types, ctx.home = types, home
  M.turtle, M.state, M.err = nil, "unknown", nil
end

-- Advanced Peripherals 0.8 wants the other inventory's name first and the filter second
local function move(br, fn, name, filter)
  local ok, n = pcall(br[fn], name, filter)
  if not ok then ok, n = pcall(br[fn], filter, name) end   -- older versions: the other way round
  return ok and tonumber(n) or 0
end

function M.hasApi() return type(recipes) == "table" and recipes.get ~= nil end

local function loadNames()
  if names or not M.hasApi() then return end
  local ok, l = pcall(recipes.list)
  if not ok or type(l) ~= "table" then return end
  names, nameSet = {}, {}
  for _, e in pairs(l) do
    if type(e) == "table" and e.name and not nameSet[e.name] then
      nameSet[e.name] = e
      names[#names + 1] = e
    end
  end
end

function M.can(name) loadNames(); return nameSet ~= nil and nameSet[name] ~= nil end
function M.count() loadNames(); return names and #names or 0 end

-- RS craftable list + every item with a crafting-table recipe (items get .turtle / .rsPattern)
function M.merge(rsList)
  loadNames()
  if not names then return rsList end
  local out, seen = {}, {}
  for _, it in ipairs(rsList or {}) do
    it.rsPattern = true
    it.turtle = nameSet[it.name] ~= nil
    out[#out + 1] = it; seen[it.name] = true
  end
  M.extra = M.extra or {}
  for _, e in ipairs(names) do
    if not seen[e.name] then
      local it = M.extra[e.name]
      if not it then
        it = { name = e.name, displayName = e.displayName, maxStackSize = e.maxStackSize, count = 0, turtle = true }
        M.extra[e.name] = it
      end
      out[#out + 1] = it
    end
  end
  return out
end

local function getRecipes(id)
  local r = rcache[id]
  if r == nil then
    r = {}
    local ok, l = pcall(recipes.get, id)
    if ok and type(l) == "table" then
      for _, rec in pairs(l) do
        if type(rec) == "table" and type(rec.slots) == "table" then
          local slots = {}
          for g, opts in pairs(rec.slots) do
            local list = {}
            for _, o in pairs(opts) do list[#list + 1] = o end
            if #list > 0 then slots[tonumber(g)] = list end
          end
          r[#r + 1] = { id = rec.id, count = tonumber(rec.count) or 1, slots = slots }
        end
      end
    end
    rcache[id] = r
  end
  return r
end
M.getRecipes = getRecipes

-- plain (component-free) stock by item id, from rs.getItems()
function M.stockFrom(items)
  local st = {}
  for _, it in ipairs(items or {}) do
    if it.nbt == nil then st[it.name] = (st[it.name] or 0) + (it.count or 0) end
  end
  return st
end

---------------------------------------------------------------- planner
-- plan(target, qty, stock) -> { ok, steps = { {out, count, batches, grid = {[g]=id}} ... },
--                               used = {[id]=n}, missing = {[id]=n}, made = {[id]=n} }
local function planPass(target, qty, stock, lenient)
  local d = {}                 -- stock delta (simulated)
  local steps, used, missing, made = {}, {}, {}, {}
  local visiting = {}
  local budget = 4000            -- caps the search on huge recipe trees
  local function avail(id) return (stock[id] or 0) + (d[id] or 0) end
  local function add(t, id, n) t[id] = (t[id] or 0) + n end
  local function snap()
    local c = {}; for k, v in pairs(d) do c[k] = v end
    local u = {}; for k, v in pairs(used) do u[k] = v end
    local m = {}; for k, v in pairs(missing) do m[k] = v end
    local md = {}; for k, v in pairs(made) do md[k] = v end
    return { c, #steps, u, m, md }
  end
  local function restore(s)
    d, used, missing, made = s[1], s[3], s[4], s[5]
    for i = #steps, s[2] + 1, -1 do steps[i] = nil end
  end

  local obtain
  -- craft enough of `id` with recipe `r` to cover `need`
  local function craftWith(id, r, need, depth, len)
    local batches = math.ceil(need / r.count)
    local grid = {}
    local gs = {}
    for g in pairs(r.slots) do gs[#gs + 1] = g end
    table.sort(gs)
    for _, g in ipairs(gs) do
      local opts = r.slots[g]
      local pick
      -- 1) an option already in stock (most first)
      local best, bestN = nil, 0
      for _, o in ipairs(opts) do
        local a = avail(o)
        if a >= batches and a > bestN then best, bestN = o, a end
      end
      if best then
        d[best] = (d[best] or 0) - batches; add(used, best, batches); pick = best
      else
        -- 2) sub-craft an option (or, lenient, take what exists and mark the rest missing)
        local tried = 0
        for _, o in ipairs(opts) do
          if tried >= MAX_OPTS then break end
          if M.can(o) and not visiting[o] then
            tried = tried + 1
            local s = snap()
            if obtain(o, batches, depth + 1, false) then pick = o; break end
            restore(s)
          end
        end
        if not pick and len then
          -- most-stocked option; whatever can't be made is reported missing
          local o = opts[1]
          for _, x in ipairs(opts) do if avail(x) > avail(o) then o = x end end
          obtain(o, batches, depth + 1, true)
          pick = o
        end
        if not pick then return false end
      end
      grid[g] = pick
    end
    local last = steps[#steps]
    local same = last and last.out == id and last.recipe == r.id
    if same then for g2 = 1, 9 do if last.grid[g2] ~= grid[g2] then same = false end end end
    if same then last.batches = last.batches + batches
    else
      if #steps >= MAX_STEPS then return false end
      steps[#steps + 1] = { out = id, count = r.count, batches = batches, grid = grid, recipe = r.id }
    end
    add(d, id, batches * r.count); add(made, id, batches * r.count)
    return true
  end

  -- make n of `id` available and consume them
  obtain = function(id, n, depth, len)
    budget = budget - 1
    -- let the screen keep drawing while a big recipe tree is searched
    if budget % 200 == 0 then os.queueEvent("inv_yield"); os.pullEvent("inv_yield") end
    if budget < 0 and not len then return false end
    local have = math.max(0, avail(id))
    if have >= n then d[id] = (d[id] or 0) - n; add(used, id, n); return true end
    local s0 = snap()
    -- reserve what we already have, so sub-crafts can't eat it (ingot -> nugget -> ingot)
    d[id] = (d[id] or 0) - have; if have > 0 then add(used, id, have) end
    local need = n - have
    if depth <= MAX_DEPTH and not visiting[id] and M.can(id) then
      visiting[id] = true
      local rs = getRecipes(id)
      for i = 1, math.min(#rs, MAX_RECIPES) do
        local s = snap()
        if craftWith(id, rs[i], need, depth, false) then
          visiting[id] = nil
          d[id] = (d[id] or 0) - need
          return true
        end
        restore(s)
      end
      visiting[id] = nil
    end
    if len then add(missing, id, need); return true end
    restore(s0)
    return false
  end

  -- target: always craft qty (not taken from stock)
  local rs = getRecipes(target)
  if #rs == 0 then return { ok = false, steps = {}, used = {}, missing = {}, made = {}, err = "No crafting-table recipe" } end
  visiting[target] = true
  for i = 1, math.min(#rs, MAX_RECIPES) do
    local s = snap()
    if craftWith(target, rs[i], qty, 1, lenient) then return { ok = next(missing) == nil, steps = steps, used = used, missing = missing, made = made } end
    restore(s)
  end
  if lenient then
    craftWith(target, rs[1], qty, 1, true)
    return { ok = false, steps = steps, used = used, missing = missing, made = made }
  end
  return nil
end

function M.plan(target, qty, stock)
  if not M.hasApi() then return { ok = false, steps = {}, used = {}, missing = {}, made = {}, err = "cc_recipes mod not loaded (restart the server)" } end
  local p = planPass(target, qty, stock, false)
  if p then return p end
  p = planPass(target, qty, stock, true)
  if p and next(p.missing) == nil and not p.err then p.err = "Too many steps or a recipe loop" end
  return p
end

---------------------------------------------------------------- turtle link
local function rpc(msg, timeout)
  if not M.turtle then return nil, "no turtle" end
  seq = seq + 1
  msg.seq = seq
  rednet.send(M.turtle.id, msg, PROTO)
  local deadline = os.clock() + (timeout or 5)
  while true do
    local left = deadline - os.clock()
    if left <= 0 then return nil, "turtle did not answer" end
    local from, rep = rednet.receive(PROTO, left)
    if not from then return nil, "turtle did not answer" end
    if from == M.turtle.id and type(rep) == "table" and rep.seq == seq then return rep end
  end
end

-- bridges of several systems behaving like one: takes from each until there is enough
local function joined(list)
  local J = { homes = function(items) local ok, h = pcall(ctx.home, items); return ok and h or {} end }
  function J.exportItem(tn, f)
    local got, c = 0, {}
    for k, v in pairs(f) do c[k] = v end
    for _, b in ipairs(list) do
      c.count = f.count - got
      if c.count <= 0 then break end
      got = got + move(b.br, "exportItem", tn, c)
    end
    return got
  end
  function J.importItem(tn, f, home)
    local got = 0
    for pass = 1, 2 do                 -- the one that has the item first
      for _, b in ipairs(list) do
        if (pass == 1) == (b.ptype == (home or list[1].ptype)) then got = got + move(b.br, "importItem", tn, f) end
      end
    end
    return got
  end
  return J
end

local function bridgeFor(tid)
  -- the RS Bridge must "see" the turtle: side bridge if the turtle touches the computer,
  -- otherwise a bridge on the same wired network as the turtle
  local tname, side
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, "turtle") then
      local ok, id = pcall(peripheral.call, n, "getID")
      if ok and id == tid then
        if ctx.isSide and ctx.isSide(n) then tname, side = n, true; break end
        tname = tname or n
      end
    end
  end
  if not tname then return nil, nil, "Turtle not visible to the computer: right-click its wired modem so it turns red" end
  if ctx.types then
    local l = {}
    for _, t in ipairs(ctx.types) do
      for _, n in ipairs(peripheral.getNames()) do
        if peripheral.hasType(n, t) and ((ctx.isSide and ctx.isSide(n) or false) == (side or false)) then l[#l + 1] = { ptype = t, br = peripheral.wrap(n) }; break end
      end
    end
    if #l > 0 then return joined(l), tname end
    return nil, nil, "Put a wired modem on the RS or ME Bridge too and cable it to the turtle's network (right-click it)"
  end
  if side then return ctx.rs, tname end
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, ctx.ptype or "rs_bridge") and not (ctx.isSide and ctx.isSide(n)) then return peripheral.wrap(n), tname end
  end
  return nil, nil, "Put a wired modem on the " .. (ctx.ptype == "me_bridge" and "ME" or "RS") .. " Bridge too and cable it to the turtle's network (right-click it)"
end

-- find/attach the crafting turtle; returns true or false, err
function M.connect()
  openModems()
  if not rednet.isOpen() then M.state, M.err = "missing", "The computer has no modem"; return false, M.err end
  local ids = { rednet.lookup(PROTO) }
  if #ids == 0 then
    -- maybe it's off: switch on every turtle we can see, then look again
    local any = false
    for _, n in ipairs(peripheral.getNames()) do
      if peripheral.hasType(n, "turtle") then
        local ok, on = pcall(peripheral.call, n, "isOn")
        if ok and not on then pcall(peripheral.call, n, "turnOn"); any = true end
      end
    end
    if any then sleep(2); ids = { rednet.lookup(PROTO) } end
  end
  if #ids == 0 then
    M.turtle = nil
    M.state, M.err = "missing", "No crafting turtle found (run invcrafter on it)"
    return false, M.err
  end
  local lastErr
  for _, id in ipairs(ids) do
    local br, tname, err = bridgeFor(id)
    if br then
      M.turtle = { id = id, name = tname, bridge = br }
      local rep, e2 = rpc({ op = "hello" }, 3)
      if rep then
        M.turtle.version = rep.version
        M.state, M.err = "ready", nil
        return true
      end
      lastErr = e2
    else lastErr = err end
  end
  M.turtle = nil
  M.state, M.err = "error", lastErr
  return false, lastErr
end

local function clearTurtle()
  local rep, err = rpc({ op = "list" })
  if not rep then return false, err end
  local left = 0
  local br, slots = M.turtle.bridge, rep.slots or {}
  local homes = br.homes and #slots > 0 and br.homes(slots) or {}
  for i, s in ipairs(slots) do
    local moved
    if br.homes then moved = br.importItem(M.turtle.name, { fromSlot = s.slot }, homes[i])
    else moved = move(br, "importItem", M.turtle.name, { fromSlot = s.slot }) end
    if moved < s.count then left = left + (s.count - moved) end
  end
  if left > 0 then return false, left .. " item(s) stuck in the turtle (storage full?)" end
  return true
end
M.clearTurtle = function() if not M.turtle and not M.connect() then return false, M.err end return clearTurtle() end

---------------------------------------------------------------- run
local function pretty(id) return (tostring(id):gsub("^.*:", ""):gsub("_", " ")) end
local function label(id) local e = nameSet and nameSet[id]; return e and e.displayName or pretty(id) end
M.label = label

-- run a plan. progress(msg) is called between steps. returns true or false, err
function M.run(plan, progress)
  progress = progress or function() end
  if not plan or not plan.ok then return false, "Nothing to craft" end
  if not M.turtle or M.state ~= "ready" then
    local ok, err = M.connect()
    if not ok then return false, err end
  end
  local okc, errc = clearTurtle()
  if not okc then return false, errc end
  local br, tn = M.turtle.bridge, M.turtle.name
  for si, st in ipairs(plan.steps) do
    local remaining = st.batches
    local resMax = (nameSet and nameSet[st.out] and nameSet[st.out].maxStackSize) or 64
    -- results must fit in the turtle's free slots (7 + used grid slots); keep 6 stacks of room
    local perRun = math.max(1, math.min(64, math.floor(resMax * 6 / math.max(1, st.count))))
    while remaining > 0 do
      local k = math.min(remaining, perRun)
      progress(string.format("Step %d/%d: %s (%d left)", si, #plan.steps, label(st.out), remaining * st.count))
      local got, short = k, nil
      for g, id in pairs(st.grid) do
        local moved = move(br, "exportItem", tn, { name = id, nbtHash = "", count = k, toSlot = TSLOT[g] })
        if moved < got then got = moved; short = id end
        if moved == 0 then break end
      end
      if got <= 0 then
        clearTurtle()
        return false, "Ran out of " .. label(short or st.out) .. " in storage"
      end
      local rep, err = rpc({ op = "craft", n = got, label = label(st.out) }, 10)
      if not rep then clearTurtle(); return false, "Turtle: " .. tostring(err) end
      if not rep.ok then clearTurtle(); return false, "Turtle couldn't craft " .. label(st.out) .. ": " .. tostring(rep.err) end
      local okb, errb = clearTurtle()
      if not okb then return false, errb end
      remaining = remaining - got
    end
  end
  return true
end

return M

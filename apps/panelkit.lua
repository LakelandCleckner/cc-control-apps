-- panelkit: shared parts for control apps on a Menu Terminal (cc_menus). Used by mek.lua.
--   local K = require("panelkit")
--   local app = K.new{ id = "mek", title = "Mekanism", width = 256, height = 192, terminal = nil }
-- See docs/panelkit.md.
local K = { version = "1.1.0" }

K.C = { text = 0xE6E6E6, dim = 0xA0A0A0, good = 0x7FCC19, warn = 0xF2B233, bad = 0xFF6B6B, gold = 0xFFD75E, blue = 0x99B2F2 }
local C = K.C
local NIL = {}
K.NIL = NIL                       -- set(id, {field = K.NIL}) removes a field

---------------------------------------------------------------- text (6 px per character is exact on the wall, never too little in game)
function K.clean(s) return (tostring(s or ""):gsub("\194?\167.", ""):gsub("^%[(.*)%]$", "%1")) end
function K.fit(s, px)
  local n = math.max(1, math.floor(px / 6))
  s = tostring(s or "")
  if #s <= n then return s end
  return s:sub(1, math.max(1, n - 2)) .. ".."
end
function K.wrap(s, px, max)
  local n, out, cur = math.max(1, math.floor(px / 6)), {}, ""
  for raw in tostring(s or ""):gmatch("%S+") do
    local word = raw:sub(1, n)
    if #cur == 0 then cur = word
    elseif #cur + 1 + #word <= n then cur = cur .. " " .. word
    else out[#out + 1] = cur; cur = word end
  end
  if #cur > 0 then out[#out + 1] = cur end
  if max and #out > max then
    for i = #out, max + 1, -1 do out[i] = nil end
    out[max] = out[max]:sub(1, math.max(1, n - 2)) .. ".."
  end
  return out
end
-- "minecraft:iron_ingot" -> "Iron ingot", "chemicalInfuser" -> "Chemical Infuser"
function K.pretty(id) return (tostring(id):gsub("^.*:", ""):gsub("_", " "):gsub("^%l", string.upper)) end
function K.words(camel)
  local s = tostring(camel):gsub("^.*:", ""):gsub("_", " "):gsub("(%l)(%u)", "%1 %2")
  return (s:gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end))
end
function K.snake(camel) return (tostring(camel):gsub("(%l)(%u)", "%1_%2"):lower()) end
local UNITS = { { 1e18, "E" }, { 1e15, "P" }, { 1e12, "T" }, { 1e9, "G" }, { 1e6, "M" }, { 1e3, "k" } }
function K.short(n)
  n = tonumber(n) or 0
  local sign = n < 0 and "-" or ""
  n = math.abs(n)
  if n < 1000 then
    if n == math.floor(n) then return sign .. string.format("%d", n) end
    return sign .. (string.format("%.2f", n):gsub("0+$", ""):gsub("%.$", ""))
  end
  for _, u in ipairs(UNITS) do
    if n >= u[1] then
      local v = n / u[1]
      if v < 10 then return sign .. (string.format("%.1f", math.floor(v * 10) / 10):gsub("%.0$", "")) .. u[2] end
      return sign .. string.format("%d", math.floor(v)) .. u[2]
    end
  end
  return sign .. tostring(n)
end
function K.time(sec)
  if sec < 60 then return math.floor(sec) .. "s" end
  if sec < 3600 then return math.floor(sec / 60) .. "m" end
  if sec < 86400 then return math.floor(sec / 3600) .. "h " .. math.floor(sec % 3600 / 60) .. "m" end
  if sec < 86400 * 365 then return math.floor(sec / 86400) .. "d" end
  return "ages"
end

---------------------------------------------------------------- files
function K.load(path, default)
  if not fs.exists(path) then return default end
  local f = fs.open(path, "r"); local v = textutils.unserialize(f.readAll() or ""); f.close()
  if type(v) ~= "table" then return default end
  return v
end
function K.save(path, t)
  local f = fs.open(path .. ".new", "w")
  if not f then return false end
  f.write(textutils.serialize(t)); f.close()
  if fs.exists(path) then fs.delete(path) end
  fs.move(path .. ".new", path)
  return true
end

---------------------------------------------------------------- peripherals
local SIDES = {}
for _, s in ipairs(redstone.getSides()) do SIDES[s] = true end
function K.isSide(n) return SIDES[n] == true end
function K.names(ptype)
  local out = {}
  for _, n in ipairs(peripheral.getNames()) do if peripheral.hasType(n, ptype) then out[#out + 1] = n end end
  table.sort(out)
  return out
end
-- run many small jobs at once: peripheral calls made side by side share a server tick
function K.together(jobs, limit)
  limit = limit or 40
  for i = 1, #jobs, limit do
    local part = {}
    for j = i, math.min(#jobs, i + limit - 1) do part[#part + 1] = jobs[j] end
    parallel.waitForAll(table.unpack(part))
  end
end
-- errors from Java peripherals without the "file:line:" noise
function K.err(e) return (tostring(e):gsub("^.-:%d+: ", ""):gsub("^java%.[%w%.]+: ", "")) end

---------------------------------------------------------------- the app
local App = {}
App.__index = App

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

function K.new(o)
  local app = setmetatable({ id = o.id, title = o.title, width = o.width or 256, height = o.height or 192,
    want = o.terminal, tab = {}, all = {}, W = {}, queues = {}, dirty = false, tabsId = o.tabsId or "tab",
    msgPx = o.msgPx or 248, msgLines = o.msgLines or 1 }, App)
  app.job = o.id .. "_job"
  return app
end

-- Finds the Menu Terminal. With several on the cable: the named one, else the one this app used before,
-- else one nobody uses. Returns false and a reason if there is none to take.
function App:connect()
  if self.TN and peripheral.hasType(self.TN, "menu_terminal") then return true end
  self.T, self.TN, self.tab = nil, nil, {}
  local list = K.names("menu_terminal")
  if self.want then
    for _, n in ipairs(list) do if n == self.want then self.TN = n end end
    if not self.TN then return false, "Menu Terminal " .. self.want .. " is not on the cable" end
  elseif #list == 0 then return false, "No Menu Terminal found. Put one next to this computer or on its cable."
  elseif #list == 1 then self.TN = list[1]
  else
    local free
    for _, n in ipairs(list) do
      local ok, l = pcall(peripheral.call, n, "getLayout")
      local title = ok and type(l) == "table" and l.title or nil
      if title == self.title then self.TN = n; break end
      if ok and not title and not free then free = n end
    end
    self.TN = self.TN or free
    if not self.TN then return false, "All Menu Terminals are in use. Pick one: " .. self.id .. " " .. list[1] end
  end
  self.T = peripheral.wrap(self.TN)
  self.dirty = true
  for _, who in ipairs(self.T.getViewers()) do self.tab[who] = self.T.getTab(who, self.tabsId) or 1 end
  return true
end

-- Widgets are the plain cc_menus tables. Only the ones that can be seen right now are sent, so an app can have
-- hundreds: hidden ones and pages nobody looks at stay on the computer.
function App:add(w)
  self.all[#self.all + 1] = w
  if w.id then self.W[w.id] = w end
  self.dirty = true
  return w
end
function App:label(id, page, x, y, w, text, color) return self:add { type = "label", id = id, page = page, x = x, y = y, w = w, text = text or "", color = color or C.text, h = 10 } end
function App:button(id, page, x, y, w, h, text, tip) return self:add { type = "button", id = id, page = page, x = x, y = y, w = w, h = h, text = text or "", tooltip = tip } end

function App:set(id, props)
  local w = self.W[id]
  if not w then return end
  for k, v in pairs(props) do
    if v == NIL then v = nil end
    if not same(w[k], v) then w[k] = v; self.dirty = true end
  end
end
function App:flush()
  if not (self.dirty and self.T) then return end
  self.dirty = false
  local pages = { [1] = true }
  for _, t in pairs(self.tab) do pages[t] = true end
  local l = { title = self.title, showTitle = false, theme = "dark", width = self.width, height = self.height }
  for _, w in ipairs(self.all) do
    if (not w.page or pages[w.page]) and (w.visible ~= false or w.type == "textbox") then l[#l + 1] = w end
  end
  local ok, err = pcall(self.T.setLayout, l)
  if not ok then self.dirty = true; error(err, 0) end
end
-- what a player typed and their tab stay theirs; this overrides it
function App:force(id, key, value)
  local w = self.W[id]
  w[key] = value
  self.dirty = true
  self:flush()
  self.T.update(id, { [key] = value })
  w._rev = (w._rev or 0) + 1       -- same counter the terminal keeps, or open screens would ignore the next change
end
function App:typed(player, id)
  local ok, s = pcall(self.T.getText, player, id)
  return ok and s or ""
end

function App:say(text, color)
  text = K.clean(text)
  self:set("msg", { text = table.concat(K.wrap(text, self.msgPx, self.msgLines), "\n"), color = color or C.good, tooltip = text ~= "" and K.wrap(text, 240) or NIL })
  self.msgAt = os.clock()
end

function App:viewers(tab)
  local n = 0
  for _, t in pairs(self.tab) do if not tab or t == tab then n = n + 1 end end
  return n
end

-- Jobs: peripheral calls eat events in the coroutine that makes them, so input only queues. Same key = replaces the waiting one.
function App:push(q, key, fn)
  self.queues[q] = self.queues[q] or {}
  local list = self.queues[q]
  if key then for i = 1, #list do if list[i].key == key then list[i].fn = fn; return end end end
  list[#list + 1] = { key = key, fn = fn }
  os.queueEvent(self.job)
end
function App:worker(q)
  self.queues[q] = self.queues[q] or {}
  local list = self.queues[q]
  while true do
    while #list > 0 do
      local j = table.remove(list, 1)
      local ok, err = pcall(j.fn)
      if not ok then
        if tostring(err):find("Terminated", 1, true) then error(err, 0) end
        printError(tostring(err))
        self:say(K.err(err), C.bad)
      end
      if #list == 0 or list[1].key then
        local ok2, err2 = pcall(self.flush, self)
        if not ok2 then
          if tostring(err2):find("Terminated", 1, true) then error(err2, 0) end
          printError(tostring(err2))
        end
      end
    end
    os.pullEvent(self.job)
  end
end

-- on = { tab(player, n, opened), button(id, player, shift), text(id, player, text, enter), net(),
--        click(id, player, item, button, shift), insert(id, player, bufferSlot, count, item) }   last two only for item grids
function App:events(on)
  while true do
    local ev, a, b, c, d, e, f = os.pullEvent()
    if a == self.TN and ev:sub(1, 5) == "menu_" then
      if ev == "menu_open" then
        self.tab[b] = 1
        self:push("main", nil, function() self.dirty = true; on.tab(b, 1, true) end)
      elseif ev == "menu_close" then self.tab[b] = nil
      elseif ev == "menu_tab" and b == self.tabsId then
        self.tab[c] = d
        self:push("main", nil, function() self.dirty = true; on.tab(c, d) end)
      elseif ev == "menu_button" then self:push("main", nil, function() on.button(b, c, e == true) end)
      elseif ev == "menu_submit" then self:push("main", nil, function() on.text(b, c, d, true) end)
      elseif ev == "menu_click" and on.click then local shift = f; self:push("main", nil, function() on.click(b, c, d, e, shift == true) end)
      elseif ev == "menu_insert" and on.insert then local item = f; self:push("main", nil, function() on.insert(b, c, d, e, item) end)
      end
    elseif ev == "peripheral" or ev == "peripheral_detach" then
      self:push("main", "net", function() sleep(1); on.net() end)
    end
  end
end

-- Tom's Peripherals wall mirror. self.wallOn switches it; needs menuwall.lua
function App:wall()
  local ok, mw = pcall(require, "menuwall")
  if not ok then printError("Wall mirror off: " .. tostring(mw)); while true do os.pullEvent(self.id .. "_never") end end
  while true do
    local gpu = self.wallOn and self.T and peripheral.find("tm_gpu") or nil
    if gpu then
      local w = gpu.getSize()
      local ok2, err = pcall(parallel.waitForAny,
        function() mw.run(self.T, gpu, { icons = "icons", interval = 0.5, split = w >= self.width * 2 }) end,
        function() os.pullEvent(self.id .. "_wall") end)
      if tostring(err):find("Terminated", 1, true) then error(err, 0) end
      if not ok2 then printError("Wall: " .. tostring(err)); sleep(5) end
    else
      local t = os.startTimer(10)
      repeat local ev, id = os.pullEvent() until ev == self.id .. "_wall" or (ev == "timer" and id == t)
    end
  end
end
function App:setWall(on) self.wallOn = on; os.queueEvent(self.id .. "_wall") end

---------------------------------------------------------------- a list on the left, one thing's details on the right
-- One pane per tab. Ids are prefix .. name. The app fills it with :rows(), :info(), :options(), :buttons().
local Pane = {}
Pane.__index = Pane
K.ROWS, K.LINES = 8, 7

function App:pane(prefix, page)
  local p = setmetatable({ app = self, id = prefix, page = page, at = 1, pages = 1 }, Pane)
  for i = 1, K.ROWS do
    local y = 22 + (i - 1) * 17
    self:add { type = "rect", id = prefix .. "led" .. i, page = page, x = 5, y = y, w = 3, h = 16, color = C.dim, visible = false }
    self:button(prefix .. "row" .. i, page, 9, y, 118, 16).visible = false
  end
  self:button(prefix .. "prev", page, 5, 160, 20, 13, "<")
  self:add { type = "label", id = prefix .. "page", page = page, x = 27, y = 163, w = 78, h = 10, align = "center", text = "", color = C.dim }
  self:button(prefix .. "next", page, 107, 160, 20, 13, ">")
  self:label(prefix .. "name", page, 131, 22, 120, "", C.gold)
  self:label(prefix .. "state", page, 131, 32, 120, "")
  for i = 1, K.LINES do
    local y = 43 + (i - 1) * 12
    self:add { type = "bar", id = prefix .. "bar" .. i, page = page, x = 131, y = y, w = 120, h = 11, value = 0, text = "", color = 0x3E7BD6, visible = false }
    self:label(prefix .. "line" .. i, page, 131, y + 1, 120, "").visible = false
    self:button(prefix .. "opt" .. i, page, 131, y, 120, 12).visible = false
  end
  self:button(prefix .. "minus", page, 131, 129, 15, 14, "-")
  self:add { type = "textbox", id = prefix .. "edit", page = page, x = 148, y = 129, w = 68, h = 14, text = "", maxLength = 64 }
  self:button(prefix .. "plus", page, 218, 129, 15, 14, "+")
  self:button(prefix .. "ok", page, 235, 129, 16, 14, "OK")
  for i = 1, 4 do self:button(prefix .. "act" .. i, page, 131 + ((i - 1) % 2) * 61, 146 + math.floor((i - 1) / 2) * 14, 59, 13).visible = false end
  return p
end
function Pane:set(name, props) self.app:set(self.id .. name, props) end
-- list = { {key=, text=, item=, color=, tip=}... }; sel = key shown on the right
function Pane:rows(list, sel, empty)
  self.list = list
  self.pages = math.max(1, math.ceil(#list / K.ROWS))
  self.at = math.max(1, math.min(self.at, self.pages))
  for i = 1, K.ROWS do
    local r = list[(self.at - 1) * K.ROWS + i]
    if self.covered then r = nil end
    self:set("led" .. i, { visible = r ~= nil, color = r and r.color or C.dim })
    self:set("row" .. i, { visible = r ~= nil, text = r and ((r.key == sel and ">" or "") .. K.fit(r.text, r.key == sel and 90 or 96)) or "", item = r and r.item or NIL, tooltip = r and r.tip or NIL })
  end
  local many = self.pages > 1 and not self.covered
  self:set("prev", { visible = many, enabled = self.at > 1 })
  self:set("next", { visible = many, enabled = self.at < self.pages })
  self:set("page", { text = many and (self.at .. "/" .. self.pages) or #list == 0 and not self.covered and (empty or "Nothing here") or "" })
end
-- Shows an item grid in place of the list, searched by the edit box. Fill it with app.T.setItems(pane.id .. "grid", items)
-- after app:flush(); clicks arrive in on.click. cover(false) brings the list back (at the next rows()).
function Pane:cover(on, empty)
  if on and not self.app.W[self.id .. "grid"] then
    self.app:add { type = "itemgrid", id = self.id .. "grid", page = self.page, x = 5, y = 22, cols = 6, rows = 8, search = self.id .. "edit", shiftTarget = false }
  end
  self.covered = on and true or false
  self:set("grid", { visible = self.covered, emptyText = empty })
end
function Pane:shown()              -- the keys on the current list page
  local out = {}
  for i = 1, K.ROWS do local r = (self.list or {})[(self.at - 1) * K.ROWS + i]; if r then out[#out + 1] = r.key end end
  return out
end
function Pane:head(name, state, color, tip)
  self:set("name", { text = K.fit(name, 120), tooltip = #tostring(name) > 20 and { name } or NIL })
  self:set("state", { text = K.fit(state or "", 120), color = color or C.text, tooltip = tip or #tostring(state or "") > 20 and K.wrap(state, 240) or NIL })
end
-- lines: { {text=, color=, tip=} | {bar=0-1, text=, color=, tip=} | {opt=true, text=, tip=, off=} }
function Pane:lines(lines)
  self.shownLines = lines
  for i = 1, K.LINES do
    local l = lines[i] or {}
    local tip = l.tip or l.text and #l.text > 20 and K.wrap(l.text, 240) or NIL
    self:set("bar" .. i, l.bar and { visible = true, value = math.max(0, math.min(1, l.bar)), text = K.fit(l.text, 116), color = l.color or 0x3E7BD6, tooltip = tip } or { visible = false })
    self:set("opt" .. i, l.opt and { visible = true, text = K.fit(l.text, 114), enabled = not l.off, tooltip = tip } or { visible = false })
    self:set("line" .. i, l.text and not l.bar and not l.opt and { visible = true, text = K.fit(l.text, 120), color = l.color or C.text, tooltip = tip } or { visible = false })
  end
end
-- { hint=, steps=bool, tip=, ok=false for a search box } or nil to hide
function Pane:editor(e)
  self:set("minus", { visible = e ~= nil and e.steps or false })
  self:set("plus", { visible = e ~= nil and e.steps or false })
  self:set("ok", { visible = e ~= nil and e.ok ~= false })
  self:set("edit", { visible = e ~= nil, placeholder = e and K.fit(e.hint or "", 60) or NIL, tooltip = e and e.tip or NIL })
end
function Pane:value(v) self.app:force(self.id .. "edit", "text", tostring(v)) end
function Pane:acts(list)
  self.act = list
  for i = 1, 4 do
    local a = list[i]
    self:set("act" .. i, a and { visible = true, text = K.fit(a.text, 54), enabled = not a.off, tooltip = a.tip or NIL } or { visible = false })
  end
end

return K

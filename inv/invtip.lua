-- invtip.lua  -  Minecraft-style hover tooltips for inv on the Tom's GPU wall
-- Needs tm_wallview 1.2.0+ (sends tm_monitor_mouse_move / tm_monitor_mouse_leave while the
-- wall is open full screen). Loaded by inv.lua as HX.TT; does nothing if the mod never sends hover.
--
-- inv.lua hooks:
--   drawSlot:     if G.hov and gp and gp.item then G.hov[#G.hov + 1] = { x, y, s, gp } end
--   renderPixel:  G = { ..., hov = {} };  t.hov = G.hov
--                 before pcall(g.sync):  if HX.TT then HX.TT.draw(t, pw, ph, {...ctx...}) end
--   ui():         tm_monitor_mouse_move / _leave -> ev = HX.TT.move(targets, ev)

local M = { cur = nil }
local HX

local function px(hex) return hex + 0xFF000000 - 0x100000000 end
-- vanilla tooltip colours
local C = {
  bg = px(0x100010), b1 = px(0x5000FF), b2 = px(0x28007F),
  white = px(0xFFFFFF), gray = px(0xAAAAAA), dark = px(0x7A7A7A), blue = px(0x5555FF),
  aqua = px(0x55FFFF), green = px(0x55FF55), red = px(0xFF5555), gold = px(0xFFAA00),
  purple = px(0xC77DFF), affix = px(0x8FB8FF), yellow = px(0xFFFF55),
}
local RAR = {
  common = px(0xC8C8C8), uncommon = px(0x3EE85B), rare = px(0x4F7BFF),
  epic = px(0xB54FE0), mythic = px(0xF08A1E), ancient = px(0xFF4F4F),
}
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X" }
local MAX_DESC_LINES = 2   -- per enchant / affix description, so the tooltip stays a tooltip

function M.init(hx) HX = hx end

local function comp(it, key) local c = it.components; return type(c) == "table" and c[key] or nil end
local function proto(it, key) local p = it.prototype; return type(p) == "table" and p[key] or nil end
local function pretty(id) return (tostring(id):gsub("^.*:", ""):gsub("^.*/", ""):gsub("_", " ")) end
local function cap(s) return (tostring(s):gsub("^%l", string.upper)) end

-- topmost hover box under (x, y)
local function at(list, x, y)
  if not list or not x then return nil end
  for i = #list, 1, -1 do
    local e = list[i]
    if x >= e[1] and x < e[1] + e[3] and y >= e[2] and y < e[2] + e[3] then return e end
  end
end
local function keyOf(e)
  local it = e[4].item
  return e[1] .. "," .. e[2] .. "," .. tostring(it.name) .. "#" .. tostring(it.nbt or "")
end

-- event from the wall viewer -> event for inv's ui loop (inv_redraw only when the hovered slot changed)
function M.move(targets, ev)
  local REDRAW, IDLE = { "inv_redraw" }, { "inv_hover" }
  if ev[1] == "tm_monitor_mouse_leave" then
    if M.cur and M.cur.name == ev[2] then
      local had = M.cur.key; M.cur = nil
      return had and REDRAW or IDLE
    end
    return IDLE
  end
  local x, y = tonumber(ev[3]), tonumber(ev[4])
  if not x then return IDLE end
  local t
  for _, tt in ipairs(targets) do if tt.name == ev[2] and tt.pixel then t = tt end end
  if not t then return IDLE end
  local e = at(t.hov, x, y)
  local key = e and keyOf(e) or nil
  local old = M.cur and M.cur.key
  M.cur = { name = ev[2], x = x, y = y, key = key }
  return key ~= old and REDRAW or IDLE
end

-- tooltip lines: { text, colour, wrap? }
local function build(it, gp, c)
  local L = {}
  local function add(s, col, wrap) L[#L + 1] = { s, col, wrap } end
  local r = c.rarityOf(it)
  local name = it.displayName or cap(pretty(it.name))
  local ench = HX.enchList and HX.enchList(it) or {}
  add(name, r and RAR[r] or (#ench > 0 and C.aqua or C.white), true)
  if r then add(cap(r), RAR[r] or C.gray) end

  -- affixes, with the stored roll filled into the description
  if HX.affixList then
    for _, af in ipairs(HX.affixList(it)) do
      add(af[4] or af[3], C.affix, MAX_DESC_LINES)
    end
  end
  -- socketed gems (only the bonus that applies to this kind of gear)
  if HX.socketedGems and HX.gemBonuses then
    local cats = HX.gearCats and HX.gearCats(it) or nil
    for _, g in ipairs(HX.socketedGems(it)) do
      local gname, bon = HX.gemBonuses(g[1], g[2], cats)
      add("Gem: " .. tostring(gname) .. " (" .. cap(g[2]) .. ")", C.gold)
      for _, b in ipairs(bon) do if b[3] and b[2] then add("  " .. b[2], C.yellow, MAX_DESC_LINES) end end
    end
  end
  -- enchantments, vanilla grey, with a darker description under each
  for _, en in ipairs(ench) do
    add(en[3] .. " " .. (ROMAN[en[2]] or tostring(en[2])), C.gray)
    local d = HX.enchDesc and HX.enchDesc(en[1])
    if d then add("  " .. d, C.dark, MAX_DESC_LINES) end
  end
  -- durability
  local maxD = tonumber(comp(it, "minecraft:max_damage") or proto(it, "minecraft:max_damage"))
  if maxD and maxD > 0 then
    local left = maxD - (tonumber(comp(it, "minecraft:damage")) or 0)
    local pct = left / maxD
    add("Durability: " .. left .. " / " .. maxD, pct > 0.5 and C.green or (pct > 0.2 and C.gold or C.red))
  end
  if comp(it, "minecraft:unbreakable") then add("Unbreakable", C.blue) end
  -- count + mod (JEI style: mod name last, in blue)
  local n = gp.stock or it.count
  if n and n > 1 then add("Count: " .. c.commas(n), C.gray) end
  add(cap(pretty(c.modOf(it))), C.blue)
  return L
end

function M.draw(t, pw, ph, c)
  local cur = M.cur
  if not cur or cur.name ~= t.name then return end
  local S, G = c.S, c.G
  local e = at(G.hov, cur.x, cur.y)
  cur.key = e and keyOf(e) or nil          -- re-resolved against this frame's layout
  if not e or S.held or S.popup or S.keyboard or S.pinfo then return end
  local k = G.k
  local ok, L = pcall(build, e[4].item, e[4], c)
  if not ok or not L then return end

  -- wrap to a width that still leaves the cursor side visible
  local maxW = math.max(60 * k, math.min(math.floor(pw * 0.55), 170 * k))
  local rows, w, nameRows = {}, 0, 1
  for li, l in ipairs(L) do
    local parts
    if l[3] then
      local ind = l[1]:match("^%s+") or ""
      parts = c.wrap(l[1], maxW - c.tw(ind), type(l[3]) == "number" and l[3] or nil)
      if ind ~= "" then for i = 1, #parts do parts[i] = ind .. parts[i] end end
    else parts = { c.fit(l[1], maxW) } end
    if li == 1 then nameRows = #parts end
    for _, p in ipairs(parts) do
      rows[#rows + 1] = { p, l[2] }
      w = math.max(w, c.tw(p))
    end
  end
  local lh = 10 * k
  local maxRows = math.max(1, math.floor((ph - 8 * k) / lh))
  if #rows > maxRows then
    for i = #rows, maxRows, -1 do rows[i] = nil end
    rows[maxRows] = { "...", C.dark }
  end
  local bw, bh = w + 8 * k, #rows * lh + 6 * k
  if #rows > nameRows then bh = bh + 2 * k end   -- gap under the name, like vanilla

  -- place it up-right of the cursor; flip left / clamp when it would leave the screen
  local x, y = cur.x + 10 * k, cur.y - 12 * k
  if x + bw > pw then x = cur.x - bw - 4 * k end
  if x < 1 then x = 1 end
  if y + bh > ph then y = ph - bh end
  if y < 1 then y = 1 end

  local R = c.R
  R(x + k, y, bw - 2 * k, bh, C.bg)
  R(x, y + k, bw, bh - 2 * k, C.bg)
  R(x + k, y + k, bw - 2 * k, k, C.b1)                -- top border
  R(x + k, y + bh - 2 * k, bw - 2 * k, k, C.b2)       -- bottom border
  R(x + k, y + 2 * k, k, bh - 4 * k, C.b1)            -- left
  R(x + bw - 2 * k, y + 2 * k, k, bh - 4 * k, C.b2)   -- right
  local ty = y + 3 * k
  for i, row in ipairs(rows) do
    c.txt(x + 4 * k, ty, row[1], row[2], true)
    ty = ty + lh
    if i == nameRows then ty = ty + 2 * k end
  end
end

return M

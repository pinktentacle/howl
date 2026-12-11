-- the opening: a held note's harmonics under the filter's curve, its peak
-- gliding where each sixteenth sends it while the groove's bars fill in;
-- then it screams up into the pedal, which clips it flat, and the scream
-- throws out the title, the groove running on under it. Silent; any key
-- skips it.

local Title = include("lib/title")

local S = {}

S.DUR = 3.3
local WORD = "howl"
local SC = 3
local TY = 6                    -- the title's ascender line
local TOP, BOT = 8, 36          -- the curve's box
local CEIL = 9                  -- where the pedal clips the scream
local OCT = 15.8                -- px an octave, as on the play page
local X1 = 25.6                 -- the held note (G#2), across
local STRIP = 36                -- the groove's bars: their top
local STEP0, STEP = 0.15, 0.08  -- the sixteenths
local SCREAM0, SCREAM = 1.15, 0.35
local FLY0, FLY = 1.55, 0.45
local SUB0 = 2.35
-- the groove's filter, step by step, as measured; its hats (2: accented)
local CUT = { 0.21, 0.163, 0.169, 0.122, 0.253, 0.182, 0.169, 0.122,
  0.206, 0.116, 0.188, 0.619, 0.233, 0.163, 0.286, 0.658 }
local HAT = { 2, 2, 1, 1, 2, 2, 1, 1, 2, 2, 1, 0, 2, 2, 1, 0 }

local function ease(x) x = util.clamp(x, 0, 1); return 1 - (1 - x) ^ 3 end
local function lv(x) return util.clamp(math.floor(x + 0.5), 0, 15) end

-- the same scatter every time
local function hash(i, k)
  local h = math.sin(i * 12.9898 + k * 78.233) * 43758.5453
  return h - math.floor(h)
end

-- the step playing at t (1-16, 0 before the first), how long since it
-- began, and how many steps came before it
local function step_at(t)
  if t < STEP0 then return 0, 0, -1 end
  local k = math.floor((t - STEP0) / STEP)
  return k % 16 + 1, t - STEP0 - k * STEP, k
end

-- the filter at t: its cutoff across (px), its resonance, and how far into
-- the scream it is (0-1). The sequence glides it; the scream takes it up.
local function filter_at(t)
  local i, a, k = step_at(t)
  local cut = CUT[1]
  if i > 0 then
    local from = (k > 0) and CUT[(i - 2) % 16 + 1] or CUT[1]
    cut = from + (CUT[i] - from) * util.clamp(a / (STEP * 0.6), 0, 1)
  end
  local x = 62 + (cut - 0.3) * 130
  local s = ease((t - SCREAM0) / SCREAM)
  return x + (116 - x) * s, 0.92 + 0.8 * s, s
end

-- flat to the cutoff, the resonance's peak, then 24 dB an octave
local MIDY = TOP + (BOT - TOP) * 0.55
local function curve_y(x, xc, res)
  local o = (x - xc) / OCT
  local db = (o > 0 and -24 * o or 0) + res * 22 * math.exp(-((o * 0.693 / 0.12) ^ 2))
  return util.clamp(MIDY - db * (BOT - TOP) / 50, CEIL, BOT)
end

local cells, x0
local function layout()
  if cells then return end
  cells = Title.cell_list(WORD, SC)
  x0 = math.floor(64 - Title.cells(WORD) * SC / 2)
  local w = Title.cells(WORD) * SC
  for n, c in ipairs(cells) do
    -- thrown from the peak, the end of the word nearest it first
    c.t = FLY0 + (1 - c[1] / w) * 0.3 + hash(n, 1) * 0.06
    local xc = filter_at(c.t)
    c.sx = xc - 2 + hash(n, 2) * 4
    c.sy = CEIL + hash(n, 3) * 3
  end
end

function S.draw(t)
  layout()
  screen.clear()
  screen.line_width(1)
  local fade = 1
  if t > S.DUR - 0.4 then fade = util.clamp((S.DUR - t) / 0.4, 0, 1) end
  local i, a = step_at(t)
  local kick = (i > 0 and (i - 1) % 4 == 0) and math.exp(-a / 0.07) or 0
  local xc, res, s = filter_at(t)
  -- the curve and the note's harmonics, until the scream has thrown them out
  local cl = util.clamp(t / 0.25, 0, 1) * util.clamp(1 - (t - FLY0) / 0.4, 0, 1) * fade
  if cl > 0 then
    local frame = math.floor(t * 30)
    local function y_at(x)
      local y = curve_y(x, xc, res)
      -- screaming, the peak shivers
      if s > 0 and math.abs(x - xc) < 6 and y > CEIL then
        y = util.clamp(y + (hash(frame, x) - 0.5) * 3 * s, CEIL, BOT)
      end
      return y
    end
    -- the harmonics (and the sub an octave below), as far as they pass
    for h = 0.5, 24, 0.5 do
      if h == 0.5 or h % 1 == 0 then
        local x = math.floor(X1 + OCT * math.log(h) / math.log(2)) + 0.5
        screen.level(lv((h == 0.5 and 4 or (h == 1 and 5 or 2)) * cl))
        screen.move(x, BOT)
        screen.line(x, y_at(x))
        screen.stroke()
      end
    end
    screen.level(lv(15 * cl))
    for x = 4, 124 do
      if x == 4 then screen.move(x, y_at(x)) else screen.line(x, y_at(x)) end
    end
    screen.stroke()
  end
  -- the groove's bars, each as it first plays, the step playing lit; under
  -- them the kicks and the hats
  for j = 1, 16 do
    if t >= STEP0 + (j - 1) * STEP then
      local here = j == i
      local x = math.floor(4 + (j - 1) * 7.5)
      local h = math.max(1, math.floor(CUT[j] / 0.8 * 10 + 0.5))
      screen.level(lv((here and 15 or (5 + 3 * kick)) * fade))
      screen.rect(x, STRIP + 10 - h, 6, h)
      screen.fill()
      if (j - 1) % 4 == 0 then
        screen.level(lv((here and 15 or 11) * fade))
        screen.rect(x, STRIP + 12, 2, 2)
        screen.fill()
      end
      if HAT[j] > 0 then
        screen.level(lv((here and 15 or (HAT[j] == 2 and 6 or 3)) * fade))
        screen.rect(x + 2, STRIP + 15, 2, 1)
        screen.fill()
      end
    end
  end
  -- thrown from the peak to the title's cells; landed, they thump with the kick
  for _, c in ipairs(cells) do
    local u = (t - c.t) / FLY
    if u > 0 then
      local e = ease(u)
      local tx, ty = x0 + c[1], TY + c[2]
      local x = c.sx + (tx - c.sx) * e
      local y = c.sy + (ty - c.sy) * e - math.sin(e * math.pi) * 6
      local sz = (u >= 1) and SC or math.max(1, math.floor(SC * e + 0.5))
      screen.level(lv(((u >= 1) and (12 + 3 * kick) or 15) * fade))
      screen.rect(math.floor(x + 0.5), math.floor(y + 0.5), sz, sz)
      screen.fill()
    end
  end
  -- the line under it
  if t > SUB0 then
    screen.font_face(1)
    screen.font_size(8)
    screen.level(lv(util.clamp((t - SUB0) / 0.35, 0, 1) * 8 * fade))
    screen.move(64, 61)
    screen.text_center("a juno screams into a pedal")
  end
end

return S

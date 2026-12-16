-- howl
-- a Juno-106 screaming
-- into a distortion pedal,
-- and a drum machine
--
-- play:   E1 tempo
--         E2 the filter (hand)
--         E3 the bender
--         K2 play / stop
--         K3 hold: scream
-- groove: E1 lane, E2 step,
--         E3 value, K3 flip
-- drums:  E1 kit, E2 knob,
--         E3 turn, K3 hit
-- juno:   E2 slider, E3 move
-- pedal:  E2 knob, E3 turn,
--         K3 bypass
-- K1+E1 page
--
-- grid: rows 1-4 the filter,
--       5 clap, 6 snare,
--       7 hat, 8 kick
--   (64 and 256: see README)
-- midi: keys, mod wheel, bend

engine.name = "Howl"

local musicutil = require("musicutil")
local Splash = include("lib/splash")
local splash_t0 = nil      -- the opening plays until splash_t0 + Splash.DUR, or a key
local swallowed = {}       -- keys whose press skipped the opening: their release too

local function splashing()
  return splash_t0 ~= nil and util.time() < splash_t0 + Splash.DUR
end
local function skip_splash()
  if splashing() then splash_t0 = nil; return true end
  return false
end

local g = grid.connect()
-- the grid's keys across and down: 8 x 8, 16 x 8 or 16 x 16
local function grid_size()
  local c, r = g.cols or 0, g.rows or 0
  return c > 0 and math.min(c, 16) or 16, r > 0 and math.min(r, 16) or 8
end
local m_in

local DATA = _path.data .. "howl/"
local PAGES = { "play", "groove", "drums", "juno", "pedal" }
local page = 1
local k1 = false
local playing = false
local step = 0
local amp = 0               -- output level (poll)
local pending = 0           -- the 909's renders still to make (poll)
local takes = -1            -- the 909's hat takes found (poll)
local msg, msg_until = nil, 0
local frame = 0

-- the groove: for each sixteenth, where the filter goes (the VCF slider,
-- 0..1), the note (an offset from the root: the drone moves only when it
-- changes), the kick and the snare (0 off, 1 on, 2 accented), the clap, the
-- hat (0 off, 1 closed, 2 closed accented, 3 open). The filter was measured
-- on a recording; the kick and hats were fitted to it with a TR-909.
local D = {
  cut   = { 0.21, 0.163, 0.169, 0.122, 0.253, 0.182, 0.169, 0.122,
            0.206, 0.116, 0.188, 0.619, 0.233, 0.163, 0.286, 0.658 },
  kick  = { 2, 0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0 },
  snare = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
  clap  = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
  hat   = { 2, 2, 1, 1, 2, 2, 1, 1, 2, 2, 1, 0, 2, 2, 1, 0 },
}
local groove = {}
local LANES = { "filter", "note", "kick", "snare", "clap", "hat" }
local HAT = { [0] = "-", "closed", "accent", "open" }
local lane, sel = 1, 1
local CUT_MAX = 0.8

-- the filter as the sequence moves it: from, to, since, over (seconds)
local glide = { from = D.cut[1], to = D.cut[1], t0 = 0, dur = 0 }
local screaming = false
local bend, bend_target, bend_touched = 0, 0, 0
local drone = nil           -- the note the sequence holds
local hit = { kick = 0, snare = 0, clap = 0, hat = 0 } -- when each drum last sounded

-- the juno page: sliders as on the panel
local SLIDERS = {
  { id = "vcf_res", label = "res", name = "vcf res" },
  { id = "vcf_env", label = "env", name = "vcf env" },
  { id = "vcf_kbd", label = "kbd", name = "vcf kbd" },
  { id = "bender_vcf", label = "bnd", name = "bender vcf" },
  { id = "dco_pwm", label = "pwm", name = "pwm" },
  { id = "dco_sub", label = "sub", name = "sub osc" },
  { id = "dco_noise", label = "nse", name = "noise" },
  { id = "hpf", label = "hpf", name = "hpf" },
}
local jsel = 1

-- the pedal page
local KNOBS = {
  { id = "pedal_level", label = "lvl", name = "level" },
  { id = "pedal_high", label = "hi", name = "high" },
  { id = "pedal_low", label = "lo", name = "low" },
  { id = "pedal_dist", label = "dst", name = "dist" },
  { id = "pedal_middle", label = "mid", name = "middle" },
  { id = "pedal_freq", label = "frq", name = "mid freq" },
  { id = "pedal_drive", label = "in", name = "drive in" },
}
local psel = 4

-- the drums page, by kit. The fitted drums: a kick and a hat drawn as they
-- sound. The machines: their knobs as on their panels, grouped by voice;
-- "hit" is the drum K3 plays.
local KITS = { "fitted", "808", "909" }
local FITTED = {
  { id = "kick_level", name = "kick level", hit = "kick" },
  { id = "kick_f0", name = "kick hit", hit = "kick" },
  { id = "kick_f1", name = "kick body", hit = "kick" },
  { id = "kick_tp", name = "kick fall", hit = "kick" },
  { id = "kick_ta", name = "kick decay", hit = "kick" },
  { id = "kick_click", name = "kick click", hit = "kick" },
  { id = "hat_level", name = "hat level", hit = "hat" },
  { id = "hat_freq", name = "hat tone", hit = "hat" },
  { id = "hat_decay", name = "hat decay", hit = "hat" },
}
-- the machines' knobs: param id, the engine's name, label, panel group, its hit
local M808 = {
  { id = "m808_bd_tone", key = "bdTone", label = "tone", group = "BD", hit = "kick", default = 0.5 },
  { id = "m808_bd_decay", key = "bdDecay", label = "decay", group = "BD", hit = "kick", default = 0.5 },
  { id = "m808_bd_level", key = "bdLevel", label = "level", group = "BD", hit = "kick", default = 0.8 },
  { id = "m808_sd_tone", key = "sdTone", label = "tone", group = "SD", hit = "snare", default = 0.5 },
  { id = "m808_sd_snappy", key = "sdSnappy", label = "snappy", group = "SD", hit = "snare", default = 0.5 },
  { id = "m808_sd_level", key = "sdLevel", label = "level", group = "SD", hit = "snare", default = 0.8 },
  { id = "m808_cp_level", key = "cpLevel", label = "level", group = "CP", hit = "clap", default = 0.8 },
  { id = "m808_ch_level", key = "chLevel", label = "ch lvl", group = "HH", hit = "hat", default = 0.8 },
  { id = "m808_oh_decay", key = "ohDecay", label = "oh dec", group = "HH", hit = "open", default = 0.5 },
  { id = "m808_oh_level", key = "ohLevel", label = "oh lvl", group = "HH", hit = "open", default = 0.8 },
  { id = "m808_accent", key = "accent", label = "accent", group = "AC", hit = "kick", default = 0.5 },
  { id = "m808_volume", key = "volume", label = "volume", group = "AC", hit = "kick", default = 0.7 },
}
local M909 = {
  { id = "m909_bd_tune", key = "bdTune", label = "tune", group = "BD", hit = "kick", default = 1 },
  { id = "m909_bd_attack", key = "bdAttack", label = "attack", group = "BD", hit = "kick", default = 0 },
  { id = "m909_bd_decay", key = "bdDecay", label = "decay", group = "BD", hit = "kick", default = 1 },
  { id = "m909_bd_level", key = "bdLevel", label = "level", group = "BD", hit = "kick", default = 0.75 },
  { id = "m909_sd_tune", key = "sdTune", label = "tune", group = "SD", hit = "snare", default = 0.5 },
  { id = "m909_sd_tone", key = "sdTone", label = "tone", group = "SD", hit = "snare", default = 0.5 },
  { id = "m909_sd_snappy", key = "sdSnappy", label = "snappy", group = "SD", hit = "snare", default = 0.5 },
  { id = "m909_sd_level", key = "sdLevel", label = "level", group = "SD", hit = "snare", default = 0.75 },
  { id = "m909_hc_level", key = "hcLevel", label = "level", group = "HC", hit = "clap", default = 0.75 },
  { id = "m909_ch_decay", key = "chDecay", label = "ch dec", group = "HH", hit = "hat", default = 1 },
  { id = "m909_oh_decay", key = "ohDecay", label = "oh dec", group = "HH", hit = "open", default = 0.5 },
  { id = "m909_hh_level", key = "hhLevel", label = "level", group = "HH", hit = "hat", default = 0.5 },
  { id = "m909_total", key = "totalAccent", label = "accent", group = "AC", hit = "kick", default = 0 },
  { id = "m909_volume", key = "volume", label = "volume", group = "AC", hit = "kick", default = 0.7 },
}
local dsel = { 1, 1, 1 } -- the knob selected, by kit

local function kit() return params:get("kit") end
local function knobs_of(k) return k == 1 and FITTED or (k == 2 and M808 or M909) end

local function say(s, dur)
  msg = s
  msg_until = util.time() + (dur or 1.4)
end

-- ------------------------------------------------------------------------
-- the filter

-- where the sequence has the filter now (the glide, as the engine does it)
local function lane_now()
  if glide.dur <= 0 then return glide.to end
  local u = util.clamp((util.time() - glide.t0) / glide.dur, 0, 1)
  return glide.from + (glide.to - glide.from) * u
end

-- and all of it: the hand, the scream on top
local function cut_now()
  return lane_now() + params:get("hand") + (screaming and params:get("scream") or 0)
end

local function filter_to(v, dur)
  glide.from = lane_now()
  glide.to = v
  glide.t0 = util.time()
  glide.dur = dur
  engine.cut(v, dur)
end

-- ------------------------------------------------------------------------
-- the drums

-- a step's drums: kick, snare (0, 1, 2 accented), clap, hat (0, 1, 2
-- accented, 3 open). The fitted kit has a kick and a hat; the machines all.
local function drums(kick, snare, clap, hat)
  local now = util.time()
  if kick > 0 then hit.kick = now end
  if snare > 0 then hit.snare = now end
  if clap > 0 then hit.clap = now end
  if hat > 0 then hit.hat = now end
  if kit() == 1 then
    if kick > 0 then engine.kick(params:get("kick_level") * (kick == 2 and 1 or 0.6)) end
    if hat > 0 then
      local level = hat == 1 and 0.4 or 1
      engine.hat(params:get("hat_level") * level)
    end
    return
  end
  local bits, accents = 0, 0
  if kick > 0 then bits = bits + 1; if kick == 2 then accents = accents + 1 end end
  if snare > 0 then bits = bits + 2; if snare == 2 then accents = accents + 2 end end
  if clap > 0 then bits = bits + 4 end
  if hat == 1 or hat == 2 then bits = bits + 8; if hat == 2 then accents = accents + 8 end end
  if hat == 3 then bits = bits + 16 end
  if accents > 0 then bits = bits + 32 end -- the step carries TOTAL ACCENT
  if bits > 0 then engine.drums(bits, accents) end
end

-- ------------------------------------------------------------------------
-- the sequencer

local function step_sec() return clock.get_beat_sec() / 4 end

local function hold(n)
  if n == drone then return end
  engine.note_on(n, 100)
  if drone then engine.note_off(drone) end
  drone = n
end

local function play_step(i)
  local s = groove[i]
  filter_to(s.cut, params:get("glide") * step_sec())
  hold(params:get("root") + s.note)
  drums(s.kick, s.snare, s.clap, s.hat)
end

local function run()
  while true do
    clock.sync(1 / 4)
    if playing then
      step = step % 16 + 1
      play_step(step)
    end
  end
end

local function start()
  playing = true
  step = 0
end

local function stop()
  playing = false
  engine.all_off()
  drone = nil
end

-- ------------------------------------------------------------------------
-- persistence

-- a groove saved by another version of the defaults is left aside
local GROOVE_VERSION = 3

local function save_groove()
  util.make_dir(DATA)
  local t = {}
  for i = 1, 16 do
    local s = groove[i]
    t[i] = { cut = s.cut, note = s.note, kick = s.kick, snare = s.snare, clap = s.clap, hat = s.hat }
  end
  tab.save({ version = GROOVE_VERSION, steps = t }, DATA .. "groove.data")
end

local function default_step(i)
  return { cut = D.cut[i], note = 0, kick = D.kick[i], snare = D.snare[i], clap = D.clap[i], hat = D.hat[i] }
end

local function load_groove()
  local f = util.file_exists(DATA .. "groove.data") and tab.load(DATA .. "groove.data") or nil
  local t = f and f.version == GROOVE_VERSION and f.steps or nil
  for i = 1, 16 do
    local s = t and t[i]
    if s and s.cut then
      groove[i] = { cut = s.cut, note = s.note or 0, kick = s.kick or 0, snare = s.snare or 0, clap = s.clap or 0, hat = s.hat or 0 }
    else
      groove[i] = default_step(i)
    end
  end
end

-- ------------------------------------------------------------------------
-- parameters

local function juno_param(id, name, key, default)
  params:add_control(id, name, controlspec.new(0, 1, "lin", 0.001, default))
  params:set_action(id, function(v) engine.juno(key, v) end)
end

local function pedal_param(id, name, key, default, max)
  params:add_control(id, name, controlspec.new(0, max or 1, "lin", 0.001, default))
  params:set_action(id, function(v) engine.pedal(key, v) end)
end

local function drum_param(id, name, spec, action)
  params:add_control(id, name, spec)
  if action then params:set_action(id, action) end
end

local function add_params()
  params:add_separator("howl")
  params:add_group("groove", 6)
  params:add_number("root", "root", 24, 72, 44, function(p) return musicutil.note_num_to_name(p:get(), true) end)
  params:add_control("glide", "glide (of a step)", controlspec.new(0.02, 1, "lin", 0.01, 0.27))
  params:add_control("closed", "filter closed", controlspec.new(0, 1, "lin", 0.001, 0.16))
  params:add_control("open", "filter open", controlspec.new(0, 1, "lin", 0.001, 0.64))
  params:add_option("autoplay", "play at start", { "no", "yes" }, 1)
  params:add_trigger("reset_groove", "groove: back to default")
  params:set_action("reset_groove", function()
    for i = 1, 16 do groove[i] = default_step(i) end
    say("groove: as measured")
  end)

  params:add_group("filter hand", 2)
  params:add_control("hand", "filter (hand)", controlspec.new(-0.6, 0.6, "lin", 0.001, 0))
  params:set_action("hand", function(v) engine.offset(v) end)
  params:add_control("scream", "scream", controlspec.new(0, 0.8, "lin", 0.001, 0.32))

  params:add_group("juno", 11)
  juno_param("vcf_res", "vcf res", "vcfRes", 0.924)
  juno_param("vcf_env", "vcf env", "vcfEnv", 0.25)
  juno_param("vcf_kbd", "vcf kbd", "vcfKbd", 1)
  juno_param("dco_pwm", "pwm", "dcoPwm", 0.045)
  juno_param("dco_sub", "sub", "dcoSub", 0.875)
  juno_param("dco_noise", "noise", "dcoNoise", 0.65)
  params:add_option("hpf", "hpf", { "0 (boost)", "1", "2", "3" }, 1)
  params:set_action("hpf", function(v) engine.juno("hpf", v - 1) end)
  juno_param("bender_dco", "bender dco", "benderDco", 0.3)
  juno_param("bender_vcf", "bender vcf", "benderVcf", 0.6)
  params:add_option("vca_mode", "vca", { "env", "gate" }, 2)
  params:set_action("vca_mode", function(v) engine.juno("vcaMode", v - 1) end)
  juno_param("vca_level", "vca level", "vcaLevel", 0.5)

  params:add_group("pedal", 8)
  pedal_param("pedal_dist", "dist", "dist", 0.9)
  pedal_param("pedal_high", "high", "high", 0.55)
  pedal_param("pedal_low", "low", "low", 0.6)
  pedal_param("pedal_middle", "middle", "middle", 1)
  pedal_param("pedal_freq", "mid freq", "freq", 0.5)
  pedal_param("pedal_level", "level", "level", 0.6)
  pedal_param("pedal_drive", "drive", "drive", 1.39, 4)
  params:add_option("pedal_bypass", "bypass", { "no", "yes" }, 1)
  params:set_action("pedal_bypass", function(v) engine.pedal("bypass", v - 1) end)

  params:add_group("drums", 2)
  params:add_option("kit", "kit", KITS, 1)
  params:set_action("kit", function(v) engine.kit(v - 1) end)
  params:add_control("drums_level", "machine level", controlspec.new(0, 4, "lin", 0.01, 1))
  params:set_action("drums_level", function(v) engine.drums_level(v) end)

  params:add_group("909", #M909)
  for _, k in ipairs(M909) do
    params:add_control(k.id, "909 " .. k.group:lower() .. " " .. k.label, controlspec.new(0, 1, "lin", 0.005, k.default))
    params:set_action(k.id, function(v) engine.m909(k.key, v) end)
  end

  params:add_group("808", #M808)
  for _, k in ipairs(M808) do
    params:add_control(k.id, "808 " .. k.group:lower() .. " " .. k.label, controlspec.new(0, 1, "lin", 0.005, k.default))
    params:set_action(k.id, function(v) engine.m808(k.key, v) end)
  end

  params:add_group("fitted drums", 9)
  drum_param("kick_level", "kick level", controlspec.new(0, 4, "lin", 0.01, 0.7))
  drum_param("kick_f0", "kick hit", controlspec.new(80, 600, "exp", 1, 366, "Hz"), function(v) engine.kick_set("f0", v) end)
  drum_param("kick_f1", "kick body", controlspec.new(30, 120, "exp", 0.5, 68.5, "Hz"), function(v) engine.kick_set("f1", v) end)
  drum_param("kick_tp", "kick fall", controlspec.new(0.005, 0.12, "exp", 0.001, 0.021, "s"), function(v) engine.kick_set("tp", v) end)
  drum_param("kick_ta", "kick decay", controlspec.new(0.04, 0.6, "exp", 0.001, 0.118, "s"), function(v) engine.kick_set("ta", v) end)
  drum_param("kick_click", "kick click", controlspec.new(0, 1, "lin", 0.01, 0.35), function(v) engine.kick_set("click", v) end)
  drum_param("hat_level", "hat level", controlspec.new(0, 1, "lin", 0.005, 0.26))
  drum_param("hat_freq", "hat tone", controlspec.new(2000, 12000, "exp", 10, 5550, "Hz"), function(v) engine.hat_set("freq", v) end)
  drum_param("hat_decay", "hat decay", controlspec.new(0.005, 0.15, "exp", 0.001, 0.075, "s"), function(v) engine.hat_set("decay", v) end)

  params:add_group("output", 2)
  params:add_control("amp", "level", controlspec.new(0, 2, "lin", 0.01, 0.6))
  params:set_action("amp", function(v) engine.amp(v) end)
  params:add_control("synth_level", "synth level", controlspec.new(0, 2, "lin", 0.01, 1))
  params:set_action("synth_level", function(v) engine.synth_level(v) end)

  params:add_group("midi", 2)
  params:add_number("midi_device", "device", 1, 16, 1)
  params:set_action("midi_device", function(v)
    if m_in then m_in.event = nil end
    m_in = midi.connect(v)
    m_in.event = midi_event
  end)
  params:add_number("midi_channel", "channel (0 = all)", 0, 16, 0)
end

-- ------------------------------------------------------------------------
-- midi: keys play, the mod wheel is the hand on the filter, the bender bends

function midi_event(data)
  local m = midi.to_msg(data)
  local ch = params:get("midi_channel")
  if ch ~= 0 and m.ch ~= ch then return end
  if m.type == "note_on" and m.vel > 0 then
    engine.note_on(m.note, m.vel)
  elseif m.type == "note_off" or (m.type == "note_on" and m.vel == 0) then
    if m.note ~= drone then engine.note_off(m.note) end
  elseif m.type == "cc" and m.cc == 1 then
    params:set("hand", m.val / 127 * 0.6)
  elseif m.type == "pitchbend" then
    bend_target = (m.val - 8192) / 8192
    bend_touched = util.time() + 3600 -- a wheel holds its place
  end
end

-- ------------------------------------------------------------------------
-- the moving parts: the bender's spring

local function animate()
  if util.time() > bend_touched then bend_target = bend_target * 0.78 end
  local b = bend + (bend_target - bend) * 0.4
  if math.abs(b) < 0.002 and math.abs(bend_target) < 0.002 then b = 0 end
  if math.abs(b - bend) > 0.001 or (b == 0 and bend ~= 0) then
    bend = b
    engine.juno("bender", bend)
  end
end

-- ------------------------------------------------------------------------
-- drawing

-- what the filter lets through, for the picture: flat to the cutoff, the
-- resonance peak, then 24 dB an octave; x across 40 Hz .. 8 kHz. The
-- cutoff is the KR-106's, measured on a held G#2 (env at 0.25): CUT_HZ at
-- CUT_AT on the slider, CUT_OCT octaves per unit, the keyboard on top; the
-- envelope (its sustain full) adds to the slider one for one.
local CUT_HZ, CUT_AT, CUT_OCT, ENV_OCT = 521, 0.3, 12.8, 12.8
local FMIN, FMAX = 40, 8000
local function x_of(f) return 4 + 120 * math.log(f / FMIN) / math.log(FMAX / FMIN) end
local function cutoff_hz()
  local u = cut_now() + bend * params:get("bender_vcf") * 0.3
  local oct = (u - CUT_AT) * CUT_OCT + (params:get("vcf_env") - 0.25) * ENV_OCT
  local n = drone or params:get("root")
  oct = oct + params:get("vcf_kbd") * (n - 44) / 12
  return CUT_HZ * 2 ^ oct
end
local function response(f, fc, res)
  local r = f / fc
  local db = r < 1 and 0 or -24 * math.log(r) / math.log(2)
  local peak = res * 22 * math.exp(-((math.log(r) / 0.12) ^ 2))
  return db + peak
end

local function draw_curve(top, bottom, live)
  local fc, res = cutoff_hz(), params:get("vcf_res")
  local base = top + (bottom - top) * 0.55
  local scale = (bottom - top) / 50
  -- the note's harmonics (and the sub an octave below), as far as they pass
  local f0 = musicutil.note_num_to_freq(drone or params:get("root"))
  for h = 0.5, 40, 0.5 do
    if h == 0.5 or h % 1 == 0 then
      local f = f0 * h
      if f > FMIN and f < FMAX then
        local x = x_of(f)
        local y = base - response(f, fc, res) * scale
        screen.level(h == 0.5 and 4 or (h == 1 and 5 or 2))
        screen.move(x, bottom)
        screen.line(x, util.clamp(y, top, bottom))
        screen.stroke()
      end
    end
  end
  -- the curve, shivering with the sound when the resonance screams
  screen.level(15)
  local jitter = live and amp * res * 3 or 0
  for x = 4, 124 do
    local f = FMIN * (FMAX / FMIN) ^ ((x - 4) / 120)
    local y = base - response(f, fc, res) * scale
    if math.abs(f / fc - 1) < 0.2 then y = y + (math.random() - 0.5) * jitter end
    y = util.clamp(y, top, bottom)
    if x == 4 then screen.move(x, y) else screen.line(x, y) end
  end
  screen.stroke()
  -- where it screams
  screen.level(8)
  local xc = x_of(util.clamp(fc, FMIN, FMAX))
  screen.move(xc, bottom + 2)
  screen.line(xc, bottom + 4)
  screen.stroke()
end

-- a step's drums in a cell 6 wide at (x, y): kick and snare side by side,
-- the clap a dot between, the hat a tick under (longer when open)
local function draw_drum_cell(x, y, s, here, dim)
  local lv = function(v, accent) return here and 15 or (accent and (dim and 7 or 11) or (dim and 3 or 6)) end
  if s.kick > 0 then screen.level(lv(s.kick, s.kick == 2)); screen.rect(x, y, 2, 2); screen.fill() end
  if s.snare > 0 then screen.level(lv(s.snare, s.snare == 2)); screen.rect(x + 4, y, 2, 2); screen.fill() end
  if s.clap > 0 then screen.level(lv(1, true)); screen.pixel(x + 2, y); screen.fill() end
  if s.hat > 0 then
    screen.level(lv(s.hat, s.hat >= 2))
    screen.rect(x + (s.hat == 3 and 0 or 2), y + 3, s.hat == 3 and 6 or 2, 1)
    screen.fill()
  end
end

-- the groove as a strip: the filter's bars, the drums under them
local function draw_strip(y)
  local now = util.time()
  for i = 1, 16 do
    local x = 4 + (i - 1) * 7.5
    local s = groove[i]
    local here = playing and i == step
    local h = math.max(1, math.floor(s.cut / CUT_MAX * 10 + 0.5))
    screen.level(here and 15 or 5)
    screen.rect(x, y + 10 - h, 6, h)
    screen.fill()
    draw_drum_cell(x, y + 12, s, here, false)
  end
  -- the kick, felt: a flash under the strip
  local k = util.clamp(1 - (now - hit.kick) / 0.15, 0, 1)
  if k > 0 then
    screen.level(math.floor(k * 6))
    screen.move(2, y + 18)
    screen.line(126, y + 18)
    screen.stroke()
  end
end

local function draw_header(title)
  screen.level(4)
  screen.move(2, 7)
  screen.text(title)
  screen.move(126, 7)
  screen.level(playing and 15 or 4)
  screen.text_right((playing and "> " or "") .. math.floor(params:get("clock_tempo") + 0.5))
end

-- the 909 rendering its voices: a dot that breathes next to the title
local function draw_rendering(x, y)
  if kit() ~= 3 or pending <= 0 then return end
  screen.level(4 + math.floor(4 + 4 * math.sin(frame / 3)))
  screen.circle(x, y, 1.5)
  screen.fill()
end

local function draw_play()
  draw_curve(9, 38, true)
  draw_strip(43)
  -- the hand, as a notch at the left edge; the bender at the right
  local hd = params:get("hand")
  if math.abs(hd) > 0.005 then
    screen.level(10)
    screen.move(1, 24)
    screen.line(1, 24 - hd * 22)
    screen.stroke()
  end
  if math.abs(bend) > 0.01 then
    screen.level(12)
    screen.move(127, 24)
    screen.line(127, 24 - bend * 14)
    screen.stroke()
  end
  screen.level(screaming and 15 or 3)
  screen.move(2, 7)
  screen.text(screaming and "howl!" or "howl")
  screen.level(2)
  screen.move(30, 7)
  screen.text(KITS[kit()])
  draw_rendering(48, 4)
  screen.move(126, 7)
  screen.level(playing and 15 or 4)
  screen.text_right((playing and "> " or "") .. math.floor(params:get("clock_tempo") + 0.5))
end

local function lane_value(i)
  local s = groove[i]
  if lane == 1 then return string.format("%.2f", s.cut)
  elseif lane == 2 then return musicutil.note_num_to_name(params:get("root") + s.note, true)
  elseif lane == 3 then return ({ [0] = "-", "on", "accent" })[s.kick]
  elseif lane == 4 then return ({ [0] = "-", "on", "accent" })[s.snare]
  elseif lane == 5 then return s.clap > 0 and "on" or "-"
  else return HAT[s.hat] end
end

-- the groove page's rows: filter bars 11..31, note 34, then a row of 4 for
-- each drum
local ROW = { kick = 38, snare = 44, clap = 50, hat = 56 }

local function draw_groove()
  draw_header(LANES[lane] .. " " .. sel .. ": " .. lane_value(sel))
  local xs = 4 + (sel - 1) * 7.5
  screen.level(2)
  screen.rect(xs - 1, 10, 8, 53)
  screen.stroke()
  local function yc(v) return 31 - v / CUT_MAX * 20 end
  screen.level(1)
  for _, v in ipairs({ params:get("closed"), params:get("open") }) do
    for x = 4, 124, 3 do screen.pixel(x, math.floor(yc(v))) end
  end
  screen.fill()
  for i = 1, 16 do
    local x = 4 + (i - 1) * 7.5
    local s = groove[i]
    local here = playing and i == step
    local top = math.floor(yc(s.cut))
    screen.level(here and 15 or (lane == 1 and (i == sel and 12 or 6) or 3))
    screen.rect(x, top, 6, 31 - top)
    screen.fill()
    local ny = 34 - math.floor(s.note / 12 * 2 + 0.5)
    screen.level(here and 15 or (lane == 2 and (i == sel and 12 or (s.note ~= 0 and 7 or 2)) or (s.note ~= 0 and 4 or 1)))
    screen.rect(x + 1, ny, 4, 1)
    screen.fill()
    -- the drums: filled when on, brighter when accented; open hats a ring
    local function cell(row, value, active, accent, open)
      if value > 0 then
        screen.level(here and 15 or (active and (accent and 15 or 8) or (accent and 7 or 4)))
        if open then screen.rect(x + 1, row, 4, 3); screen.stroke()
        else screen.rect(x + 1, row, 4, accent and 4 or 3); screen.fill() end
      elseif active then
        screen.level(1)
        screen.rect(x + 1, row + 3, 4, 1)
        screen.fill()
      end
    end
    cell(ROW.kick, s.kick, lane == 3, s.kick == 2)
    cell(ROW.snare, s.snare, lane == 4, s.snare == 2)
    cell(ROW.clap, s.clap, lane == 5, true)
    cell(ROW.hat, s.hat, lane == 6, s.hat == 2, s.hat == 3)
  end
  -- which lane E3 moves
  local ly = ({ 11, 32, ROW.kick, ROW.snare, ROW.clap, ROW.hat })[lane]
  local lh = ({ 20, 4, 4, 4, 4, 4 })[lane]
  screen.level(15)
  screen.move(1, ly)
  screen.line(1, ly + lh)
  screen.stroke()
end

-- the fitted kick's picture: its amplitude (shaded) and its pitch (the line)
local function draw_kick(x0, y0, w, h, on, flash)
  local f0, f1 = params:get("kick_f0"), params:get("kick_f1")
  local tp, ta = params:get("kick_tp"), params:get("kick_ta")
  local T = 0.3
  local mid = y0 + h / 2
  local loud = math.min(1, 0.35 + params:get("kick_level") / 2)
  local function yf(f) return y0 + h - 1 - (math.log(f / 25) / math.log(700 / 25)) * (h - 2) end
  for i = 0, w - 1, 2 do
    local t = i / w * T
    local half = math.exp(-t / ta) * loud * (h / 2 - 1)
    screen.level(math.floor(1 + flash * 4 + (on and 2 or 0)))
    screen.move(x0 + i, mid - half)
    screen.line(x0 + i, mid + half)
    screen.stroke()
  end
  screen.level(on and 15 or 8)
  for i = 0, w - 1 do
    local t = i / w * T
    local f = f1 + (f0 - f1) * math.exp(-t / tp)
    if i == 0 then screen.move(x0, yf(f)) else screen.line(x0 + i, yf(f)) end
  end
  screen.stroke()
end

-- the fitted hat's picture: noise, as long as it rings, as fine as its tone
local function draw_hat(x0, y0, w, h, on, flash)
  local d, tone = params:get("hat_decay"), params:get("hat_freq")
  local T = 0.15
  local mid = y0 + h / 2
  local gap = tone > 8000 and 1 or (tone > 4000 and 2 or 3)
  local seed = 7
  for i = 0, w - 1, gap do
    seed = (seed * 1103515245 + 12345) % 2147483648
    local r = seed / 2147483648
    local a = math.exp(-(i / w * T) / d) * math.min(1, 0.35 + params:get("hat_level"))
    local half = a * (0.3 + 0.7 * r) * (h / 2 - 1)
    if half >= 0.5 then
      screen.level(math.floor(2 + flash * 6 + (on and 5 or 0)))
      screen.move(x0 + i, mid - half)
      screen.line(x0 + i, mid + half)
      screen.stroke()
    end
  end
end

local function flash_of(name, dur)
  return util.clamp(1 - (util.time() - hit[name]) / (dur or 0.2), 0, 1)
end

local function draw_fitted()
  local d = FITTED[dsel[1]]
  draw_header(d.name .. " " .. params:string(d.id))
  draw_kick(4, 12, 64, 36, d.hit == "kick", flash_of("kick"))
  draw_hat(76, 12, 48, 36, d.hit == "hat", flash_of("hat", 0.12))
  for i, k in ipairs(FITTED) do
    local x = k.hit == "kick" and (8 + (i - 1) * 11) or (82 + (i - 7) * 16)
    screen.level(i == dsel[1] and 15 or 3)
    screen.rect(x - 1, 54, 3, 3)
    screen.fill()
  end
  screen.level(4)
  screen.move(36, 63)
  screen.text_center("kick")
  screen.move(100, 63)
  screen.text_center("hat")
end

local function knob(x, y, r, v, on, label)
  screen.level(on and 12 or 4)
  screen.move(x + r, y)
  screen.circle(x, y, r)
  screen.stroke()
  local a = math.pi * (0.75 + 1.5 * v)
  screen.level(on and 15 or 8)
  screen.move(x, y)
  screen.line(x + math.cos(a) * r, y + math.sin(a) * r)
  screen.stroke()
  if label then
    screen.level(on and 12 or 3)
    screen.move(x, y + r + 7)
    screen.text_center(label)
  end
end

-- a machine's panel: a column of knobs for each voice, its name under it,
-- lit when it sounds; the selected knob's name and value in the header
local function draw_machine(list, title)
  local k = kit()
  local d = list[dsel[k]]
  draw_header(title .. " " .. d.group:lower() .. " " .. d.label .. " " .. string.format("%.2f", params:get(d.id)))
  draw_rendering(124, 12)
  -- the groups, in order, each a column of up to two knobs a row
  local groups, order = {}, {}
  for i, kn in ipairs(list) do
    if not groups[kn.group] then groups[kn.group] = {}; table.insert(order, kn.group) end
    table.insert(groups[kn.group], i)
  end
  local widths, total = {}, 0
  for _, gname in ipairs(order) do
    widths[gname] = #groups[gname] > 1 and 2 or 1
    total = total + widths[gname]
  end
  local cw = 124 / total
  local x = 2
  local flash = { kick = flash_of("kick"), snare = flash_of("snare"), clap = flash_of("clap"), hat = flash_of("hat", 0.12), open = flash_of("hat", 0.3) }
  for _, gname in ipairs(order) do
    local idx = groups[gname]
    local cols = widths[gname]
    local w = cols * cw
    -- the voice's frame, lit as it plays
    local f = flash[list[idx[1]].hit] or 0
    screen.level(math.floor(1 + f * 6))
    screen.rect(x + 1, 11, w - 2, 44)
    screen.stroke()
    for j, i in ipairs(idx) do
      local col, row = (j - 1) % cols, math.floor((j - 1) / cols)
      local kx = x + (col + 0.5) * cw
      local ky = 19 + row * 13
      knob(kx, ky, 4, params:get(list[i].id), i == dsel[k])
    end
    screen.level((list[dsel[k]].group == gname) and 15 or 5)
    screen.move(x + w / 2, 62)
    screen.text_center(gname)
    x = x + w
  end
end

local function draw_drums()
  local k = kit()
  if k == 1 then draw_fitted()
  elseif k == 2 then draw_machine(M808, "808")
  else draw_machine(M909, "909") end
  if k == 3 and takes == 0 and not (msg and util.time() < msg_until) then
    screen.level(0)
    screen.rect(4, 26, 120, 12)
    screen.fill()
    screen.level(10)
    screen.move(64, 34)
    screen.text_center("no hats in audio/tr909-ar")
  end
end

local function draw_juno()
  local sl = SLIDERS[jsel]
  draw_header(sl.name .. "  " .. (sl.id == "hpf" and tostring(params:get("hpf") - 1) or string.format("%.2f", params:get(sl.id))))
  for i, s in ipairs(SLIDERS) do
    local x = 6 + (i - 1) * 15
    local v = s.id == "hpf" and (params:get("hpf") - 1) / 3 or params:get(s.id)
    screen.level(2)
    screen.move(x + 3, 13)
    screen.line(x + 3, 47)
    screen.stroke()
    local y = 47 - v * 34
    screen.level(i == jsel and 15 or 6)
    screen.rect(x, y - 1, 7, 3)
    screen.fill()
    -- the labels on two rows, so neighbours never touch
    screen.level(i == jsel and 12 or 3)
    screen.move(x + 3, i % 2 == 1 and 56 or 63)
    screen.text_center(s.label)
  end
end

local function draw_pedal()
  local bypass = params:get("pedal_bypass") == 2
  -- the enclosure
  screen.level(3)
  screen.rect(30, 9, 68, 54)
  screen.stroke()
  -- top row: level, high, low, dist
  for i = 1, 4 do
    local k = KNOBS[i]
    knob(38 + (i - 1) * 17, 17, 5, params:get(k.id), psel == i, k.label)
  end
  -- the mid knob, freq around it
  local mv, fv = params:get("pedal_middle"), params:get("pedal_freq")
  knob(56, 42, 4, mv, psel == 5, "")
  screen.level(psel == 6 and 15 or 6)
  local a = math.pi * (0.75 + 1.5 * fv)
  screen.move(56 + math.cos(a) * 6, 42 + math.sin(a) * 6)
  screen.line(56 + math.cos(a) * 9, 42 + math.sin(a) * 9)
  screen.stroke()
  screen.level((psel == 5 or psel == 6) and 12 or 3)
  screen.move(56, 59)
  screen.text_center(psel == 6 and "freq" or "mid")
  -- the LED and the footswitch
  screen.level(bypass and 1 or (8 + math.floor(amp * 7)))
  screen.move(84, 36)
  screen.circle(82, 36, 2)
  screen.fill()
  screen.level(6)
  screen.rect(76, 46, 12, 8)
  screen.stroke()
  -- the drive into it, on the left
  local d = params:get("pedal_drive") / 4
  screen.level(2)
  screen.move(16, 14)
  screen.line(16, 52)
  screen.stroke()
  screen.level(psel == 7 and 15 or 6)
  screen.rect(13, 51 - d * 37, 7, 3)
  screen.fill()
  screen.level(psel == 7 and 12 or 3)
  screen.move(16, 60)
  screen.text_center("in")
  local k = KNOBS[psel]
  screen.level(4)
  screen.move(2, 7)
  screen.text(bypass and "pedal off" or "pedal")
  screen.move(126, 7)
  screen.level(10)
  screen.text_right(k.name .. " " .. string.format("%.2f", params:get(k.id)))
end

function redraw()
  screen.clear()
  screen.aa(0)
  screen.line_width(1)
  screen.font_face(1)
  screen.font_size(8)
  if splashing() then
    Splash.draw(util.time() - splash_t0)
    screen.update()
    return
  end
  if page == 1 then draw_play()
  elseif page == 2 then draw_groove()
  elseif page == 3 then draw_drums()
  elseif page == 4 then draw_juno()
  else draw_pedal() end
  if msg and util.time() < msg_until then
    screen.level(0)
    local w = math.max(100, screen.text_extents(msg) + 8)
    screen.rect(64 - w / 2, 24, w, 14)
    screen.fill()
    screen.level(15)
    screen.move(64, 33)
    screen.text_center(msg)
  end
  screen.update()
end

-- ------------------------------------------------------------------------
-- grid: rows 1-4 the filter (4 closed, 2 open, 1 past it), 5 claps,
-- 6 snares, 7 hats (closed, accented, open), 8 kicks (on, accented). On 64
-- keys, eight steps: those of the one chosen (K1 held, the left half of the
-- grid: 1 to 8, the right half: 9 to 16). On 256, the filter has eight rows
-- (8 closed, 4 open) and each way to strike a drum a row of its own.

-- rows 9 to 16: the drum, how it is struck, its light
local TALL = {
  { "clap", 1, 7 }, { "snare", 2, 11 }, { "snare", 1, 5 }, { "hat", 3, 7 },
  { "hat", 2, 10 }, { "hat", 1, 4 }, { "kick", 2, 11 }, { "kick", 1, 5 },
}
local LANE_OF = { clap = 5, snare = 4, hat = 6, kick = 3 }

-- the filter at row r of n, and the row of a value
local function row_value(r, n)
  local c, o = params:get("closed"), params:get("open")
  return util.clamp(c + (n - r) * (o - c) / (n / 2), 0, CUT_MAX)
end

local function value_row(v, n)
  local c, o = params:get("closed"), params:get("open")
  local k = (o - c) ~= 0 and (v - c) / ((o - c) / (n / 2)) or 0
  return util.clamp(n - math.floor(k + 0.5), 1, n)
end

local function grid_redraw()
  if not g.device then return end
  g:all(0)
  local cols, rows = grid_size()
  local n = rows // 2          -- the filter's rows
  if splashing() then
    -- the opening: a filter's peak sweeping the top rows, the kick pulsing
    -- on the bottom one, all fading out
    local t = util.time() - splash_t0
    local fade = util.clamp(Splash.DUR - t, 0, 1)
    local head = (t * 9 * cols / 16) % cols
    local kick = math.exp(-(t % 0.32) / 0.08)
    for x = 1, cols do
      local d = math.abs(x - 1 - head)
      d = math.min(d, cols - d) * 16 / cols
      local up = 1 + math.floor(math.exp(-d * d / 4) * (n - 0.01))
      for r = n + 1 - up, n do g:led(x, r, math.floor(((r == n + 1 - up) and 6 or 2) * fade + 0.5)) end
      if (x - 1) % (cols // 4) == 0 then g:led(x, rows, math.floor((1 + 5 * kick) * fade + 0.5)) end
    end
    g:refresh()
    return
  end
  for x = 1, cols do
    local i = (cols < 16 and sel > 8) and x + 8 or x
    local s = groove[i]
    local here = playing and i == step
    local rest = here and 1 or 0
    -- K1 held: which half is shown
    if cols < 16 and k1 and (x > 4) == (sel > 8) then rest = 2 end
    local top = value_row(s.cut, n)
    for r = 1, n do
      if r == top then g:led(x, r, here and 15 or 10)
      elseif r > top then g:led(x, r, here and 6 or 3)
      elseif rest > 0 then g:led(x, r, rest) end
    end
    if rows > 8 then
      for k, q in ipairs(TALL) do
        g:led(x, n + k, s[q[1]] == q[2] and (here and 15 or q[3]) or rest)
      end
    else
      g:led(x, 5, s.clap > 0 and (here and 15 or 7) or rest)
      g:led(x, 6, s.snare > 0 and (here and 15 or (s.snare == 2 and 11 or 5)) or rest)
      g:led(x, 7, s.hat > 0 and (here and 15 or ({ 4, 10, 7 })[s.hat]) or rest)
      g:led(x, 8, s.kick > 0 and (here and 15 or (s.kick == 2 and 11 or 5)) or rest)
    end
  end
  g:refresh()
end

g.key = function(x, y, z)
  if z == 1 and skip_splash() then return end
  if z == 0 then return end
  local cols, rows = grid_size()
  local n = rows // 2
  if cols < 16 then
    if k1 then
      sel = (sel - 1) % 8 + (x > 4 and 9 or 1)
      return
    end
    if sel > 8 then x = x + 8 end
  end
  local s = groove[x]
  if y <= n then s.cut = row_value(y, n); lane = 1
  elseif rows > 8 then
    local q = TALL[y - n]
    s[q[1]] = s[q[1]] == q[2] and 0 or q[2]
    lane = LANE_OF[q[1]]
  elseif y == 5 then s.clap = s.clap > 0 and 0 or 1; lane = 5
  elseif y == 6 then s.snare = (s.snare + 1) % 3; lane = 4
  elseif y == 7 then s.hat = (s.hat + 1) % 4; lane = 6
  else s.kick = (s.kick + 1) % 3; lane = 3 end
  sel = x
end

-- ------------------------------------------------------------------------
-- controls

local function flip(i)
  local s = groove[i]
  if lane == 1 then
    local c, o = params:get("closed"), params:get("open")
    s.cut = math.abs(s.cut - c) <= math.abs(s.cut - o) and o or c
  elseif lane == 2 then s.note = 0
  elseif lane == 3 then s.kick = s.kick > 0 and 0 or 2
  elseif lane == 4 then s.snare = s.snare > 0 and 0 or 1
  elseif lane == 5 then s.clap = s.clap > 0 and 0 or 1
  else s.hat = (s.hat + 1) % 4 end
end

local function audition(which)
  if which == "kick" then drums(2, 0, 0, 0)
  elseif which == "snare" then drums(0, 2, 0, 0)
  elseif which == "clap" then drums(0, 0, 1, 0)
  elseif which == "open" then drums(0, 0, 0, 3)
  else drums(0, 0, 0, 2) end
end

function enc(n, d)
  if skip_splash() then return end
  if n == 1 and k1 then
    page = util.clamp(page + d, 1, #PAGES)
    return
  end
  if page == 1 then
    if n == 1 then params:delta("clock_tempo", d)
    elseif n == 2 then params:delta("hand", d * 0.5)
    elseif n == 3 then
      bend_target = util.clamp(bend_target + d * 0.06, -1, 1)
      bend_touched = util.time() + 0.15
    end
  elseif page == 2 then
    if n == 1 then lane = util.clamp(lane + d, 1, #LANES)
    elseif n == 2 then sel = util.clamp(sel + d, 1, 16)
    elseif n == 3 then
      local s = groove[sel]
      if lane == 1 then s.cut = util.clamp(s.cut + d * 0.005, 0, CUT_MAX)
      elseif lane == 2 then s.note = util.clamp(s.note + d, -12, 12)
      elseif lane == 3 then s.kick = util.clamp(s.kick + d, 0, 2)
      elseif lane == 4 then s.snare = util.clamp(s.snare + d, 0, 2)
      elseif lane == 5 then s.clap = util.clamp(s.clap + d, 0, 1)
      else s.hat = util.clamp(s.hat + d, 0, 3) end
    end
  elseif page == 3 then
    local k = kit()
    local list = knobs_of(k)
    if n == 1 then params:delta("kit", d)
    elseif n == 2 then dsel[k] = util.clamp(dsel[k] + d, 1, #list)
    elseif n == 3 then params:delta(list[dsel[k]].id, d) end
  elseif page == 4 then
    if n == 2 then jsel = util.clamp(jsel + d, 1, #SLIDERS)
    elseif n == 3 then params:delta(SLIDERS[jsel].id, d * (SLIDERS[jsel].id == "hpf" and 1 or 0.5)) end
  else
    if n == 2 then psel = util.clamp(psel + d, 1, #KNOBS)
    elseif n == 3 then params:delta(KNOBS[psel].id, d * 0.5) end
  end
end

function key(n, z)
  if n == 1 then k1 = z == 1; return end
  -- a press that skips the opening does nothing else, nor its release (K3
  -- would end a scream)
  if z == 1 and skip_splash() then swallowed[n] = true; return end
  if z == 0 and swallowed[n] then swallowed[n] = nil; return end
  if n == 2 and z == 1 then
    if playing then stop() else start() end
    return
  end
  if n == 3 then
    if page == 1 then
      screaming = z == 1
      engine.scream(screaming and params:get("scream") or 0)
    elseif z == 1 then
      if page == 2 then flip(sel)
      elseif page == 3 then audition(knobs_of(kit())[dsel[kit()]].hit)
      elseif page == 4 then
        local id = SLIDERS[jsel].id
        local p = params:lookup_param(id)
        params:set(id, (p.controlspec and p.controlspec.default) or p.default or params:get(id))
        say(SLIDERS[jsel].label .. ": as set")
      else
        params:set("pedal_bypass", params:get("pedal_bypass") == 2 and 1 or 2)
        say(params:get("pedal_bypass") == 2 and "pedal off: the synth alone" or "pedal on")
      end
    end
  end
end

-- ------------------------------------------------------------------------

function init()
  splash_t0 = util.time()
  load_groove()
  add_params()
  params:bang() -- connects the midi device too, and picks the kit
  params:set("clock_tempo", 130)
  engine.cut(groove[1].cut, 0)

  local p = poll.set("amp_out_l", function(v) amp = util.clamp(v * 2, 0, 1) end)
  p.time = 1 / 20
  p:start()
  local pr = poll.set("pending909", function(v) pending = v end)
  pr.time = 0.25
  pr:start()
  local pt = poll.set("takes909", function(v) takes = v end)
  pt.time = 1
  pt:start()

  clock.run(run)
  clock.run(function()
    while true do
      clock.sleep(1 / 30)
      frame = frame + 1
      animate()
      redraw()
      if frame % 2 == 0 then grid_redraw() end
    end
  end)
  if params:get("autoplay") == 2 then start() end
  say("K2 to play", Splash.DUR + 2)
end

function cleanup()
  stop()
  save_groove()
end

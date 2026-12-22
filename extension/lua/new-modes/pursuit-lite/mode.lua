-- Pursuit Lite. Keep the enum values stable across CM presets.
local CONFIG = (function ()
  local ini = ac.INIConfig.scriptSettings()
  local function choice(key, default, low, high)
    local v = tonumber(ini:get('SETTINGS', key, default))
    if not v or v < low or v > high or v ~= math.floor(v) then return default end
    return v
  end
  local tactics = choice('TACTICS', 3, 0, 3)
  local air = choice('AIR', 4, 0, 5)
  local display = choice('DISPLAY', 3, 0, 3)
  local rules = choice('RULES', 2, 1, 3)
  return {
    maxHeat = choice('MAX_HEAT', 5, 1, 5), maxUnits = choice('MAX_UNITS', 8, 1, 8),
    heatRate = ({0.5, 1, 1.5, 2})[choice('PACE', 2, 1, 4)],
    ram = tactics >= 2, pit = tactics >= 2, box = tactics >= 1, roadblocks = tactics >= 1, rhino = tactics == 3,
    heli = air > 0, heliHeat = air > 0 and air or 4, heliStunts = true, heliLight = true,
    sirenVolume = ({0, 0.35, 0.72, 1, 1.5})[choice('SIREN', 2, 0, 4) + 1],
    hudMeter = display > 0, hudBanner = display == 3, hudWarnings = display >= 2, hudGains = display == 3,
    escape = ({10, 15, 25})[rules], capture = ({4, 2.5, 2})[rules]
  }
end)()
ac.log(string.format('[Pursuit Lite] heat=%d rate=%.2f units=%d ram=%s rhino=%s air=%d siren=%.2f escape=%d capture=%.1f',
  CONFIG.maxHeat, CONFIG.heatRate, CONFIG.maxUnits, tostring(CONFIG.ram), tostring(CONFIG.rhino),
  CONFIG.heli and CONFIG.heliHeat or 0, CONFIG.sirenVolume, CONFIG.escape, CONFIG.capture))

-- Forward declaration: the pause-menu callback is registered before the HUD drawing section below.
local hud
local START_SPEED = 35
local CAPTURE_RADIUS = 16
local CAPTURE_SECONDS = CONFIG.capture
local ESCAPE_DISTANCE = 650
local ESCAPE_SECONDS = CONFIG.escape
local UPDATE_STEP = 0.08
local SPAWN_GAPS = {-36, 82, -70, 128, -105, 172, -142, 225}
-- AI cars taken as police: the pool (0.7.0). At most eight of them are out on the road at once (HEAT.units).
local MAX_UNITS = 16
local AI_AGGRESSION = 1.0
local AI_CAUTION = 0
local BLOCK_ENTER_GAP = 4.5
local BLOCK_KEEP_GAP = 1.8
local BLOCK_RANGE = 650
local BLOCK_LEAD = 195
local BLOCK_RETRY_PRIORITY = 24
local CONTACT_DURATION = 4.5
local CONTACT_COOLDOWN = 2.6
local RELEASE_STEERING = 0 / 0
local SPIKE_GRIP_DECREASE = 0.34
local SPIKE_DURATION = 1.45
local TACTIC_DURATION = 8
local STALL_DELAY = 3.0

-- Direct driving, catch-up and emergency equipment (0.5.0), crash limits (0.5.1):
-- attackLateral   m/s²: unit speed² × sharpest AI-line curvature in the 90 m ahead of the player; above it no ram
--                 starts or goes on
-- attackEdge      share of the way from the AI line to the road edge beyond which attackers get no push
-- pushCornering   m/s² of lateral acceleration above which chasers and rammers get no push
-- strikeRange, strikeTime, strikeClosing   final ram: within 12 m, for 3.5 s, begun at most 30 km/h faster
-- wallCooldown    s before a unit that hit a wall may attack again
-- trailLateral    m/s² of cornering allowed when following the player's path (5.5 when wet)
-- edgeMargin      extra metres kept from the road edge at 160 km/h, from none at 80 km/h
-- cautionRange    m beyond which AC's normal following distance (caution 1) returns
-- followTime      s of road ahead (25-60 m) in which another police car in a unit's lane brings that distance back
-- offRouteSettle  s after the player is declared off the AI line during which no one attacks or takes its path
-- trailLost       m from the trail point it follows beyond which a unit leaves the trail to the AI
-- pitMaxSpeed     km/h above which no PIT starts (the unit's or the player's speed); one under way stops 20 above it
local DRIVE = {
  ramRange = 45, ramUnits = 2, ramPush = 0.7, ramBackoff = 1.0, ramGiveUp = 7, ramCooldown = 1.5,
  ramClosing = 8.5,
  pitHook = 0.75, pitMaxSpeed = 100,
  stuckSpeed = 7, stuckDelay = 1.3, stuckCycles = 3,
  trailSpacing = 4, trailPoints = 450, offRouteEnter = 0.5, offRouteExit = 1.5, trailJoin = 18, offRouteSettle = 2, trailLost = 60,
  trailStartLength = 96,
  chaseAccel = 1.0, boostAccel = 2.6, attackAccel = 4.5, physicsRate = 333,
  -- Pinning (0.8.0, see pin.update()): pinDecel m/s2 by heat level, for pinHold s after a touch seen within pinTouch
  -- s, plus pinGain m/s2 for every m/s above a target speed that falls at pinDecel, up to pinMax m/s2 in all. The
  -- second way to be caught: under slowCaptureSpeed km/h for slowCaptureTime s with a unit close by.
  pinDecel = {4, 5, 6, 7, 8}, pinHold = 0.4, pinTouch = 0.15, pinGain = 2.5, pinMax = 14,
  slowCaptureSpeed = 20, slowCaptureTime = 5,
  attackLateral = 5.5, attackEdge = 0.85, wallCooldown = 4, cautionRange = 80, followTime = 2,
  strikeRange = 12, strikeTime = 3.5, strikeClosing = 30, pushCornering = 3, trailLateral = 8, edgeMargin = 1.2,
  levelCatchUp = 0.3,
  sirenVoices = 5, sirenVolume = CONFIG.sirenVolume, sirenCabin = 0.8, sirenNear = 25,
  -- Turning round (0.6.0):
  -- flipDelay, flipSpeed  s the player must drive against the chase along the AI line, above flipSpeed km/h, before
  --                       the whole chase turns round with it; flipCooldown s between two such turns
  -- turnHidden            m from the player beyond which a unit out of the camera's view turns round on the spot
  --                       instead of in a three-point turn; turnSpeed km/h of a three-point turn
  -- returnSpeed, returnDelay  a player slower than returnSpeed km/h for returnDelay s brings back the units ahead
  --                       of it, up to returnRange m ahead (a shorter wait turned units round in every hairpin)
  flipDelay = 1.5, flipSpeed = 15, flipCooldown = 4, turnHidden = 70, turnSpeed = 10, turnTime = 16,
  returnSpeed = 25, returnDelay = 2.0, returnRange = 350,
  -- Roadblocks (0.6.0; 0.7.0 from the pool): a unit is placed deployNear-deployFar m ahead of the player, one block
  -- every deployInterval s. The block leaves deployGap m of road open, and takes a second car when one car would leave
  -- more than deploySecond m beyond that.
  deployNear = 320, deployFar = 760, deployInterval = 35, deployGap = 3.2, deploySecond = 1.2,
  -- The police pool (0.7.0), see pool.hide():
  -- recallAfter   s a unit must have been ESCAPE_DISTANCE m or more from the player, out of the camera's view, before
  --               it goes back to the pool
  -- recallNear    m from the player beyond which a unit that cannot drive on (stalled, stuck, sent into the pit lane)
  --               goes back to the pool once out of view; nearer, it stays where it is
  -- unitFar       m from the player from which a unit counts as out of view for these (0.9.0): a car is a few
  --               pixels there
  -- dispatchGaps  m behind the player along the AI line where a reinforcement may enter, out of view; dispatchTrail
  --               the nearest and furthest m back along the player's trail when it is off the AI line; dispatchNear
  --               m in a straight line it stays from the player even so (a hairpin brings 300 m of road within 183 m)
  -- dispatchInterval, dispatchContact   s between reinforcements; they come only while a unit is within
  --               dispatchContact m of the player (one getting away meets roadblocks instead)
  recallAfter = 3, recallNear = 300, unitFar = 800, dispatchGaps = {-260, -300, -340, -380},
  dispatchTrail = {220, 360}, dispatchNear = 200, dispatchInterval = 8, dispatchContact = 260,
  -- Reinforcements from ahead (0.8.1), see pool.ahead(): aheadUnits is the most units ahead of the player for one
  -- more to come from there (by heat level, see HEAT.tactics); it enters aheadNear-aheadFar m ahead, out of view, if
  -- the player goes at aheadSpeed km/h or more. aheadFar stays under ESCAPE_DISTANCE: further off, out of view, a
  -- unit goes back to the pool (pool.check()).
  aheadUnits = 0, aheadNear = 360, aheadFar = 560, aheadSpeed = 80,
  -- The Rhino (0.7.0), see pool.charge(): chargeNear-chargeFar m ahead of the player where it is put down for its
  -- run, chargeSpeed km/h it drives at, chargeTime s a run lasts at most, chargeInterval s from one run to the next;
  -- in the last chargeCommit m it keeps the lane it has picked, so a player who sees it coming can get out of its way.
  -- It sets out only with no unit more than chargeClear m ahead of the player, nor one sent ahead that the player has
  -- not reached (0.9.0, see pool.farAhead()); units nearer go to a side with wayRoom m between them and the player's
  -- lane where there is one (see makeWay()).
  chargeNear = 450, chargeFar = 1000, chargeSpeed = 120, chargeTime = 40, chargeInterval = 30, chargeCommit = 60,
  chargeHold = 12, chargeChase = 25, fallbackSpeed = 35, chargeClear = 120, wayRoom = 2.6,
  -- No new ram or PIT for rhinoGrace s after the Rhino hits the player (0.8.0, by level, see HEAT.tactics). Imola
  -- 'rhino7' on 0.7.0: a ram began 0.19 s after the hit, which with damage on can wreck the player's car at once.
  rhinoGrace = 2
}

-- `lights` lists 0-based extra switches (A = 0) that run the light bar. Doors and mirrors sit on other switches.
-- (Until 0.6.0 this table gave each model its duty too; since 0.7.0 weight and power decide, see initialize().)
local UNIT_PROFILES = {
  bk_ford_crown_vic_10_stock = {name = 'Crown Victoria', lights = {0}},
  bk_ford_crown_vic_10_stock_unmarked = {name = 'Unmarked Crown', lights = {0}},
  crown_s210_police = {name = 'Japanese Crown', lights = {0, 1}},
  crown_undercover = {name = 'Undercover Crown', lights = {0, 1}},
  bk_dodge_charger_2019_police_v6_awd = {name = 'Charger V6 AWD', lights = {0}},
  bk_dodge_charger_2019_police_v8_awd = {name = 'Charger V8 AWD', lights = {0}},
  tiresarpi_r34_police = {name = 'R34 Highway Unit', lights = {0, 1, 2}},
  srp_toyota_supra_mkiv_interceptor = {name = 'Supra Interceptor', lights = {3}},
  drks_nissan_300zx_police = {name = 'Fairlady Z Unit', lights = {0, 1}},
  lexus_lx570 = {name = 'Rhino SUV', lights = {}, strobes = true},
  nissan_gtr_r32_tk_police = {name = 'GT-R Interceptor', lights = {0, 1}},
  -- With its SCPD skin (0.9.0): the skin's own config puts the light bar on extra A, as [EMISSIVE_...] sections with
  -- INPUT=EXTRA_A, which detectLightSwitches() does not read, and a siren of its own on B, left off for the mode's.
  spear_lamborghini_reventon = {name = 'SCPD Reventon', lights = {0}}
}

local UNIT_SPEED = {
  patrol = 22,
  interceptor = 55,
  rhino = 36
}

local UNIT_GRIP = {
  patrol = 1.36,
  interceptor = 1.46,
  rhino = 1.40
}

local UNIT_LEVEL = {
  patrol = 1.30,
  interceptor = 1.42,
  rhino = 1.34
}

-- Heat levels (0.7.0; by heat points since 0.9.0): the heat points at which each level begins, how many units it puts
-- on the player's tail (as far as the pool goes), and the level from which each kind is sent out. A level sends the
-- kind it has just allowed first, then the earlier ones; a kind not allowed yet stands in once the others have run
-- out. The Rhino only ever comes for its run (see pool.charge()). Roadblocks are set up from level `roadblocks` on.
-- Heat points (0.9.0, see pool.update() and pool.addHeat()): one a second of pursuit, cooldown not counted, so that
-- `points` are the times of 0.8.0 in s and a chase with nothing else in it climbs as before; `gain` adds more for
-- what the player does:
--   speed      every second above speedFrom km/h, `speed` points per 100 km/h over it, at most speedMax a second
--              (shown once speedShow points have built up)
--   hit        driving into a police car at hitClosing km/h or more: `hit`, and 1 more for each further 10 km/h, at
--              most hitMax (not a car ramming, PITing or charging at the player; see pool.hitHeat())
--   wall       a police car the player drove into meeting a wall within wallAfter s, at wallSpeed km/h or more
--   wreck      its engine broken within wreckAfter s of the player driving into it
--   roadblock  through a roadblock (not an ambush: the player does not see it)
--   rhino      the Rhino past the player within dodgeNear m without hitting it
--   flip       the chase turned round (see reverse.update())
local HEAT = {
  points = {0, 60, 150, 270, 420},
  gain = {speedFrom = 160, speed = 1.2, speedMax = 1.5, speedShow = 5, hitClosing = 15, hit = 4, hitMax = 12,
    wallAfter = 6, wallSpeed = 40, wall = 15, wreckAfter = 10, wreck = 25, roadblock = 20, rhino = 15, dodgeNear = 30,
    flip = 10},
  units = {3, 4, 5, 6, 8},
  kinds = {patrol = 1, interceptor = 2, rhino = 3},
  roadblocks = 2,
  -- Escalation (0.8.0): DRIVE settings by level, put in place as the level changes (see pool.applyHeat()). Level 1
  -- keeps 0.7.0's. Rams at once, how long a ram pushes after a hit and the wait before the next; the speed up to
  -- which a PIT is tried (0.5.1: a third of those from 100 km/h ended in the wall, a risk the top levels take); the
  -- push in a strike, when far behind and when chasing (m/s2); the Rhino's speed and the time between its runs; the
  -- time between roadblocks; the wait after the Rhino hits the player before the others ram or PIT again (none at
  -- the top level). `level` is added to each kind's AI level, `speed` (km/h) to its chase speed. `aheadUnits` (0.8.1)
  -- is the most units ahead of the player for one more to come from ahead (see pool.ahead()).
  tactics = {
    ramUnits = {2, 2, 2, 3, 3},
    ramPush = {0.7, 0.8, 0.9, 1.1, 1.4},
    ramCooldown = {1.5, 1.4, 1.2, 1.0, 0.8},
    pitMaxSpeed = {100, 110, 125, 145, 170},
    attackAccel = {4.5, 5.0, 5.5, 6.5, 7.5},
    boostAccel = {2.6, 3.0, 3.5, 4.2, 5.0},
    chaseAccel = {1.0, 1.15, 1.3, 1.6, 2.0},
    chargeSpeed = {120, 120, 120, 130, 140},
    chargeInterval = {30, 30, 30, 25, 20},
    deployInterval = {35, 35, 30, 26, 22},
    rhinoGrace = {2, 2, 2, 1, 0},
    level = {0, 0.02, 0.04, 0.07, 0.10},
    speed = {0, 5, 10, 18, 28},
    aheadUnits = {0, 0, 1, 1, 2}
  },
  -- The line under a level's banner.
  notes = {'', '更多警车加入追捕', '犀牛警车出动', '撞击和 PIT 更凶狠', '警方全力追捕'}
}

-- Spike strips ('spikes') are left out until the weapon system: their code (triggerSpikeStrip() and the formation in
-- controlOpponent()) stays for it.
local TACTICS = {'roadblock', 'box', 'pit', 'rhino'}

-- Options (CONFIG): the top level, how fast heat points build (the thresholds divided by the rate), the most units
-- out at once, and the tactics left out (the two-car roadblock goes with ROADBLOCKS); the banners follow.
HEAT.top = CONFIG.maxHeat
for i, points in ipairs(HEAT.points) do HEAT.points[i] = points / CONFIG.heatRate end
for i, units in ipairs(HEAT.units) do HEAT.units[i] = math.min(units, CONFIG.maxUnits) end
do
  local keep = {roadblock = CONFIG.roadblocks, box = CONFIG.box, pit = CONFIG.pit, rhino = CONFIG.rhino}
  for i = #TACTICS, 1, -1 do
    if not keep[TACTICS[i]] then table.remove(TACTICS, i) end
  end
  if not CONFIG.rhino then HEAT.notes[3] = '警车车速提升' end
  HEAT.notes[4] = CONFIG.ram and CONFIG.pit and HEAT.notes[4] or CONFIG.ram and '撞击更凶狠'
    or CONFIG.pit and 'PIT 更凶狠' or '警车车速提升'
end

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

local sim = ac.getSim()
local trackLength, closedTrack
local trackDirectionSign, trackDirectionResolved = 1, false
local directionProbe
local opponents = {}
local unitByIndex = {}
local state = 'waiting'
local status = '驶出维修区，沿赛道正向开到 35 km/h'
local capturedFor, clearFor, accumulator = 0, 0, 0
local elapsed, nextContactAt, contactFlashUntil = 0, 0, 0
local blocker, attacker
local currentTactic, tacticIndex, nextTacticAt = nil, 0, 5
local spikeGripUntil, equipmentClock = 0, 0
local notice = ''
local route = {offRoute = false, offFor = 0, onFor = 0, hits = 0, rams = 0, ramHits = 0, pitHits = 0, unstuck = 0,
  walls = 0, bumps = 0, trafficHits = 0, slides = 0, slowFor = 0, turns = 0, returns = 0, roadblocks = 0, dispatches = 0, recalls = 0,
  charges = 0, rhinoHits = 0, aheads = 0, aheadsReached = 0}
local trail = {points = {}, head = 0, count = 0, last = nil}
local hasTrackSpline
-- Changes of the chase direction, and the reverse copy of the AI line (see buildReverseSpline()).
local reverse = {wrongFor = 0, flippedAt = -100, flips = 0}
-- Roadblocks set up ahead of the player with units from the pool (see deploy.update()).
local deploy = {nextAt = 25, count = 0}
-- The police pool (0.7.0): every AI car taken as police; `opponents` are those out on the road (see pool.hide()).
local pool = {all = {}, heat = 1, nextDispatchAt = 0, nextChargeAt = 0, roadblockRank = {patrol = 1, interceptor = 2},
  heatPoints = 0, speedBank = 0, gains = {}, gainCounts = {}, playerVelocity = vec3()}
local pin = {endsAt = 0, slowFor = 0, force = vec3(), point = vec3(), wanted = 0, peak = 0,
  -- Roles in which a unit beside the player pins it (see pin.update()).
  roles = {block = true, roadblock = true, ['包夹前车'] = true, ['包夹后车'] = true, ['犀牛拦截'] = true}}
-- The police helicopter (0.11.0, see heli.update()).
local heli = {phase = 'off'}
-- Brakes a car at decel m/s2 against its own motion, fading out under 2 m/s so that it never pulls the car backwards.
function pin.brake(index, car, mass, decel, dt)
  local speed = car.speedMs
  if decel <= 0 or speed < 0.1 then return end
  local scale = -mass * decel * math.min(1, speed / 2) * dt * DRIVE.physicsRate / speed
  pin.force:set(car.velocity.x * scale, car.velocity.y * scale, car.velocity.z * scale)
  pin.point:set(car.position.x + car.up.x * 0.45, car.position.y + car.up.y * 0.45, car.position.z + car.up.z * 0.45)
  physics.addForce(index, pin.point, false, pin.force, false)
end

local function releaseSteering(entry)
  if not entry.steering then return end
  physics.overrideSteering(entry.index, RELEASE_STEERING)
  entry.steering = false
end

local function controlsFor(entry)
  if entry.controls == false then return nil end
  local ok, controls = pcall(ac.overrideCarControls, entry.index)
  if ok and controls then
    entry.controls = controls
    return controls
  end
  entry.controls = false
  ac.warn(string.format('[Pursuit] control override unavailable car=%d: %s', entry.index, tostring(controls)))
  return nil
end

-- Takes over steering, pedals and (optionally) the gear of an AI car for this frame.
-- Gears go in through physics.engageGear() only: a non-zero `requestedGearIndex` switches a car without an
-- H-shifter into shifter mode, drops it into neutral and keeps it there for as long as the override lives
-- (measured in game). `requestedGearIndex` therefore always stays 0.
local function applyDrive(entry, steer, gas, brake, gear)
  if gear and gear ~= 0 and entry.car and entry.car.gear ~= gear and elapsed >= (entry.gearSetAt or 0) then
    physics.engageGear(entry.index, gear)
    entry.gearSetAt = elapsed + 0.25
  end
  local controls = controlsFor(entry)
  entry.driven = true
  if not controls then
    physics.overrideSteering(entry.index, steer)
    entry.steering = true
    physics.setAITopSpeed(entry.index, gas > 0.05 and 1e9 or math.max(0, entry.car.speedKmh - 25))
    return
  end
  controls.combineAxis = false
  controls.steer = steer
  controls.gas = gas
  controls.brake = brake
  controls.handbrake = 0
  controls.clutch = 1
  controls.requestedGearIndex = 0
end

-- Tops up an AI car's throttle to at least `gas`: it keeps its own steering and brakes, and more throttle of its own.
local function assistThrottle(entry, gas)
  if entry.driven or entry.gearHold or (gas <= 0 and not entry.assisted) then return end
  local controls = controlsFor(entry)
  if not controls then return end
  controls.combineAxis, controls.steer, controls.gas = true, math.huge, gas
  if (gas > 0) ~= (entry.assisted or false) then
    entry.assisted = gas > 0
    ac.log(string.format('[Pursuit] throttle-assist car=%d on=%s speed=%.0f ai-gas=%.2f gap=%.0f', entry.index,
      tostring(entry.assisted), entry.car.speedKmh, entry.car.gas, entry.gap or 0))
  end
end

local function releaseControls(entry)
  if entry.driven or entry.assisted then
    local controls = entry.controls
    if controls then
      controls.combineAxis = true
      controls.steer = math.huge
      controls.gas, controls.brake, controls.handbrake, controls.clutch = 0, 0, 0, 1
      controls.requestedGearIndex = 0
    end
    entry.driven, entry.assisted = false, false
  end
  releaseSteering(entry)
end

local function releaseDrive(entry)
  entry.drive = nil
  releaseControls(entry)
end

-- Runs a target-car call (light switches, headlight flashes) on an AI car and always returns control to car 0.
local function withTargetCar(index, action)
  if not ac.setTargetCar(index) then return false end
  local ok, err = pcall(action)
  ac.setTargetCar(0)
  if not ok then ac.warn('[Pursuit] car switch failed: ' .. tostring(err)) end
  return ok
end

local function switchLights(entry, active)
  entry.lightsOn = active
  withTargetCar(entry.index, function ()
    for _, switch in ipairs(entry.lightSwitches) do
      ac.setExtraSwitch(switch, active)
    end
    -- Cars without a light bar run with headlights and hazards instead.
    if entry.strobes then
      ac.setHeadlights(active)
      ac.setTurningLights(active and ac.TurningLights.Hazards or ac.TurningLights.None)
    end
  end)
end

local function lightsMatch(entry, active)
  for _, switch in ipairs(entry.lightSwitches) do
    if ac.getCarExtraSwitchState(entry.index, switch) ~= active then return false end
  end
  if entry.strobes then
    local car = ac.getCar(entry.index)
    if car and car.hazardLights ~= active then return false end
  end
  return true
end

-- Silences an entry's sirens. They keep running at zero volume: `isPlaying()` already reports true for a file
-- event that was never started, so it cannot tell whether a siren still needs starting.
local function stopSirens(entry)
  for _, key in ipairs({'sirenWail', 'sirenYelp'}) do
    local event = entry[key]
    if event then event.volume = 0 end
  end
  entry.wailLevel, entry.yelpLevel = 0, 0
end

local function disposeEquipment(entry)
  for _, key in ipairs({'sirenWail', 'sirenYelp'}) do
    if entry[key] then entry[key]:dispose() end
    entry[key] = nil
  end
  if entry.strobeLights then
    for _, strobe in ipairs(entry.strobeLights) do strobe.light:dispose() end
    entry.strobeLights = nil
  end
end

local function resetTemporaryEffects()
  if physics.allowed() then
    physics.setGripDecrease(0, ac.Wheel.All, 0)
    for _, entry in ipairs(pool.all) do
      releaseDrive(entry)
      -- Back on the track's own AI line, and no longer parked in a roadblock.
      if entry.lineFile or (entry.lineSign and entry.lineSign < 0) then physics.setAISpline(entry.index, nil) end
      -- Out of the pool: drawn, solid, heard and free to drive again.
      if entry.reserve then
        ac.disableCar(entry.index, false)
        physics.disableCarCollisions(entry.index, false)
        physics.setAITopSpeed(entry.index, 1e9)
        physics.setAIStopCounter(entry.index, 0)
        physics.setAIThrottleLimit(entry.index, 1)
        pool.volume(entry.index, 1)
      end
    end
  end
  for _, entry in ipairs(pool.all) do
    disposeEquipment(entry)
  end
end

ac.onRelease(resetTemporaryEffects)

-- `sign` picks the direction along the AI line: 1 the line's own, -1 against it. By default the chase direction.
local function progressAt(progress, distance, sign)
  local result = progress + (sign or trackDirectionSign) * distance / trackLength
  if closedTrack then return result % 1 end
  if result < 0 or result > 1 then return nil end
  return result
end

local function signedGap(carProgress, playerProgress)
  local difference = carProgress - playerProgress
  if closedTrack then difference = (difference + 0.5) % 1 - 0.5 end
  return difference * trackLength * trackDirectionSign
end

local function trackDirection(progress, sign)
  sign = sign or trackDirectionSign
  local before = progressAt(progress, -3, sign) or (sign > 0 and 0 or 1)
  local after = progressAt(progress, 3, sign) or (sign > 0 and 1 or 0)
  return (ac.trackProgressToWorldCoordinate(after) - ac.trackProgressToWorldCoordinate(before)):normalize()
end

-- How far from the AI line a car may be placed or steered, keeping 1.35 m (plus `margin`) from the road edge.
local function roadLimit(width, margin)
  return math.max(0, math.min(width - 1.35 - (margin or 0), 5))
end

local function roadFrame(progress, direction)
  local center = ac.trackProgressToWorldCoordinate(progress)
  local across = vec3(-direction.z, 0, direction.x):normalize()
  local right = ac.trackCoordinateToWorld(vec3(1, 0, progress))
  if (right - center):dot(across) < 0 then across = -across end
  return center, across
end

local rayHit, rayNormal = vec3(), vec3()

local function groundAt(point)
  local depth = physics.raycastTrack(point + vec3(0, 1, 0), vec3(0, -1, 0), 2, rayHit, rayNormal)
  if depth >= 0 and rayNormal.y >= 0.55 then return rayHit + vec3(0, 0.18, 0) end
  return point + vec3(0, 0.18, 0)
end

-- ---------------------------------------------------------------------------------------------
local function stagePoint(playerProgress, distance, offset)
  local progress = progressAt(playerProgress, distance)
  if not progress then return nil end
  local sides = ac.getTrackAISplineSides(progress)
  local span = offset < 0 and sides.x or sides.y
  local lane = clamp(offset, -roadLimit(sides.x), roadLimit(sides.y))
  local lateral = span > 0 and lane / span or 0
  return groundAt(ac.trackCoordinateToWorld(vec3(lateral, 0.25, progress))), trackDirection(progress), lane, progress
end

local losFrom, losDirection = vec3(), vec3()

-- True when no track geometry (walls, bridges, ground on a crest) sits between the two cars.
local function lineOfSight(from, to)
  losFrom:set(from.x, from.y + 0.9, from.z)
  losDirection:set(to.x - from.x, to.y - from.y, to.z - from.z)
  local length = losDirection:length()
  if length < 4 then return true end
  losDirection:scale(1 / length)
  return physics.raycastTrack(losFrom, losDirection, length - 2.5) < 0
end

-- CSP 0.3.1 turns a car placed with physics.setAICarPosition() to face the opposite of the given direction
-- (measured: dot = -1.000 for four directions). Units are checked after placing and this flips if CSP changes.
local aiFacingSign = -1

local function gearForSpeed(car, speedKmh)
  local count = car and car.gearCount > 0 and car.gearCount or 6
  return clamp(math.ceil(speedKmh / 48), 1, count)
end

-- Puts a unit on the AI line that runs in `sign`'s direction: 1 the track's own line, -1 its reverse copy. AC's AI
-- drives a line one way only, so a unit that turned round needs the copy. The offsets the mode works out are measured
-- across the track's own line; a unit on the copy gets them mirrored.
-- The track's own line is loaded from its file too (reverse.mainPath), never restored with setAISpline(nil): a unit
-- reset that way and placed in the same frame (a turn where it stands) kept driving straight on and never steered
-- through the next bend, through every later placement as well (0.6.0 tests, Imola: four units off the road at the
-- chicane exit). Switching to a file and placing in the same frame works both ways.
local function setLine(entry, sign)
  local file = sign < 0 and reverse.path or reverse.mainPath
  if sign < 0 and not file then return false end
  if (entry.lineSign or 1) == sign and entry.lineFile == file then return true end
  local result = physics.setAISpline(entry.index, file, sign > 0 and file and reverse.mainHints or nil)
  entry.lineSign, entry.lineFile = sign, file
  physics.setAISplineAbsoluteOffset(entry.index, sign * (entry.offset or 0), false)
  ac.log(string.format('[Pursuit] line car=%d sign=%d result=%s', entry.index, sign, tostring(result)))
  return true
end

-- Places a unit and gives it a short launch run, driven by the mode, so it keeps its speed and gear. `sign` is the
-- direction along the AI line it drives off in (default: the chase direction).
local function launchUnit(entry, position, direction, progress, desiredSpeed, sign)
  sign = sign or trackDirectionSign
  local index = entry.index
  local ahead = progress and progressAt(progress, 30, sign)
  local speed = desiredSpeed
  if ahead then
    local turn = math.max(0.03, (direction - trackDirection(ahead, sign)):length())
    local cornerSpeed = math.sqrt(30 * (sim.rainWetness > 0.05 and 5.2 or 7.4) / turn) * 3.6
    speed = math.min(speed, math.max(45, cornerSpeed))
  end
  releaseDrive(entry)
  entry.parked = nil
  physics.setAIStopCounter(index, 0)
  physics.setAITimeToStart(index, 0)
  physics.setAITopSpeed(index, 1e9)
  setLine(entry, sign)
  physics.setAISplineAbsoluteOffset(index, (entry.lineSign or 1) * entry.offset, false)
  physics.setAICarPosition(index, position, direction * aiFacingSign)
  physics.setCarVelocity(index, direction * (speed / 3.6))
  entry.placed = {direction = vec3(direction.x, direction.y, direction.z), speed = speed, position = position:clone(),
    at = elapsed}
  local car = ac.getCar(index)
  physics.engageGear(index, gearForSpeed(car, speed))
  entry.car = car
  entry.braking = false
  entry.tryGearAt = elapsed + 0.5
  if progress then
    entry.drive = {mode = 'launch', startedAt = elapsed, speed = speed, untilAt = elapsed + 1.3, sign = sign}
  end
  return speed
end

-- Finds switches that blink (light bars, beacons, message boards) for police cars this mode does not list.
local function detectLightSwitches(index)
  local ok, config = pcall(ac.INIConfig.carConfig, index)
  if not ok or not config or not config.sections then return {} end
  local flashing, blocked = {}, {}
  local function mechanical(section)
    local file = (section.FILE and section.FILE[1] or ''):lower()
    return file:find('door') or file:find('mirror') or file:find('window') or file:find('hood')
      or file:find('trunk') or file:find('boot') or file:find('wing')
  end
  for name, section in pairs(config.sections) do
    local blink = section.BLINKING_PATTERN or section.BLINK_FREQENCY_HZ
    local animation = name:find('^ANIMATION') ~= nil
    local letter = name:match('^EMISSIVE_EXTRA_(%u)')
    if letter and blink then flashing[letter] = true end
    for key, value in pairs(section) do
      local bound = key:match('^BIND_TO_EXTRA_(%u)$')
      if bound and value[1] == '1' then
        if animation and mechanical(section) then
          blocked[bound] = true
        elseif blink then
          flashing[bound] = true
        end
      end
    end
    local input = animation and section.INPUT and section.INPUT[1] and section.INPUT[1]:match('^EXTRA_(%u)$')
    if input and mechanical(section) then blocked[input] = true end
  end
  local result = {}
  for letter in pairs(flashing) do
    if not blocked[letter] then result[#result + 1] = letter:byte() - 65 end
  end
  table.sort(result)
  return result
end

-- Peak engine power in kW from the car's data (data.acd included): the torque curve times the turbos' boost, as AC
-- applies it (torque × (1 + boost), the boost growing to its cap by REFERENCE_RPM). 0 when the data cannot be read.
local function enginePower(index)
  local ok, power = pcall(function ()
    local engine = ac.INIConfig.carData(index, 'engine.ini')
    local curve = ac.DataLUT11.carData(index, engine:get('HEADER', 'POWER_CURVE', 'power.lut'))
    local turbos = {}
    for turbo = 0, 3 do
      local section = 'TURBO_' .. turbo
      local cap, wastegate = engine:get(section, 'MAX_BOOST', 0), engine:get(section, 'WASTEGATE', 0)
      if cap > 0 then
        turbos[#turbos + 1] = {cap = wastegate > 0 and math.min(cap, wastegate) or cap,
          reference = engine:get(section, 'REFERENCE_RPM', 0), gamma = engine:get(section, 'GAMMA', 1)}
      end
    end
    local best = 0
    for point = 0, 400 do
      local rpm, torque = curve:getPointInput(point), curve:getPointOutput(point)
      if rpm ~= rpm or torque ~= torque then break end
      local boost = 0
      for _, item in ipairs(turbos) do
        boost = boost + item.cap * (item.reference > 0 and math.min(1, (rpm / item.reference) ^ item.gamma) or 1)
      end
      best = math.max(best, torque * (1 + boost) * rpm * math.pi / 30000)
    end
    return best
  end)
  return ok and power or 0
end

local function initialize()
  if sim.isOnlineRace or sim.isReplayActive then
    return false, '请从 Content Manager 启动单人 Pursuit'
  end
  if not physics.allowed() then
    return false, 'CSP 未给本场开启物理控制'
  end
  hasTrackSpline = ac.hasTrackSpline() and sim.trackLengthM >= 250

  for index = 1, sim.carsCount - 1 do
    local car = ac.getCar(index)
    if car and car.isAIControlled then
      local carID = ac.getCarID(index) or ''
      local profile = UNIT_PROFILES[carID]
      local switches = profile and profile.lights or detectLightSwitches(index)
      local entry = {
        index = index,
        car = car,
        carID = carID,
        weight = car.mass,
        powerKW = enginePower(index),
        unitName = profile and profile.name or ac.getCarName(index) or 'Police Unit',
        originalLevel = car.aiLevel,
        originalAggression = car.aiAggression,
        lightSwitches = switches,
        strobes = (profile and profile.strobes) or #switches == 0,
        sirenPitch = 0.97 + 0.012 * (#pool.all % 5),
        offset = 0,
        passSide = 0,
        role = 'chase'
      }
      pool.all[#pool.all + 1] = entry
      unitByIndex[index] = entry
      if #pool.all == MAX_UNITS then break end
    end
  end
  if #pool.all == 0 then
    return false, '本场没有 AI 车辆，请在启动前加入对手'
  end
  -- Duties from weight and power (0.7.0; before, each known model had its own, see UNIT_PROFILES): the heaviest car
  -- is the Rhino, which comes at the player head-on from far ahead (see pool.charge()); of the others the faster half
  -- by power to weight are interceptors, which PIT, the rest patrol cars. With fewer than three cars there is no Rhino.
  -- Names do not count: the C1 preset still calls its V8 Charger 'Charger Rhino', which is now a patrol car (worked
  -- out in a 0.7.0 test: R34 367 kW/1335 kg, Crown S210 349/1360 and Supra 301/1585 are the interceptors, the LX570 at
  -- 2660 kg the Rhino).
  local ranked, heaviest = {}, nil
  for _, entry in ipairs(pool.all) do
    ranked[#ranked + 1] = entry
    if not heaviest or entry.weight > heaviest.weight then heaviest = entry end
  end
  if #pool.all >= 3 and CONFIG.rhino then heaviest.kind = 'rhino' end
  table.sort(ranked, function (a, b)
    local first, second = a.powerKW / math.max(a.weight, 1), b.powerKW / math.max(b.weight, 1)
    if first ~= second then return first > second end
    return a.index < b.index
  end)
  local interceptors = math.floor((#ranked - (heaviest.kind == 'rhino' and 1 or 0)) / 2)
  for _, entry in ipairs(ranked) do
    if not entry.kind then
      entry.kind = interceptors > 0 and 'interceptor' or 'patrol'
      if entry.kind == 'interceptor' then interceptors = interceptors - 1 end
    end
    entry.canPIT = entry.kind == 'interceptor' and CONFIG.pit
  end
  -- Every unit waits in the pool until the chase sends it out. (As if long since: `elapsed` only runs during the chase,
  -- and a unit hidden within the last second is not sent out, see pool.waiting().)
  for _, entry in ipairs(pool.all) do
    pool.hide(entry)
    entry.hiddenAt = -10
  end

  trackLength = hasTrackSpline and sim.trackLengthM or 0
  if hasTrackSpline then
    local first = ac.trackProgressToWorldCoordinate(0.0001)
    local last = ac.trackProgressToWorldCoordinate(0.9999)
    closedTrack = first:distance(last) < 12 + trackLength * 0.0002
  else
    closedTrack = false
    ac.log('[Pursuit] no AI spline: pursuit will follow the player’s recorded route')
  end
  local unitSummary, lightSummary = {}, {}
  for _, entry in ipairs(pool.all) do
    unitSummary[#unitSummary + 1] = string.format('%s(%.0fkg %.0fkW)=%s', entry.kind, entry.weight, entry.powerKW,
      entry.carID)
    lightSummary[#lightSummary + 1] = string.format('%d:[%s]%s', entry.index,
      table.concat(entry.lightSwitches, ','), entry.strobes and '+strobe' or '')
  end
  ac.log(string.format('[Pursuit] ready: %d AI, spline=%s, %.0f m, closed=%s, units=%s',
    #pool.all, tostring(hasTrackSpline), trackLength, tostring(closedTrack), table.concat(unitSummary, '; ')))
  ac.log('[Pursuit] light switches ' .. table.concat(lightSummary, ' '))
  return true
end

-- The units of heat level 1 come out of the pool around the player; the rest wait (see pool.update()).
local function startPursuit(player, progress, lateral)
  local units = pool.waiting('chase')
  for order = #units, math.min(HEAT.units[1], #SPAWN_GAPS) + 1, -1 do units[order] = nil end
  local staging = {}
  for order = 1, #units do
    local distance = SPAWN_GAPS[order]
    local side = order % 4 < 2 and -1 or 1
    local offset = distance > 0 and lateral + side * 1.15 or side * 2.4
    local position, direction, lane, at = stagePoint(progress, distance, offset)
    if position then staging[order] = {position = position, direction = direction, lane = lane, progress = at} end
  end
  if not staging[1] or (#units > 1 and not staging[2]) then
    status = '继续沿赛道前进，等待足够的布车空间'
    return
  end

  for order, entry in ipairs(units) do
    local spawn = staging[order]
    -- A unit without room to be put down stays in the pool for later.
    if spawn then
      pool.show(entry)
      entry.offset = spawn.lane
      local speed = SPAWN_GAPS[order] > 0
        and math.max(50, player.speedKmh * 0.82)
        or math.max(42, player.speedKmh + pool.speedOf(entry))
      launchUnit(entry, spawn.position, spawn.direction, spawn.progress, speed)
      -- Light bars come on together, sirens start a moment apart so they never phase-lock.
      entry.sirenStartAt = elapsed + 0.15 + 0.3 * (order - 1)
    end
  end
  state = 'active'
  route.startedAt, route.endedAt = elapsed, nil
  status = '追击进行中'
  nextTacticAt = elapsed + 5
  pool.heat, pool.nextDispatchAt, pool.nextChargeAt = 1, elapsed + DRIVE.dispatchInterval, elapsed + 20
  pool.heatTime, pool.updatedAt, pool.due, pool.dueSince = 0, elapsed, nil, nil
  pool.heatPoints, pool.speedBank, pool.gains, pool.gainCounts = 0, 0, {}, {}
  pool.rhinoFirst, pool.aheadSince = nil, nil
  ac.log(string.format('[Pursuit] pursuit started units=%d pool=%d', #opponents, #pool.all))
end

local function sampleOpponent(entry, player, progress)
  entry.distance = nil
  local car = ac.getCar(entry.index)
  if not car or not car.isAIControlled or not car.isConnected or car.isRetired then
    if entry.drive then releaseDrive(entry) end
    return
  end

  entry.car = car
  entry.sampledVelocity = entry.sampledVelocity or vec3()
  entry.sampledVelocity:set(car.velocity)
  local placed = entry.placed
  -- Checked once the car stands where it was put: sampled in the frame of the placement, it still shows the old
  -- heading (a 0.6.0 test placed a unit from a script before the mode ran and flipped the convention by mistake).
  local arrived = placed and car.position:distance(placed.position) < 12
  if placed and (arrived or elapsed - placed.at > 1) then
    entry.placed = nil
    if arrived and car.look:dot(placed.direction) < -0.5 then
      aiFacingSign = -aiFacingSign
      physics.setAICarPosition(entry.index, car.position, placed.direction * aiFacingSign)
      physics.setCarVelocity(entry.index, placed.direction * (placed.speed / 3.6))
      ac.warn(string.format('[Pursuit] placed car %d faced backwards, facing convention now %d', entry.index, aiFacingSign))
    end
  end
  entry.distance = car.position:distance(player.position)
  entry.sameLevel = math.abs(car.position.y - player.position.y) < 3
  local coords = ac.worldCoordinateToTrack(car.position)
  entry.trackProgress = coords.z >= 0 and coords.z or nil
  entry.trackX = coords.x
  entry.splineValid = coords.z >= 0 and progress >= 0
  if entry.splineValid then
    entry.progress = coords.z
    entry.gap = signedGap(coords.z, progress)
    entry.onRoad = math.abs(coords.x) < 1.02 and math.abs(coords.y) < 3.5
      and not car.isInPit and not car.isInPitlane
    entry.sides = ac.getTrackAISplineSides(coords.z)
    local width = coords.x < 0 and entry.sides.x or entry.sides.y
    entry.lateral = coords.x * width
  else
    entry.progress = math.max(progress, 0)
    entry.gap = (car.position - player.position):dot(player.look)
    entry.onRoad = false
    entry.sides = entry.sides or vec2(5, 5)
    entry.lateral = 0
  end
  if entry.blocks and entry.gap <= -BLOCK_ENTER_GAP then
    entry.reblockPending = true
  end
  -- In the pit lane while the player is not: AC sent the car there (a 0.6.0 test: a unit standing still for 14 s in
  -- front of a stopped player was put in its pit box). It goes back to the pool once far enough (see pool.check()).
  -- (Not in the first seconds out of the pool, which waits in the pit boxes.)
  local pitted = car.isInPitlane and not player.isInPitlane and not route.offRoute and elapsed >= (entry.pitGrace or 0)
  if pitted and not entry.pitted then
    entry.needsRecovery = true
    ac.log(string.format('[Pursuit] pitlane car=%d gap=%.0f lap=%d', entry.index, entry.gap or 0, car.lapCount))
  end
  entry.pitted = pitted
end

-- ---------------------------------------------------------------------------------------------
-- Player trail: breadcrumbs of where the player actually drove, used where the AI line does not go.

local function trailPoint(id)
  if id < trail.head - trail.count + 1 or id > trail.head then return nil end
  return trail.points[(id - 1) % DRIVE.trailPoints + 1]
end

local function recordTrail(player, onRoute)
  local position = player.position
  local last = trail.last
  if last then
    local moved = position:distance(last)
    if moved > 90 then trail.count = 0 end
    if trail.count > 0 and moved < DRIVE.trailSpacing then return end
  else
    last = vec3()
    trail.last = last
  end
  trail.head = trail.head + 1
  trail.count = math.min(trail.count + 1, DRIVE.trailPoints)
  local slot = (trail.head - 1) % DRIVE.trailPoints + 1
  local point = trail.points[slot]
  if not point then
    point = {pos = vec3(), dir = vec3()}
    trail.points[slot] = point
  end
  point.pos:set(position.x, position.y, position.z)
  if player.speedMs > 2 then
    local velocity = player.velocity
    point.dir:set(velocity.x / player.speedMs, velocity.y / player.speedMs, velocity.z / player.speedMs)
  else
    local look = player.look
    point.dir:set(look.x, look.y, look.z)
  end
  point.speed, point.onRoute = player.speedKmh, onRoute
  last:set(position.x, position.y, position.z)
end

local function nearestTrail(position, hint)
  if trail.count == 0 then return nil end
  local first = trail.head - trail.count + 1
  local from, to = first, trail.head
  if hint and hint >= first and hint <= trail.head then
    from, to = math.max(first, hint - 8), math.min(trail.head, hint + 60)
  end
  local best, bestDistance
  for id = from, to do
    local distance = trail.points[(id - 1) % DRIVE.trailPoints + 1].pos:distanceSquared(position)
    if not best or distance < bestDistance then best, bestDistance = id, distance end
  end
  return best, math.sqrt(bestDistance)
end

local BEND_SAMPLES = {30, 60, 90}

-- Sharpest curvature (radians per metre) of the AI line over the next 90 m from `progress`.
local function bendAhead(progress)
  local here = trackDirection(progress)
  local sharpest = 0
  for _, distance in ipairs(BEND_SAMPLES) do
    local at = progressAt(progress, distance)
    if not at then break end
    sharpest = math.max(sharpest, math.acos(clamp(here:dot(trackDirection(at)), -1, 1)) / distance)
  end
  return sharpest
end

local function updateRoute(player, progress, dt)
  local coords = ac.worldCoordinateToTrack(player.position)
  local onRoute = progress >= 0 and coords.z >= 0 and math.abs(coords.x) <= 1.12 and math.abs(coords.y) < 4
    and not player.isInPitlane and not route.forceOff
  route.player = coords
  route.bend = onRoute and bendAhead(coords.z) or 0
  if onRoute then
    route.onFor, route.offFor = route.onFor + dt, 0
  else
    route.offFor, route.onFor = route.offFor + dt, 0
  end
  if not route.offRoute and route.offFor >= DRIVE.offRouteEnter then
    route.offRoute, route.offSince = true, elapsed
    status = '目标驶离 AI 路线 · 警车沿目标轨迹追踪'
    ac.log(string.format('[Pursuit] off-route x=%.2f y=%.1f', coords.x, coords.y))
  elseif route.offRoute and route.onFor >= DRIVE.offRouteExit then
    route.offRoute = false
    status = '追击进行中'
    ac.log('[Pursuit] back-on-route')
  end
  recordTrail(player, onRoute)
end

-- The first seconds after the player leaves the AI line may be a crash, the player knocked off the road by a ram or
-- a PIT, rather than a way of its own. Meanwhile no one attacks or takes the player's path, and units close behind
-- keep to the player's speed. (0.5.1 tests: three cars that followed such a path at 95-146 km/h hit the wall within 1.5 s.)
local function justLeftRoute()
  return route.offRoute and elapsed - (route.offSince or 0) < DRIVE.offRouteSettle
end

-- ---------------------------------------------------------------------------------------------
-- Steering and pedals for cars the mode drives itself.

local function vehicleGeometry(entry)
  if entry.maxWheel then return end
  local car = entry.car
  local ratio, wheelbase = 14, 2.6
  local okCar, carData = pcall(ac.INIConfig.carData, entry.index, 'car.ini')
  if okCar and carData then ratio = carData:get('CONTROLS', 'STEER_RATIO', 14) end
  local okSuspension, suspensions = pcall(ac.INIConfig.carData, entry.index, 'suspensions.ini')
  if okSuspension and suspensions then wheelbase = suspensions:get('BASIC', 'WHEELBASE', 2.6) end
  local lock = (car.steerLock and car.steerLock > 0) and car.steerLock or 450
  entry.maxWheel = clamp(math.rad(lock / math.max(ratio, 6)), 0.3, 0.8)
  entry.wheelbase = clamp(wheelbase, 2, 3.6)
  entry.mass = car.mass > 0 and car.mass or 1500
  entry.halfLength = car.aabbSize.z > 1 and car.aabbSize.z * 0.5 or 2.3
  ac.log(string.format('[Pursuit] geometry car=%d wheel=%.1f deg base=%.2f mass=%.0f limiter=%.0f gears=%d hshifter=%s autoclutch=%s',
    entry.index, math.deg(entry.maxWheel), entry.wheelbase, entry.mass, car.rpmLimiter or -1, car.gearCount or -1,
    tostring(car.hShifter), tostring(car.autoClutch)))
end

-- Pure pursuit towards a world point; `gripScale` above 1 lets attackers turn harder than a racing line would.
local function steeringTo(entry, target, gripScale)
  local car = entry.car
  local offset = target - car.position
  local right = -offset:dot(car.side)
  local forward = offset:dot(car.look)
  local delta
  if forward < 1 then
    delta = (right >= 0 and 1 or -1) * entry.maxWheel
  else
    delta = math.atan(2 * right * entry.wheelbase / math.max(right * right + forward * forward, 16))
  end
  local speed = car.speedMs
  if speed > 6 then
    local grip = (sim.rainWetness > 0.05 and 6.5 or 9) * (gripScale or 1)
    local limit = math.atan(entry.wheelbase * grip / (speed * speed)) * 2.2 + 0.012
    delta = clamp(delta, -limit, limit)
  end
  return clamp(delta / entry.maxWheel, -1, 1)
end

local function headingError(car, heading)
  return math.atan2(-heading:dot(car.side), heading:dot(car.look))
end

local function pedalsFor(car, targetKmh, eager)
  -- With a stop target, the normal low-error throttle would roll a driven unit back into the
  -- traffic car that made it stop.
  if targetKmh <= 2 and car.speedKmh < 4 then return 0, 0.2 end
  local difference = targetKmh - car.speedKmh
  if difference > 2 then
    local gas = clamp(0.45 + difference * 0.05, 0, 1)
    if car.speedKmh < 25 and not eager then gas = math.min(gas, 0.7) end
    return gas, 0
  elseif difference < -5 then
    return 0, clamp(-difference * 0.03, 0.1, 0.85)
  end
  return 0.22, 0
end

-- AC will not put a gear in while the engine spins far from the matching rpm, so a car left in neutral with the
-- throttle open (after a teleport, a reverse or a spin) stays there for good. Until the wanted gear is in, this
-- closes the throttle and presses the clutch, for driven cars and AI-driven ones alike.
local function holdForGear(entry, dt)
  local car, drive = entry.car, entry.drive
  local wanted
  if drive and (drive.mode == 'unstuck' or drive.mode == 'turn') then
    wanted = drive.phase == 'reverse' and -1 or 1
  else
    wanted = gearForSpeed(car, car.speedKmh)
  end
  local inGear = car.gear ~= 0 and (car.gear > 0) == (wanted > 0)
  if inGear or (car.speedKmh < 3 and not drive) then
    entry.neutralFor = 0
    if entry.gearHold then
      entry.gearHold = false
      local controls = entry.controls
      if controls and not entry.driven then
        controls.combineAxis, controls.steer = true, math.huge
        controls.gas, controls.brake, controls.handbrake, controls.clutch = 0, 0, 0, 1
      end
      ac.log(string.format('[Pursuit] gear-in car=%d gear=%d speed=%.0f', entry.index, car.gear, car.speedKmh))
    end
    return
  end
  entry.neutralFor = (entry.neutralFor or 0) + dt
  if entry.neutralFor < 0.25 then return end
  local controls = controlsFor(entry)
  if controls then
    controls.combineAxis = false
    if not entry.driven then controls.steer, controls.brake, controls.handbrake = math.huge, 0, 0 end
    controls.gas, controls.clutch = 0, 0
  end
  if not entry.gearHold then
    entry.gearHold = true
    ac.log(string.format('[Pursuit] gear-hold car=%d gear=%d wanted=%d rpm=%.0f speed=%.0f',
      entry.index, car.gear, wanted, car.rpm, car.speedKmh))
  end
  if elapsed >= (entry.gearFixAt or 0) then
    physics.engageGear(entry.index, wanted)
    entry.gearFixAt = elapsed + 0.25
  end
end

-- The AI normally shifts by itself. This only steps in if a driven car sits on the limiter or lugs.
local function gearAssist(entry, dt)
  local car, controls = entry.car, entry.controls
  if car.gear < 1 or not controls or elapsed < (entry.shiftAt or 0) then return end
  local limiter = car.rpmLimiter > 0 and car.rpmLimiter or 7000
  -- High revs at low road speed are wheelspin or a slide, not a reason to change up.
  local gripping = car.velocity:dot(car.look) > car.speedMs * 0.95 and car.speedKmh > 22 * car.gear
  if car.gear < car.gearCount and car.rpm > limiter * 0.965 and gripping then
    entry.highRpmFor = (entry.highRpmFor or 0) + dt
  else
    entry.highRpmFor = 0
  end
  if car.gear > 1 and car.rpm < limiter * 0.33 then
    entry.lowRpmFor = (entry.lowRpmFor or 0) + dt
  else
    entry.lowRpmFor = 0
  end
  if entry.highRpmFor > 0.3 then
    controls.gearUp, entry.highRpmFor, entry.shiftAt = true, 0, elapsed + 0.4
  elseif entry.lowRpmFor > 0.35 then
    controls.gearDown, entry.lowRpmFor, entry.shiftAt = true, 0, elapsed + 0.3
  end
end

local boostForce, boostPoint = vec3(), vec3()

-- One addForce() call lasts one physics step (measured), so a steady acceleration needs m * a * dt * 333.
-- A negative acceleration pushes backwards.
local function pushUnit(entry, acceleration, dt)
  local car = entry.car
  entry.pushNow = acceleration
  boostForce:set(car.look.x, car.look.y, car.look.z)
  boostForce:scale(entry.mass * acceleration * dt * DRIVE.physicsRate)
  boostPoint:set(car.position.x + car.up.x * 0.45, car.position.y + car.up.y * 0.45, car.position.z + car.up.z * 0.45)
  physics.addForce(entry.index, boostPoint, false, boostForce, false)
end

local function blockedTowards(entry, direction)
  local car = entry.car
  local origin = car.position + car.up * 0.5 + car.look * (direction * (entry.halfLength or 2.3))
  return physics.raycastTrack(origin, car.look * direction, 2.2) >= 0
end

local function beginDrive(entry, mode, drive)
  vehicleGeometry(entry)
  drive.mode, drive.startedAt = mode, elapsed
  entry.drive = drive
  return drive
end

-- ---------------------------------------------------------------------------------------------
-- Ramming, PIT, trail following and getting unstuck.

-- The unit's place on the player's recorded path (it only moves forward) and a point `lookahead` metres further on.
local function trailAim(entry, hint, lookahead)
  local car = entry.car
  local id = hint
  if not (id and trailPoint(id)) then id = nearestTrail(car.position) end
  if not id then return nil end
  local nearest = nearestTrail(car.position, id)
  if nearest and nearest > id then id = nearest end
  local point = trailPoint(id)
  while id < trail.head do
    local offset = point.pos - car.position
    if offset:dot(car.look) > 2 or offset:lengthSquared() > 400 then break end
    id = id + 1
    point = trailPoint(id)
  end
  local travelled, current, aimPoint = 0, id, point
  while current < trail.head and travelled < lookahead do
    local nextPoint = trailPoint(current + 1)
    travelled = travelled + nextPoint.pos:distance(aimPoint.pos)
    current, aimPoint = current + 1, nextPoint
  end
  return aimPoint.pos, id
end

-- Fastest speed from which the unit can still slow down to the player's own speed (plus `margin`) further along.
local function trailSpeedLimit(car, id, margin)
  local decel = sim.rainWetness > 0.05 and 5.5 or 7.5
  local limit = 400
  local travelled, current, scan = 0, id, trailPoint(id)
  local lateral = sim.rainWetness > 0.05 and 5.5 or DRIVE.trailLateral
  local horizon = 20 + car.speedMs * car.speedMs / (2 * decel)
  while current < trail.head and travelled < horizon do
    local nextPoint = trailPoint(current + 1)
    travelled = travelled + nextPoint.pos:distance(scan.pos)
    local allowed = (nextPoint.speed + margin) / 3.6
    -- No faster through a bend than its curvature allows, whatever speed the player took it at.
    local farPoint = trailPoint(math.min(current + 4, trail.head))
    local span = farPoint.pos:distance(nextPoint.pos)
    if span > 6 then
      local turn = math.acos(clamp(nextPoint.dir:dot(farPoint.dir), -1, 1))
      if turn > 0.02 then allowed = math.min(allowed, math.sqrt(lateral * span / turn)) end
    end
    limit = math.min(limit, math.sqrt(allowed * allowed + 2 * decel * travelled) * 3.6)
    current, scan = current + 1, nextPoint
  end
  return limit
end

local lineSample = vec3()

-- True if the straight line between two points stays within the AI line's road edges.
local function roadBetween(from, to)
  for step = 1, 2 do
    local k = step / 3
    lineSample:set(from.x + (to.x - from.x) * k, from.y + (to.y - from.y) * k, from.z + (to.z - from.z) * k)
    if math.abs(ac.worldCoordinateToTrack(lineSample).x) > 1.05 then return false end
  end
  return true
end

-- Where the player will be `ahead` metres further along the AI line, as far across the road as now but clear of
-- the edges. 0.5.0 extrapolated in a straight line instead, which on a bend put the aim point off the road.
local function roadAhead(coords, ahead)
  local progress = progressAt(coords.z, ahead)
  if not progress then return nil end
  local sides = ac.getTrackAISplineSides(progress)
  local lane = clamp(coords.x * (coords.x < 0 and sides.x or sides.y), -roadLimit(sides.x), roadLimit(sides.y))
  local span = lane < 0 and sides.x or sides.y
  return ac.trackCoordinateToWorld(vec3(span > 0 and lane / span or 0, 0.25, progress))
end

-- True when the road ahead of the player bends too sharply for this unit to attack at its speed: the AI takes
-- bends far better than the mode's own steering does.
local function bendTooSharp(car)
  return not route.offRoute and car.speedMs * car.speedMs * (route.bend or 0) > DRIVE.attackLateral
end

-- True when another police car is in front of `entry` (direction 1) or behind it (-1), its centre less than `reach` m
-- away along the car and overlapping it across.
local function colleagueWithin(entry, direction, reach)
  local car = entry.car
  for _, other in ipairs(opponents) do
    local otherCar = other ~= entry and other.distance and other.car
    if otherCar then
      local relative = otherCar.position - car.position
      local along = relative:dot(car.look) * direction
      if along > 0 and along < reach and math.abs(relative:dot(car.side)) < 2.6 then return true end
    end
  end
  return false
end

-- True when another police car sits between `entry` and the player: attacking through it caused the
-- police-on-police crashes of 0.5.0.
local function colleagueInPath(entry, player)
  return colleagueWithin(entry, 1, (player.position - entry.car.position):dot(entry.car.look) + 2)
end

local function driveRam(entry, player)
  local car, drive = entry.car, entry.drive
  if drive.phase == 'approach' then
    -- The AI drives the approach (see controlOpponent).
    releaseControls(entry)
    return
  end
  local offset = player.position - car.position
  local distance = math.max(offset:length(), 0.1)
  local closing = (car.velocity - player.velocity):dot(offset) / distance
  local lead = clamp(distance / math.max(closing, 3), 0, 0.9)
  local playerRight = -player.side
  local side = (car.position - player.position):dot(playerRight) >= 0 and 1 or -1
  local coords = route.player
  local aim = not route.offRoute and coords and coords.z >= 0 and roadAhead(coords, player.speedMs * lead - 1.5)
  if aim then
    aim:addScaled(playerRight, side * 0.45)
  else
    aim = player.position + player.velocity * lead - player.look * 1.5 + playerRight * (side * 0.45)
  end
  -- Further out the rammer drives the player's own path, unless the straight line to them stays on the road.
  local pathPoint, pathId = trailAim(entry, drive.trailId, clamp(5 + car.speedMs * 0.55, 7, 30))
  drive.trailId = pathId or drive.trailId
  if pathPoint and distance > 14 and not roadBetween(car.position, aim) then aim = pathPoint end
  local steer = steeringTo(entry, aim, 1.35)
  -- Close in quickly from range, but arrive at a shove (about 15-30 km/h faster), not a missile strike.
  local desired = player.speedKmh + (drive.phase == 'strike' and clamp(10 + distance * 1.5, 18, 35)
    or clamp((distance - 5) * 1.2, 10, 45))
  if pathId and distance > 14 then desired = math.min(desired, trailSpeedLimit(car, pathId, 22)) end
  if elapsed < (drive.pushUntil or 0) then desired = player.speedKmh + 25 end
  local gas, brake = pedalsFor(car, desired, true)
  if distance < 14 and closing > DRIVE.ramClosing then gas, brake = 0, 0.3 end
  applyDrive(entry, steer, gas, brake, 0)
end

local function drivePit(entry, player)
  local car, drive = entry.car, entry.drive
  local playerRight = -player.side
  local relative = car.position - player.position
  local along, lateral = relative:dot(player.look), relative:dot(playerRight)
  local targetAlong = -(1.0 + (entry.halfLength or 2.3))
  if drive.phase == 'align' then
    local lineUp = player.position + player.velocity * 0.2 + player.look * (targetAlong + 8)
      + playerRight * (drive.side * 2.0)
    local steer = steeringTo(entry, lineUp, 1.3)
    local desired = player.speedKmh + clamp((targetAlong - along) * 3.2, -12, 32)
    local gas, brake = pedalsFor(car, desired, true)
    applyDrive(entry, steer, gas, brake, 0)
    if math.abs(along - targetAlong) < 1.1 and math.abs(lateral) > 1.0 and math.abs(lateral) < 3.2 then
      drive.phase, drive.hookUntil = 'hook', elapsed + DRIVE.pitHook
      ac.log(string.format('[Pursuit] pit-hook car=%d along=%.1f side=%.1f', entry.index, along, lateral))
    end
  else
    local hookPoint = player.position - player.look * 0.6 - playerRight * (drive.side * 1.0)
    local steer = clamp(steeringTo(entry, hookPoint, 1.8), -0.6, 0.6)
    applyDrive(entry, steer, 1, 0, 0)
    if elapsed > drive.hookUntil then drive.phase = 'align' end
  end
end

local function trailCarAhead(entry)
  local car, drive = entry.car, entry.drive
  local closest, gap
  for _, other in ipairs(opponents) do
    if other ~= entry and other.car and other.distance and other.drive and other.drive.mode == 'trail' then
      -- Compare positions on the recorded path. Body-space projection is misleading in bends
      -- when two followers are on the same road but their headings differ.
      local relative = other.car.position - car.position
      local along = (other.drive.id or 0) - (drive.id or 0)
      local metres = relative:length()
      if along > 0 and along < 18 and math.abs(relative.y) < 3.2 and metres < 72
          and (not gap or metres < gap) then
        closest, gap = other, metres
      end
    end
  end
  return closest, gap
end

local function driveTrail(entry, player, dt)
  local car, drive = entry.car, entry.drive
  local target, id = trailAim(entry, drive.id, clamp(5 + car.speedMs * 0.55, 7, 30))
  if not target then
    releaseDrive(entry)
    return
  end
  drive.id, entry.trailId = id, id

  local toPlayer = car.position:distance(player.position)
  if hasTrackSpline and (trail.head - id <= 3
      or (toPlayer < 22 and entry.sameLevel and lineOfSight(car.position, player.position))) then
    target = player.position + player.velocity * 0.4
  end
  local rawSteer = steeringTo(entry, target, 1)
  local rate = car.speedMs < 8 and 8 or 4.5
  local turnStep = rate * clamp(dt or 0.02, 0.005, 0.05)
  local steer = not hasTrackSpline and drive.steer and clamp(rawSteer, drive.steer - turnStep, drive.steer + turnStep) or rawSteer
  drive.steer = steer

  -- Speed: follow the player's own speed on the same stretch, plus a margin, braking early enough for it.
  local margin = hasTrackSpline and (14 + clamp((toPlayer - 40) * 0.12, 0, 26))
    or (18 + clamp((toPlayer - 45) * 0.08, 0, 18))
  local desired = math.min(trailSpeedLimit(car, id, margin),
    player.speedKmh + (hasTrackSpline and 45 or 22 + clamp((toPlayer - 40) * 0.1, 0, 24)))
  if toPlayer < 45 then desired = math.min(desired, player.speedKmh + clamp(toPlayer * 0.9, 8, 38)) end
  if player.speedKmh < 18 and toPlayer < 30 then desired = clamp((toPlayer - 9) * 1.4, 0, 22) end
  local closeAhead, hardBrakeFor = false, nil
  if not hasTrackSpline then
    -- A speed surplus all the way to the bumper kept the leader pushing the player indefinitely.
    -- Match the player's speed near the desired gap, easing back when the gap shrinks.
    if toPlayer < 45 and car.look:dot(player.look) > 0.45 and (player.position - car.position):dot(car.look) > 0 then
      local spacing = (entry.halfLength or 2.3) + math.max(2, player.aabbSize.z * 0.5)
        + (CONFIG.ram and 2.5 or 5) + math.min(player.speedMs * 0.2, 8)
      local approach = clamp((toPlayer - spacing) * 1.55, -24, 26)
      desired = math.min(desired, math.max(0, player.speedKmh + approach))
      if toPlayer < spacing - 1 and car.speedKmh >= player.speedKmh then
        closeAhead, hardBrakeFor = true, desired
      end
    end
    -- There is no AI-line coordinate to make policeAhead() useful on an ordinary street. Follow
    -- the next police car in world space, and use track raycasts to brake before a wall or barrier.
    local front, gap = trailCarAhead(entry)
    if front and gap then
      local keep = (entry.halfLength or 2.3) + (front.halfLength or 2.3) + 4
      local room = math.max(gap - keep, 0)
      desired = math.min(desired, front.car.speedKmh + math.sqrt(10 * room) * 3.6)
      if room < 4 then
        closeAhead = true
        if car.speedKmh > front.car.speedKmh + 0.5 then hardBrakeFor = front.car.speedKmh end
      end
    end
    local reach = clamp(7 + car.speedMs * 0.45, 8, 16)
    local origin = car.position + car.up * 0.55 + car.look * ((entry.halfLength or 2.3) + 0.25)
    -- The ray crosses the road surface on crests and when cars are pitched uphill. Only treat
    -- near-vertical track geometry as an obstacle, so the road under the bumper cannot stop a unit.
    local hit = physics.raycastTrack(origin, car.look, reach, rayHit, rayNormal)
    if hit and hit >= 0 and math.abs(rayNormal.y) < 0.45 then
      local decel = sim.rainWetness > 0.05 and 5.5 or 7.5
      local safe = math.sqrt(2 * decel * math.max(hit - 1.8, 0)) * 3.6
      desired = math.min(desired, safe)
    end
  end
  local gas, brake = pedalsFor(car, desired, false)
  if closeAhead then gas = 0 end
  if hardBrakeFor and car.speedKmh > hardBrakeFor + 0.5 then
    brake = math.max(brake, clamp(0.18 + (car.speedKmh - hardBrakeFor) * 0.035, 0.18, 0.65))
  end
  applyDrive(entry, steer, gas, brake, 0)
end

local function driveLaunch(entry)
  local car, drive = entry.car, entry.drive
  vehicleGeometry(entry)
  local coords = ac.worldCoordinateToTrack(car.position)
  local ahead = coords.z >= 0 and progressAt(coords.z, clamp(8 + car.speedMs * 0.6, 10, 40), drive.sign)
  if not ahead or elapsed >= drive.untilAt then
    releaseDrive(entry)
    return
  end
  local sides = ac.getTrackAISplineSides(ahead)
  local offset = entry.offset or 0
  local width = offset < 0 and sides.x or sides.y
  local target = ac.trackCoordinateToWorld(vec3(width > 0 and offset / width or 0, 0, ahead))
  -- After a turn the AI takes over at once when another police car is just ahead (in a 0.6.0 test this launch ran a
  -- unit into the one that had turned in front of it at 32 km/h).
  if drive.clearAhead and colleagueWithin(entry, 1, (entry.halfLength or 2.3) * 2 + 3 + car.speedMs) then
    releaseDrive(entry)
    return
  end
  local targetSpeed = drive.speed
  local gas, brake = pedalsFor(car, targetSpeed, true)
  if targetSpeed < 2 then gas, brake = 0, 0.6 end
  applyDrive(entry, steeringTo(entry, target, 1), gas, brake, 0)
end

local function beginUnstuck(entry, heading, reason)
  local car = entry.car
  vehicleGeometry(entry)
  local error = headingError(car, heading)
  local phase = (math.abs(error) < 0.5 and not blockedTowards(entry, 1)) and 'forward' or 'reverse'
  entry.unstuckCycles = (entry.unstuckCycles or 0) + 1
  route.unstuck = route.unstuck + 1
  beginDrive(entry, 'unstuck', {
    heading = vec3(heading.x, heading.y, heading.z),
    phase = phase,
    phaseStarted = elapsed,
    phaseEnds = elapsed + (phase == 'reverse' and 1.7 or 1.5)
  })
  ac.log(string.format('[Pursuit] unstuck-start car=%d reason=%s error=%.0f phase=%s cycle=%d speed=%.0f',
    entry.index, reason, math.deg(error), phase, entry.unstuckCycles, car.speedKmh))
end

local function finishUnstuck(entry, error)
  local drive = entry.drive
  local car = entry.car
  local success = math.abs(error) < 0.6 and car.speedKmh > 6
  releaseDrive(entry)
  entry.stuckFor = 0
  if success then
    ac.log(string.format('[Pursuit] unstuck-end car=%d error=%.0f speed=%.0f', entry.index, math.deg(error), car.speedKmh))
    entry.unstuckCycles = 0
  elseif (entry.unstuckCycles or 0) >= DRIVE.stuckCycles then
    ac.log(string.format('[Pursuit] unstuck-failed car=%d error=%.0f', entry.index, math.deg(error)))
    entry.needsRecovery = true
    entry.unstuckCycles = 0
  else
    beginUnstuck(entry, drive.heading, 'retry')
  end
end

local function driveUnstuck(entry, dt)
  local car, drive = entry.car, entry.drive
  local error = headingError(car, drive.heading)
  local phaseTime = elapsed - drive.phaseStarted
  if drive.phase == 'reverse' then
    -- Reversing with opposite lock swings the nose towards the wanted heading.
    applyDrive(entry, error > 0 and -1 or 1, 0.62, 0, -1)
    -- These cars pull away on a gentle auto-clutch; a push gets them moving before the next car arrives. Not into
    -- another police car: two units stuck together kept ramming each other (C1, 0.5.1 tests).
    local reach = (entry.halfLength or 2.3) * 2 + 1.5
    local colleague = colleagueWithin(entry, -1, reach)
    if car.gear == -1 and car.speedKmh < 14 and not colleague then pushUnit(entry, -2.2, dt) end
    local stalled = phaseTime > 0.8 and car.speedKmh < 1.2
    if math.abs(error) < 0.4 or elapsed >= drive.phaseEnds or stalled
        or (phaseTime > 0.3 and (colleague or blockedTowards(entry, -1))) then
      drive.phase, drive.phaseStarted, drive.phaseEnds = 'settle', elapsed, elapsed + 0.35
    end
  elseif drive.phase == 'settle' then
    applyDrive(entry, 0, 0, 1, 1)
    if elapsed >= drive.phaseEnds then
      drive.phase, drive.phaseStarted, drive.phaseEnds = 'forward', elapsed, elapsed + 1.6
    end
  else
    applyDrive(entry, clamp(error * 1.8, -1, 1), car.speedKmh < 25 and 0.75 or 0.5, 0, car.gear < 1 and 1 or 0)
    if car.gear >= 1 and car.speedKmh < 28 and not colleagueWithin(entry, 1, (entry.halfLength or 2.3) * 2 + 3) then
      pushUnit(entry, 2.8, dt)
    end
    if elapsed >= drive.phaseEnds or (math.abs(error) < 0.3 and car.speedKmh > 18) then
      finishUnstuck(entry, error)
    end
  end
end

local function desiredHeading(entry, player)
  local drive = entry.drive
  if drive and drive.mode == 'trail' then
    local point = trailPoint(math.min(drive.id + 2, trail.head))
    if point then return point.dir end
  end
  -- Along the AI line the way the unit should drive: a unit coming back for the player drives against the chase.
  if entry.trackProgress and math.abs(entry.trackX) < 2.5 then
    return trackDirection(entry.trackProgress, trackDirectionSign * (entry.heading or 1))
  end
  -- Far from the AI line: face the player.
  local toPlayer = player.position - entry.car.position
  toPlayer.y = 0
  return toPlayer:normalize()
end

local function updateStuck(entry, player, dt)
  local car, drive = entry.car, entry.drive
  if (drive and drive.mode ~= 'trail') or entry.parked then
    entry.stuckFor = 0
    return
  end
  local heading = desiredHeading(entry, player)
  local align = car.look:dot(heading)
  -- Standing behind another police car in its lane is waiting too: taken for stuck, a unit kept back from the one
  -- ahead (see policeAhead()) was driven into it by the push forward (0.6.0 test, 23 km/h). So is a unit waiting to
  -- come back (see returningAhead()).
  local waiting = entry.holding or entry.returnWait or (player.speedKmh < 20 and entry.distance < 45)
    or (entry.policeAhead and entry.policeAhead < 15)
  local slow = car.speedKmh < DRIVE.stuckSpeed
  local wrongWay = align < -0.2 and car.speedKmh < 40
  local sideways = align < 0.55 and car.speedKmh < 15
  if (slow or wrongWay or sideways) and not waiting then
    entry.stuckFor = (entry.stuckFor or 0) + dt
  else
    entry.stuckFor = 0
    if car.speedKmh > 25 and align > 0.8 then entry.unstuckCycles = 0 end
  end
  local delay = (wrongWay or sideways) and 0.9 or DRIVE.stuckDelay
  if entry.stuckFor >= delay then
    entry.stuckFor = 0
    beginUnstuck(entry, heading, wrongWay and 'wrong-way' or (sideways and 'sideways' or 'stopped'))
  end
end

local function updateTrail(entry, player)
  local drive = entry.drive
  if (drive and drive.mode ~= 'trail') or entry.parked or entry.heading then return end
  -- Cars in front of the player hold back instead: the recorded path lies behind them.
  local along = (entry.car.position - player.position):dot(player.look)
  if drive then
    local back = not route.offRoute and entry.onRoad and entry.splineValid and math.abs(entry.trackX) < 0.95
      and elapsed - drive.startedAt > 2 and entry.car.look:dot(trackDirection(entry.progress)) > 0.8
    -- Far from the point it follows, a unit has lost the trail: the trail jumped (the player was moved) or the unit
    -- was thrown off it. Steering on toward the point took two units in a 0.5.1 test across country into the walls
    -- 11 times in 10 s.
    local point = trailPoint(drive.id)
    local lost = not point or point.pos:distanceSquared(entry.car.position) > DRIVE.trailLost * DRIVE.trailLost
    if back or trail.count == 0 or (hasTrackSpline and along > 8) or lost then
      releaseDrive(entry)
      ac.log(string.format('[Pursuit] trail-end car=%d reason=%s', entry.index,
        back and 'back' or trail.count == 0 and 'empty' or hasTrackSpline and along > 8 and 'ahead' or 'lost'))
    end
    return
  end
  -- Only a player off the AI line is followed along its trail, and not in its first seconds off it. A unit that
  -- leaves the line while the player is on it is left to AC's AI, which drives it back better than the trail driver:
  -- in 0.5.1 tests units knocked wide by their own PIT or ram joined the trail and hit the wall at 110-160 km/h.
  -- Units stuck off the line are left to the stuck checks.
  if not route.offRoute or justLeftRoute() then return end
  if hasTrackSpline and along > 5 then return end
  local id, distance = nearestTrail(entry.car.position)
  if not id then return end
  local join = distance < DRIVE.trailJoin
  if join and route.offRoute and entry.onRoad then
    -- Still on the AI line: the AI drives until the player's path leaves it.
    join = false
    for ahead = id, math.min(trail.head, id + 8) do
      if not trailPoint(ahead).onRoute then
        join = true
        break
      end
    end
  end
  if not join and route.offRoute and entry.distance < 45 and entry.sameLevel
      and lineOfSight(entry.car.position, player.position) then
    join, id = true, trail.head
  end
  if join then
    entry.trailId = id
    beginDrive(entry, 'trail', {id = id})
    ac.log(string.format('[Pursuit] trail-start car=%d behind=%d distance=%.1f',
      entry.index, trail.head - id, entry.distance))
  end
end

-- ---------------------------------------------------------------------------------------------
-- Turning round (0.6.0). A unit that must drive the other way first brakes on its own AI line (the AI does the
-- braking, see controlOpponent()). Out of the camera's view and away from the player it is then turned on the spot;
-- otherwise the mode drives a three-point turn: full lock forward until the nose nears the road edge or a wall,
-- opposite lock in reverse until the tail does, and again. Then it goes on the AI line for its new direction.

-- Steering side for a turn (1 right, -1 left): towards the new heading when that is less than about 115° away,
-- otherwise towards the side of the road with more room.
local function turnSide(entry, error)
  local progress = entry.trackProgress
  if math.abs(error) < 2 or not progress then return error > 0 and 1 or -1 end
  local _, across = roadFrame(progress, trackDirection(progress, 1))
  local sides = entry.sides or ac.getTrackAISplineSides(progress)
  local lateral = entry.lateral or 0
  -- Positive steering turns towards -car.side (see steeringTo()); `across` points to the line's +x side.
  local plusSide = -entry.car.side:dot(across) > 0
  local roomPlus = plusSide and sides.y - lateral or sides.x + lateral
  local roomMinus = plusSide and sides.x + lateral or sides.y - lateral
  return roomPlus >= roomMinus and 1 or -1
end

-- True when the nose (direction 1) or the tail (-1) is about to leave the road or meet a wall.
local function turnBlocked(entry, direction)
  local car = entry.car
  local point = car.position + car.look * (direction * ((entry.halfLength or 2.3) + 0.7))
  return math.abs(ac.worldCoordinateToTrack(point).x) > 1.08 or blockedTowards(entry, direction)
end

local function finishTurn(entry, result)
  local drive, car = entry.drive, entry.car
  local sign = drive.sign
  releaseDrive(entry)
  setLine(entry, sign)
  entry.turnReadyAt = elapsed + 3
  ac.log(string.format('[Pursuit] turn-end car=%d result=%s seconds=%.1f cycles=%d speed=%.0f', entry.index, result,
    elapsed - drive.startedAt, drive.cycles or 0, car.speedKmh))
  if result ~= 'turned' then return end
  -- The AI pulls away slowly from a standstill: the mode drives the first metres along the new line.
  if entry.sides then
    entry.offset = clamp(entry.lateral or 0, -roadLimit(entry.sides.x), roadLimit(entry.sides.y))
  end
  entry.drive = {mode = 'launch', startedAt = elapsed, speed = 45, untilAt = elapsed + 1.5, sign = sign, clearAhead = true}
end

-- Turns a unit round where it stands, in its lane: only out of the camera's view.
local function turnInPlace(entry, progress)
  local drive = entry.drive
  local sides = ac.getTrackAISplineSides(progress)
  local lane = clamp(entry.lateral or 0, -roadLimit(sides.x), roadLimit(sides.y))
  local span = lane < 0 and sides.x or sides.y
  local position = groundAt(ac.trackCoordinateToWorld(vec3(span > 0 and lane / span or 0, 0.25, progress)))
  for _, other in ipairs(opponents) do
    if other ~= entry and other.car and other.car.position:distance(position) < 7 then return false end
  end
  local sign, started, cycles = drive.sign, drive.startedAt, drive.cycles
  entry.offset = lane
  launchUnit(entry, position, trackDirection(progress, sign), progress, 30, sign)
  entry.turnReadyAt = elapsed + 3
  ac.log(string.format('[Pursuit] turn-end car=%d result=in-place seconds=%.1f cycles=%d speed=30', entry.index,
    elapsed - started, cycles or 0))
  return true
end

local function beginTurn(entry, sign, reason)
  vehicleGeometry(entry)
  beginDrive(entry, 'turn', {sign = sign, phase = 'brake', phaseStarted = elapsed, cycles = 0})
  route.turns = route.turns + 1
  ac.log(string.format('[Pursuit] turn-start car=%d sign=%d reason=%s speed=%.0f gap=%.0f distance=%.0f',
    entry.index, sign, reason, entry.car.speedKmh, entry.gap or 0, entry.distance or 0))
end

local function driveTurn(entry, dt)
  local car, drive = entry.car, entry.drive
  local coords = ac.worldCoordinateToTrack(car.position)
  local progress = coords.z >= 0 and coords.z or entry.trackProgress
  if not progress then
    finishTurn(entry, 'lost')
    entry.needsRecovery = true
    return
  end
  local hidden = (entry.distance or 0) > DRIVE.turnHidden and not ac.isVisibleInMainCamera(car.position, 4, false)
  if hidden and car.speedKmh < 45 and turnInPlace(entry, progress) then return end
  if elapsed - drive.startedAt > DRIVE.turnTime then
    -- Walls or other cars kept it from turning: it is moved once out of view (stalled-unit rejoin).
    finishTurn(entry, 'failed')
    entry.needsRecovery = true
    return
  end
  local error = headingError(car, trackDirection(progress, drive.sign))
  local phaseTime = elapsed - drive.phaseStarted
  local forward = car.velocity:dot(car.look)
  if drive.phase == 'brake' then
    releaseControls(entry)
    if car.speedKmh < 12 or phaseTime > 7 then
      if math.abs(error) < 0.35 then return finishTurn(entry, 'turned') end
      drive.side = turnSide(entry, error)
      drive.phase, drive.phaseStarted = turnBlocked(entry, 1) and 'reverse' or 'forward', elapsed
    end
  elseif drive.phase == 'forward' then
    if math.abs(error) < 0.35 then return finishTurn(entry, 'turned') end
    local gas, brake = pedalsFor(car, DRIVE.turnSpeed, true)
    if forward < -0.3 then gas, brake = 0, 1 end
    applyDrive(entry, drive.side, math.min(gas, 0.6), brake, 1)
    -- Police Chargers pull away on a gentle auto-clutch (0.5.0): a push gets them rolling.
    if car.gear >= 1 and car.speedKmh < 6 and brake == 0 then pushUnit(entry, 2.0, dt) end
    if phaseTime > 0.5 and (turnBlocked(entry, 1) or phaseTime > 5 or (phaseTime > 1.8 and car.speedKmh < 1)) then
      drive.phase, drive.phaseStarted = 'reverse', elapsed
    end
  else
    -- Reversing with opposite lock keeps the nose swinging the same way.
    local gas, brake = 0.55, 0
    if forward > 0.3 then
      gas, brake = 0, 1
    elseif -forward * 3.6 > DRIVE.turnSpeed then
      gas = 0.1
    end
    applyDrive(entry, -drive.side, gas, brake, -1)
    if car.gear == -1 and car.speedKmh < 6 and brake == 0 then pushUnit(entry, -2.0, dt) end
    -- Back until the tail nears the edge, or until the forward arc can finish the turn.
    if phaseTime > 0.5 and (turnBlocked(entry, -1) or math.abs(error) < 1.0 or phaseTime > 4
        or (phaseTime > 1.8 and car.speedKmh < 1)) then
      drive.cycles = drive.cycles + 1
      drive.phase, drive.phaseStarted = 'forward', elapsed
    end
  end
end

-- Another unit on its way back, nearer the player and less than 60 m ahead of `entry` on the way: `entry` waits until
-- it is clear. Units come back one after another. In 0.6.0 tests a unit coming back with a second one turning or
-- following 4-20 m behind it on the reversed line crawled at 5 km/h for 40 s, its AI at 20% throttle under a
-- 130 km/h limit (and braking, when left to see other cars); alone, units drove the same stretch at 128 km/h, and
-- units chasing on the reversed line after a U-turn did not crawl with others behind them. Why is not known.
local function returningAhead(entry)
  for _, other in ipairs(opponents) do
    if other ~= entry and other.heading and other.distance and other.gap > 20 and other.gap < entry.gap
        and entry.gap - other.gap < 60 then
      return true
    end
  end
  return false
end

-- Which way each unit drives. Units ahead of a slow player come back for it (heading -1, against the chase); they
-- turn again once the player has passed them, or when the player drives on while they are still far ahead. A unit
-- on an AI line that does not run the way it should drive turns round.
local function updateHeading(entry, player)
  local drive = entry.drive
  -- A Rhino that has to get unstuck on its run ends it there (0.9.0): checked below only once it drives again, the
  -- run went on, every unit making way for it, until it was free ('v090-gtr-c1-pool1': 12 s, after a wall at
  -- 68 km/h; reversing out, it then hit the test car at 73 km/h).
  if entry.charge and drive and drive.mode == 'unstuck' then
    local run = entry.charge
    entry.charge, entry.heading, entry.returnReadyAt, entry.chargedAt = nil, nil, elapsed + 6, elapsed
    if pool.charging == entry then pool.charging = nil end
    ac.log(string.format('[Pursuit] rhino-end car=%d reason=stuck gap=%.0f speed=%.0f seconds=%.1f closest=%.1f',
      entry.index, entry.gap, entry.car.speedKmh, elapsed - run.startedAt, run.closest or -1))
    return
  end
  if entry.parked or entry == attacker or not entry.trackProgress or (drive and drive.mode ~= 'turn') then return end
  local waiting = entry.returnWait
  entry.returnWait = nil
  if entry.charge then
    -- The Rhino's run (see pool.charge()) ends once it is past the player or has hit it, after chargeTime s, or when
    -- the player leaves the AI line; it then turns to join the chase.
    local run = entry.charge
    local passed, over = entry.gap < -4, elapsed - run.startedAt > DRIVE.chargeTime
    if run.hit or passed or over or route.offRoute then
      entry.charge, entry.heading, entry.returnReadyAt, entry.chargedAt = nil, nil, elapsed + 6, elapsed
      if pool.charging == entry then pool.charging = nil end
      if run.hit then pool.hitAt = elapsed end
      ac.log(string.format('[Pursuit] rhino-end car=%d reason=%s gap=%.0f speed=%.0f seconds=%.1f closest=%.1f',
        entry.index, run.hit and 'hit' or passed and 'passed' or over and 'time' or 'off-route', entry.gap,
        entry.car.speedKmh, elapsed - run.startedAt, run.closest or -1))
      if passed and not run.hit and (run.closest or math.huge) <= HEAT.gain.dodgeNear then
        pool.addHeat('rhino', HEAT.gain.rhino, entry)
      end
    end
  elseif entry.heading then
    -- Passed: by a player on the move, or a slow one the unit drove past.
    local passed = entry.gap < -4 and (player.speedKmh > 12 or entry.gap < -20)
    local driveOn = entry.gap > 70 and route.slowFor == 0 and player.speedKmh > DRIVE.returnSpeed + 15
    if passed or driveOn or route.offRoute or not entry.sameLevel then
      entry.heading, entry.returnReadyAt = nil, elapsed + 6
      ac.log(string.format('[Pursuit] return-end car=%d gap=%.0f reason=%s', entry.index, entry.gap,
        passed and 'passed' or driveOn and 'drive-on' or route.offRoute and 'off-route' or 'level'))
    end
  elseif route.slowFor >= DRIVE.returnDelay and not route.offRoute and entry.onRoad and entry.sameLevel
      and entry.gap > 15 and entry.gap < DRIVE.returnRange and not entry.tacticRole and reverse.path
      and elapsed >= (entry.returnReadyAt or 0) then
    entry.returnWait = returningAhead(entry)
    if entry.returnWait then
      entry.waitingSince = waiting and entry.waitingSince or elapsed
    else
      entry.heading = -1
      route.returns = route.returns + 1
      if entry == blocker then blocker = nil end
      ac.log(string.format('[Pursuit] return-start car=%d gap=%.0f speed=%.0f player=%.0f waited=%.1f', entry.index,
        entry.gap, entry.car.speedKmh, player.speedKmh, waiting and elapsed - entry.waitingSince or 0))
    end
  end
  local wanted = trackDirectionSign * (entry.heading or 1)
  if drive then
    -- A turn no longer wanted (the player was moved past it, drove on, or turned round as well): one still braking
    -- is called off, one under way turns back to the line the unit is on. (A 0.6.0 test finished two such turns and
    -- turned both cars straight back.)
    if drive.sign ~= wanted then
      if drive.phase == 'brake' then
        releaseDrive(entry)
        ac.log(string.format('[Pursuit] turn-end car=%d result=cancelled seconds=%.1f cycles=0 speed=%.0f',
          entry.index, elapsed - drive.startedAt, entry.car.speedKmh))
      else
        drive.sign = wanted
        drive.side = turnSide(entry, headingError(entry.car, trackDirection(entry.trackProgress, wanted)))
        ac.log(string.format('[Pursuit] turn-back car=%d sign=%d', entry.index, wanted))
      end
    end
    return
  end
  if (entry.lineSign or 1) == wanted or elapsed < (entry.turnReadyAt or 0) then return end
  if wanted < 0 and not reverse.path then return end
  if entry.car.look:dot(trackDirection(entry.trackProgress, wanted)) > 0.6 then
    setLine(entry, wanted)
  else
    beginTurn(entry, wanted, entry.heading and 'return' or 'chase')
  end
end

-- ---------------------------------------------------------------------------------------------
-- Reinforcements (0.7.0): a unit from the pool enters behind the player, out of the camera's view. Before 0.7.0 the
-- same placement moved stalled units and stragglers, from close behind the player too; now such a unit goes back to
-- the pool once far enough (see pool.check()).

local function recoveryPointIsClear(position, player)
  if position:distance(player.position) < DRIVE.dispatchNear or deploy.inView(position, 6) then
    return false
  end
  for _, unit in ipairs(opponents) do
    if unit.car and position:distance(unit.car.position) < 16 then return false end
  end
  return true
end

local function trailRecoveryPoint(player, minimumBack, maximumBack)
  if trail.count < 2 then return nil end
  local first = trail.head - trail.count + 1
  local id, point, travelled, nextTry = trail.head, trailPoint(trail.head), 0, minimumBack
  while id > first do
    local previous = trailPoint(id - 1)
    travelled = travelled + previous.pos:distance(point.pos)
    id, point = id - 1, previous
    if travelled > maximumBack then break end
    if travelled >= nextTry then
      nextTry = travelled + 20
      local position = groundAt(point.pos)
      if recoveryPointIsClear(position, player) then
        return position, vec3(point.dir.x, point.dir.y, point.dir.z), point.speed, id, travelled
      end
    end
  end
  return nil
end

-- Opening positions on a map without an AI spline must come from where the player has already
-- driven. Keep the units separated and facing the recorded direction so they can use the same
-- breadcrumb follower as a unit that joins after a player leaves a normal track.
local function trailStartPoint(player, minimumBack, maximumBack, staged)
  if trail.count < 2 then return nil end
  local first = trail.head - trail.count + 1
  local id, point, travelled = trail.head, trailPoint(trail.head), 0
  while id > first do
    local previous = trailPoint(id - 1)
    travelled = travelled + previous.pos:distance(point.pos)
    id, point = id - 1, previous
    if travelled > maximumBack then break end
    if travelled >= minimumBack then
      local position = groundAt(point.pos)
      local direction = vec3(point.dir.x, 0, point.dir.z)
      if direction:lengthSquared() < 0.25 then direction:set(player.look.x, 0, player.look.z) end
      direction:normalize()
      local clear = position:distance(player.position) >= 16
      for _, other in ipairs(staged) do
        if position:distance(other.position) < 18 then clear = false end
      end
      if clear then
        return position, direction, point.speed, id, travelled
      end
    end
  end
  return nil
end

local function startTrailPursuit(player, history)
  local units = pool.waiting('chase')
  for order = #units, math.min(HEAT.units[1], #units) + 1, -1 do units[order] = nil end
  local staging, backs = {}, {34, 70, 106}
  for order, entry in ipairs(units) do
    local position, direction, speedHint, id = trailStartPoint(player, backs[order] or (106 + order * 36),
      backs[order] and backs[order] + 24 or 150 + order * 36, staging)
    if position then staging[order] = {position = position, direction = direction, speed = speedHint, id = id} end
    if not position then break end
  end
  if #staging == 0 then
    status = '继续前进，记录足够的行驶路线后警车会加入'
    return false
  end

  for order, entry in ipairs(units) do
    local spawn = staging[order]
    if spawn then
      pool.show(entry)
      entry.offset, entry.passSide = 0, 0
      local speed = clamp(math.max(player.speedKmh * 0.72, spawn.speed + 8), 45, 140)
      launchUnit(entry, spawn.position, spawn.direction, nil, speed)
      entry.trailId = spawn.id
      beginDrive(entry, 'trail', {id = spawn.id})
      entry.sirenStartAt = elapsed + 0.15 + 0.3 * (order - 1)
    end
  end
  state = 'active'
  route.offRoute, route.offSince, route.startedAt, route.endedAt = true, elapsed, elapsed, nil
  status = '追捕进行中 · 警车沿已行驶路线追击'
  nextTacticAt = elapsed + 5
  pool.heat, pool.nextDispatchAt, pool.nextChargeAt = 1, elapsed + DRIVE.dispatchInterval, elapsed + 20
  pool.heatTime, pool.updatedAt, pool.due, pool.dueSince = 0, elapsed, nil, nil
  pool.heatPoints, pool.speedBank, pool.gains, pool.gainCounts = 0, 0, {}, {}
  pool.rhinoFirst, pool.aheadSince = nil, nil
  ac.log(string.format('[Pursuit] pursuit started by trail units=%d pool=%d history=%.0fm',
    #opponents, #pool.all, history))
  return true
end

local function relocateUnit(entry, player, progress, reason)
  local position, direction, speedHint, trailId, back
  local lane, at
  if route.offRoute or progress < 0 then
    position, direction, speedHint, trailId, back = trailRecoveryPoint(player, DRIVE.dispatchTrail[1],
      DRIVE.dispatchTrail[2])
  else
    for _, gap in ipairs(DRIVE.dispatchGaps) do
      local candidate, candidateDirection, candidateLane, candidateProgress = stagePoint(progress, gap, 0)
      if candidate and recoveryPointIsClear(candidate, player) then
        position, direction, lane, at, back = candidate, candidateDirection, candidateLane, candidateProgress, -gap
        break
      end
    end
  end
  if not position then
    if elapsed >= (entry.blockedLogAt or 0) then
      entry.blockedLogAt = elapsed + 5
      ac.log(string.format('[Pursuit] dispatch-wait car=%d reason=no-clear-point', entry.index))
    end
    return false
  end

  if entry.reserve then pool.show(entry) end
  -- As fast as the units put behind the player when the chase starts: it has to catch up.
  local wanted = math.max(60, player.speedKmh + pool.speedOf(entry))
  local speed
  if trailId then
    entry.passSide = 0
    speed = launchUnit(entry, position, direction, nil, clamp(math.min(wanted, speedHint + 10), 40, 160))
    entry.trailId = trailId
    beginDrive(entry, 'trail', {id = trailId})
  else
    entry.offset, entry.passSide = lane, 0
    speed = launchUnit(entry, position, direction, at, clamp(wanted, 55, 200))
  end
  entry.distance, entry.stalledFor, entry.stuckFor, entry.needsRecovery = nil, 0, 0, false
  entry.unstuckCycles, entry.heading = 0, nil
  route.dispatches = route.dispatches + 1
  ac.log(string.format('[Pursuit] dispatch car=%d kind=%s heat=%d gap=%d speed=%.0f reason=%s trail=%s units=%d',
    entry.index, entry.kind, pool.heat, -math.floor(back + 0.5), speed, reason, tostring(trailId ~= nil), #opponents))
  return true
end

-- ---------------------------------------------------------------------------------------------
-- Tactics (roadblock, box, PIT, Rhino; spike strips are off, see TACTICS) and blocking, as in 0.4.x.

local function pickBlocker()
  -- None while the Rhino is on its run: a unit sitting in the player's lane would meet it head-on.
  if pool.charging then
    blocker = nil
    return
  end
  local best, bestGap
  for _, entry in ipairs(opponents) do
    local minimum = entry == blocker and BLOCK_KEEP_GAP or BLOCK_ENTER_GAP
    if entry.distance and entry.onRoad and entry ~= attacker and not entry.tacticRole and not entry.drive
        and not entry.heading and not entry.fallback and entry.gap > minimum and entry.gap < BLOCK_LEAD
        and entry.distance < BLOCK_LEAD then
      local priority = entry.gap - (entry == blocker and 7 or 0)
        - (entry.reblockPending and BLOCK_RETRY_PRIORITY or 0)
      if not best or priority < bestGap then
        best, bestGap = entry, priority
      end
    end
  end
  if best ~= blocker and best then
    best.blocks = (best.blocks or 0) + 1
    local event = best.reblockPending and 'reblock' or 'block'
    ac.log(string.format('[Pursuit] %s car=%d count=%d gap=%.1f', event, best.index, best.blocks, best.gap))
    best.reblockPending = false
  end
  blocker = best
end

  local function nearestUnit(predicate, minimumGap, maximumGap, partner)
    local best, bestScore
  for _, entry in ipairs(opponents) do
    if entry ~= partner and entry ~= attacker and entry.distance and entry.onRoad and not entry.drive
        and not entry.heading and not entry.fallback and predicate(entry) and entry.gap >= minimumGap
        and entry.gap <= maximumGap then
      local score = math.abs(entry.gap - (partner and partner.gap or 0))
      score = score + entry.distance * 0.15
      if not best or score < bestScore then
        best, bestScore = entry, score
      end
    end
  end
  return best
end

local function endTactic()
  if currentTactic then
    ac.log('[Pursuit] tactic-end name=' .. currentTactic.name)
  end
  for _, entry in ipairs(opponents) do entry.tacticRole = nil end
  currentTactic = nil
  if state == 'active' then status = route.offRoute and '目标驶离 AI 路线 · 警车沿目标轨迹追踪' or '追击进行中' end
end

local function beginTactic(name, primary, secondary, duration)
  endTactic()
  currentTactic = {
    name = name,
    primary = primary,
    secondary = secondary,
    endsAt = elapsed + (duration or TACTIC_DURATION)
  }
  if primary then primary.tacticRole = 'primary' end
  if secondary then secondary.tacticRole = 'secondary' end

  status = name == 'roadblock' and '警车路障正在合拢'
    or name == 'box' and '前后单位开始包夹'
    or name == 'spikes' and '钉刺带封锁区已展开'
    or name == 'rhino' and '重型犀牛单位正在逼近'
    or name == 'pit' and '轻型追击车寻找 PIT 时机'
    or '追击单位正在调位'
  ac.log(string.format('[Pursuit] tactic-start name=%s primary=%s secondary=%s', name,
    primary and primary.carID or 'none', secondary and secondary.carID or 'none'))
end

local function chooseTactic(player)
  if currentTactic then
    local primary, secondary = currentTactic.primary, currentTactic.secondary
    local name = currentTactic.name
    local passed = (name == 'pit' and primary.gap > 9)
      or (name == 'rhino' and primary.gap < -85)
      or (name ~= 'pit' and name ~= 'rhino' and primary.gap < -12)
    local secondPassed = secondary and name ~= 'box' and secondary.gap < -12
    if elapsed < currentTactic.endsAt and primary.distance and primary.onRoad and not passed
        and (not secondary or (secondary.distance and secondary.onRoad and not secondPassed)) then return end
    endTactic()
    nextTacticAt = elapsed + 2.5
  end
  if elapsed < nextTacticAt or pool.charging or pool.due then return end

  for _ = 1, #TACTICS do
    tacticIndex = tacticIndex % #TACTICS + 1
    local name = TACTICS[tacticIndex]
    local primary, secondary
    if name == 'roadblock' then
      primary = nearestUnit(function(e) return e.kind == 'rhino' or e.kind == 'patrol' end, 24, 190)
      secondary = primary and nearestUnit(function(e) return e.kind ~= 'rhino' end, 24, 205, primary)
      if primary and secondary and math.abs(primary.gap - secondary.gap) <= 68 then
        beginTactic(name, primary, secondary, 8)
        return
      end
    elseif name == 'box' then
      primary = nearestUnit(function(e) return e.gap > 0 end, 14, 110)
      secondary = primary and nearestUnit(function(e) return e.gap < 0 and e.kind ~= 'rhino' end, -78, -5, primary)
      if primary and secondary then beginTactic(name, primary, secondary, 7); return end
    elseif name == 'spikes' then
      primary = nearestUnit(function(e) return e.kind ~= 'rhino' end, 26, 165)
      secondary = primary and nearestUnit(function(e) return e.kind == 'patrol' or e.kind == 'rhino' end, 28, 180, primary)
      if primary and secondary and math.abs(primary.gap - secondary.gap) <= 55 then
        beginTactic(name, primary, secondary, 9)
        return
      end
    elseif name == 'pit' and player.speedKmh <= DRIVE.pitMaxSpeed then
      primary = nearestUnit(function(e) return e.canPIT end, -72, 8)
      if primary then beginTactic(name, primary, nil, 6); return end
    elseif name == 'rhino' then
      primary = nearestUnit(function(e) return e.kind == 'rhino' end, -52, 135)
      if primary then beginTactic(name, primary, nil, 7); return end
    end
  end
  nextTacticAt = elapsed + 3
end

-- ---------------------------------------------------------------------------------------------
-- Contact: PIT attempts and rams.

local function finishContact(hit)
  if not attacker then return end
  local unit = attacker
  attacker = nil
  if unit.drive and unit.drive.mode == 'pit' then releaseDrive(unit) end
  unit.ramReadyAt = elapsed + DRIVE.ramBackoff
  if hit then
    contactFlashUntil = elapsed + 1.0
    route.pitHits = route.pitHits + 1
    ac.log(string.format('[Pursuit] contact-hit car=%d', unit.index))
    notice = 'PIT 接触'
  else
    ac.log(string.format('[Pursuit] contact-end car=%d', unit.index))
  end
  nextContactAt = elapsed + CONTACT_COOLDOWN
end

local function contactOpportunity(player, entry)
  local car = entry.car
  if not (entry.canPIT and entry.distance and entry.sameLevel and entry.distance <= 26) then return false end
  -- None while the Rhino is on its run (see makeWay()), nor just after it hits the player (DRIVE.rhinoGrace).
  if pool.charging or (pool.hitAt and elapsed - pool.hitAt < DRIVE.rhinoGrace) then return false end
  if elapsed < (entry.wallReadyAt or 0) then return false end
  if entry.tacticRole and (not currentTactic or currentTactic.name ~= 'pit') then return false end
  -- A unit closing in for a ram (still AI driven) takes a PIT chance when it finds one.
  local drive = entry.drive
  if drive and drive.mode ~= 'trail' and not (drive.mode == 'ram' and drive.phase == 'approach') then return false end
  -- No PIT at speed: in 0.5.1 tests a third of the PITs begun at 100 km/h or more ended with the unit in the wall
  -- (106-182 km/h) before any contact, against one in nine below it.
  if math.max(car.speedKmh, player.speedKmh) > DRIVE.pitMaxSpeed then return false end
  local along = (car.position - player.position):dot(player.look)
  return along > -16 and along < 1.5 and car.look:dot(player.look) > 0.82
    and car.speedKmh >= math.max(30, player.speedKmh - 30)
    and lineOfSight(car.position, player.position)
    and not colleagueInPath(entry, player)
end

local function pickAttacker(player)
  if not hasTrackSpline then
    if attacker then finishContact(false) end
    return
  end
  local canAttack = player.speedKmh >= 40
  if attacker then
    local drive = attacker.drive
    if not canAttack or not attacker.distance or attacker.distance > 30 or not attacker.sameLevel
        or elapsed >= attacker.contactUntil or not drive or drive.mode ~= 'pit'
        or attacker.car.look:dot(player.look) < 0.3 or justLeftRoute() or pool.charging
        or math.max(attacker.car.speedKmh, player.speedKmh) > DRIVE.pitMaxSpeed + 20 then
      finishContact(false)
    end
    return
  end
  if not canAttack or elapsed < nextContactAt or justLeftRoute() then return end

  local closest
  if currentTactic and currentTactic.name == 'pit' and currentTactic.primary
      and contactOpportunity(player, currentTactic.primary) then
    closest = currentTactic.primary
  end
  if not closest then
    for _, entry in ipairs(opponents) do
      if contactOpportunity(player, entry) and (not closest or entry.distance < closest.distance) then
        closest = entry
      end
    end
  end
  if closest then
    attacker = closest
    attacker.contactUntil = elapsed + CONTACT_DURATION
    local side = (closest.car.position - player.position):dot(-player.side) >= 0 and 1 or -1
    if closest.drive and closest.drive.mode == 'ram' then
      ac.log(string.format('[Pursuit] ram-end car=%d hits=%d reason=pit', closest.index, closest.drive.hits or 0))
    end
    beginDrive(closest, 'pit', {phase = 'align', side = side})
    ac.log(string.format('[Pursuit] contact-start car=%d gap=%.1f speed=%.0f', attacker.index, attacker.gap, attacker.car.speedKmh))
  end
end

local function ramCandidate(entry, player)
  -- No new ram while the Rhino is on its run: the others make way (see makeWay()). On C1 a unit rammed the test car
  -- 0.1 s after the Rhino hit it head-on. Nor just after it hits the player (DRIVE.rhinoGrace, 0.8.0).
  if not entry.distance or entry.distance > DRIVE.ramRange or not entry.sameLevel or entry == attacker
      or entry.fallback or pool.charging or (pool.hitAt and elapsed - pool.hitAt < DRIVE.rhinoGrace) then
    return false
  end
  if entry == blocker or (entry.tacticRole and currentTactic
      and (currentTactic.name == 'roadblock' or currentTactic.name == 'spikes')) then return false end
  if entry.drive and entry.drive.mode ~= 'trail' then return false end
  if elapsed < (entry.ramReadyAt or 0) then return false end
  local car = entry.car
  if car.look:dot(player.look) < 0.5 or bendTooSharp(car) then return false end
  local along = (car.position - player.position):dot(player.look)
  return along < 3 and lineOfSight(car.position, player.position) and not colleagueInPath(entry, player)
end

-- A ram has three phases. 'approach': on the AI line the AI itself closes in on the player's lane (it knows how
-- fast each bend can be taken; 0.5.0's own steering and player-relative speeds put rammers into the walls).
-- 'strike': close behind the player on a straight, the mode steers into the rear quarter for a few seconds.
-- 'trail': away from the AI line the mode drives the whole ram along the player's path, as in 0.5.0.
local function strikeReady(entry, player)
  local car = entry.car
  -- No strike while closing faster than strikeClosing (km/h): 12 m cannot absorb it, and the hit turns into a crash
  -- for both cars (C1, 0.5.1 tests: strikes begun 40-68 km/h faster than a braking player). The AI keeps
  -- approaching and eases off to its target meanwhile. A unit far slower than the player cannot strike either.
  local closing = car.speedKmh - player.speedKmh
  return entry.distance <= DRIVE.strikeRange and closing <= DRIVE.strikeClosing and closing > -15
    and car.look:dot(player.look) > 0.85
    and (car.position - player.position):dot(player.look) < -1 and not bendTooSharp(car)
    and not colleagueInPath(entry, player) and not colleagueWithin(entry, 1, (entry.halfLength or 2.3) * 2 + 2.5)
    and lineOfSight(car.position, player.position)
end

local function updateRams(player)
  local canRam = hasTrackSpline and player.speedKmh >= 30
  local active = 0
  for _, entry in ipairs(opponents) do
    local drive = entry.drive
    if drive and drive.mode == 'ram' then
      local hits = drive.hits or 0
      local timedOut = hits == 0 and elapsed - drive.startedAt > DRIVE.ramGiveUp
      local pushedEnough = hits > 0 and elapsed > (drive.pushUntil or 0)
      local missed = drive.phase == 'strike' and hits == 0
        and (elapsed > drive.strikeUntil or (entry.distance or 0) > DRIVE.strikeRange * 2)
      local car = entry.car
      local astray = car.look:dot(player.look) < 0.3 or (car.position - player.position):dot(player.look) > 3
      local bend = drive.phase ~= 'approach' and bendTooSharp(car)
      -- Another police car between it and the player, or, once the mode drives, right at its nose beside the
      -- player (0.6.0 tests: a rammer alongside the player drove into the unit blocking in front). On the approach
      -- the AI drives and sees that car itself; ending rams there only restarted them every 1.5 s.
      local blocked = entry.distance and (entry.distance > 8 and colleagueInPath(entry, player)
        or drive.phase ~= 'approach' and colleagueWithin(entry, 1, (entry.halfLength or 2.3) * 2 + 2.5))
      local lostLine = drive.phase ~= 'trail' and route.offRoute
      -- A ram under way ends when the Rhino sets off, as no new one begins (see ramCandidate()): on C1 one begun 0.2 s
      -- before a run pushed the test car into the wall 0.6 s into it, and the unit then touched it three times.
      if not canRam or not entry.distance or entry.distance > DRIVE.ramRange * 1.3 or not entry.sameLevel
          or timedOut or pushedEnough or missed or astray or bend or blocked or lostLine or pool.charging then
        releaseDrive(entry)
        entry.ramReadyAt = elapsed + (pushedEnough and DRIVE.ramBackoff or DRIVE.ramCooldown)
        ac.log(string.format('[Pursuit] ram-end car=%d hits=%d reason=%s', entry.index, hits,
          pool.charging and 'rhino' or pushedEnough and 'pushed' or timedOut and 'timeout' or missed and 'missed'
          or bend and 'bend' or blocked and 'blocked' or lostLine and 'off-route' or astray and 'astray' or 'range'))
      else
        active = active + 1
        if drive.phase == 'approach' and strikeReady(entry, player) then
          drive.phase, drive.strikeUntil = 'strike', elapsed + DRIVE.strikeTime
          ac.log(string.format('[Pursuit] ram-strike car=%d distance=%.1f speed=%.0f player=%.0f', entry.index,
            entry.distance, car.speedKmh, player.speedKmh))
        end
      end
    end
  end
  if not canRam or not CONFIG.ram or justLeftRoute() then return end
  while active < DRIVE.ramUnits do
    local best, bestScore
    for _, entry in ipairs(opponents) do
      if not (entry.drive and entry.drive.mode == 'ram') and ramCandidate(entry, player) then
        local score = entry.distance - (entry.kind == 'rhino' and 12 or 0)
        if not best or score < bestScore then best, bestScore = entry, score end
      end
    end
    if not best then break end
    beginDrive(best, 'ram', {hits = 0, phase = route.offRoute and 'trail' or 'approach'})
    route.rams = route.rams + 1
    active = active + 1
    ac.log(string.format('[Pursuit] ram-start car=%d kind=%s distance=%.1f speed=%.0f',
      best.index, best.kind, best.distance, best.car.speedKmh))
  end
end

local function onPoliceContact(unit)
  if elapsed - (unit.lastContactAt or -10) < 0.5 then return end
  unit.lastContactAt, unit.lastContactRole = elapsed, unit.role
  route.hits = route.hits + 1
  pool.hitHeat(unit)
  if unit.charge and not unit.charge.hit then
    unit.charge.hit = true
    route.rhinoHits = route.rhinoHits + 1
    ac.log(string.format('[Pursuit] rhino-hit car=%d speed=%.0f', unit.index, unit.car and unit.car.speedKmh or 0))
  end
  contactFlashUntil = elapsed + 0.8
  local drive = unit.drive
  if unit == attacker then
    finishContact(true)
  elseif drive and drive.mode == 'ram' then
    drive.hits = (drive.hits or 0) + 1
    drive.pushUntil = elapsed + DRIVE.ramPush
    route.ramHits = route.ramHits + 1
    notice = '警车撞击'
    ac.log(string.format('[Pursuit] ram-hit car=%d speed=%.0f', unit.index, unit.car and unit.car.speedKmh or 0))
  else
    ac.log(string.format('[Pursuit] contact car=%d role=%s gap=%.1f x=%.2f speed=%.0f player=%.0f', unit.index,
      tostring(unit.role), unit.gap or 0, unit.trackX or 0, unit.car and unit.car.speedKmh or 0, ac.getCar(0).speedKmh))
  end
end

-- A rammer or PIT car that touches a wall gives up at once: pressing on scraped it along the wall in 0.5.0.
local function abortAttack(unit)
  local drive = unit.drive
  if not drive then return end
  -- Neither a ram nor a PIT from this unit for a while: right after a wall it is often still wide of the line.
  -- (Before this held for PITs too, one unit in 0.5.1 tests went back alongside 3.5 s later and hit the wall at 167 km/h.)
  if drive.mode == 'ram' then
    releaseDrive(unit)
    unit.ramReadyAt, unit.wallReadyAt = elapsed + DRIVE.wallCooldown, elapsed + DRIVE.wallCooldown
    ac.log(string.format('[Pursuit] ram-end car=%d hits=%d reason=wall', unit.index, drive.hits or 0))
  elseif drive.mode == 'pit' and unit == attacker then
    finishContact(false)
    unit.ramReadyAt, unit.wallReadyAt = elapsed + DRIVE.wallCooldown, elapsed + DRIVE.wallCooldown
  end
end

ac.onCarCollision(-1, function (carIndex)
  if state ~= 'active' or sim.isReplayActive then return end
  local car = ac.getCar(carIndex)
  if not car then return end
  -- CSP stores zero for scenery and uses one-based car IDs for this field.
  if carIndex == 0 then
    local unit = car.collidedWith > 1 and unitByIndex[car.collidedWith - 1]
    if unit then
      unit.touchAt = elapsed
      onPoliceContact(unit)
    end
  else
    local unit = unitByIndex[carIndex]
    if not unit then return end
    -- Knocked by another police car: no hit for the player in the next 2 s (see pool.hitHeat()).
    if car.collidedWith > 1 then unit.policeContactAt = elapsed end
    if car.collidedWith == 1 then
      unit.touchAt = elapsed
      onPoliceContact(unit)
    elseif elapsed - (unit.lastCrashAt or -10) >= 1 then
      -- Walls and other police, counted once a second per car (a scrape reports every frame).
      unit.lastCrashAt = elapsed
      local wall = car.collidedWith == 0
      if wall then
        route.walls = route.walls + 1
      else
        route.bumps = route.bumps + 1
      end
      ac.log(string.format('[Pursuit] %s car=%d mode=%s role=%s speed=%.0f level=%.2f push=%.1f x=%.2f gap=%.0f'
        .. ' with=%d ahead=%.0f caution=%.0f', wall and 'wall' or 'bump',
        unit.index, unit.drive and unit.drive.mode or 'ai', tostring(unit.role), car.speedKmh, unit.level or 0,
        unit.pushNow or 0, unit.trackX or -1, unit.gap or 0, car.collidedWith - 1, unit.policeAhead or -1,
        unit.caution or -1))
      if wall then
        abortAttack(unit)
        pool.wallHeat(unit)
      end
    end
  end
end)

-- ---------------------------------------------------------------------------------------------
-- AI targets for cars the AI still drives.

local function passingOffset(entry, lane)
  local left = lane + roadLimit(entry.sides.x)
  local right = roadLimit(entry.sides.y) - lane
  if entry.passSide == 0 and left > 2.3 and right > 2.3 and math.abs(entry.lateral - lane) > 0.35 then
    entry.passSide = entry.lateral > lane and 1 or -1
  elseif entry.passSide == 0 or (entry.passSide < 0 and left < 1.9) or (entry.passSide > 0 and right < 1.9) then
    entry.passSide = right > left and 1 or -1
  end
  return lane + entry.passSide * 2.6
end

-- Distance along the road to the nearest police car ahead of `entry` in its lane, within `range` m and nearer than
-- the player, or nil. Near the player the AI keeps no following distance (AI_CAUTION), so it can press the player;
-- behind another police car that made it run into that car: in 0.6.0 tests on Imola 15-19 police-on-police
-- contacts a minute (64 on C1 in 0.5.1 tests), most of them nose to tail at the player's back. Ahead is the way the
-- unit's line runs: for a unit coming back for a slow player (see updateHeading()) that is towards the player.
local function policeAhead(entry, lane, range)
  if not entry.splineValid then return nil end
  local way = (entry.lineSign or 1) * trackDirectionSign
  local toPlayer = -entry.gap * way
  if toPlayer > 0 and math.abs(lane - entry.lateral) < 2.4 then range = math.min(range, toPlayer) end
  local nearest, unit
  for _, other in ipairs(opponents) do
    if other ~= entry and other.car and other.distance and other.splineValid then
      local ahead = (other.gap - entry.gap) * way
      if ahead > 0 and ahead < range and math.abs(other.lateral - entry.lateral) < 2.4 then
        range, nearest, unit = ahead, ahead, other
      end
    end
  end
  return nearest, unit
end

local DRIVE_ROLE = {ram = 'ram', pit = 'PIT 撞击', trail = 'trail', unstuck = 'unstuck', launch = 'chase', turn = 'turn'}

-- A unit making way for the player: the Rhino on its way (see pool.charge()) or a roadblock set ahead (see
-- deploy.update()). Returns its offset, speed and braking. Ahead of the player it goes off to the far side, and drops
-- back only once out of the player's path: dropping back at once braked the player as well (in 0.7.0 tests one unit
-- 6 m ahead took the test car from 99 to 32 km/h and was hit three times, and units behind ran into the test car).
-- Level with the player or behind it, it keeps its line and is no faster than the player, and brakes in time: on a
-- held line (forceLine) the AI does not see the player. Behind it in its lane it drops back to 20 m: on C1 one 5 m
-- behind at the same speed ran into the test car the Rhino had just stopped dead from 119 km/h. Level with it and
-- faster, it brakes and drops behind. The far side is chosen once (entry.waySide): away from the player, or with the
-- player near the middle the side the unit is on; it changes only if the player comes 1.5 m over to that side. Taken
-- from the sign of the player's offset each frame, it flipped as the test car drove down the middle of C1, and one
-- unit crossed the road ahead of it twice and met the Rhino head-on. Where that side leaves less than wayRoom m
-- between the player's lane and where the unit may go (see roadLimit()), and the other side at least that and over
-- 1 m more, it takes the other side (0.9.0): on Imola one was sent to the side where the AI line ran 1.1-1.9 m from
-- the edge, could not leave the line, and met the Rhino head-on as the player came back to the line
-- ('v090-gtr-pool2'). Taking any side 1 m roomier, one on C1, where neither side had wayRoom m, changed side five
-- times in 15 s ('v090-gtr-c1-pool3').
local function makeWay(entry, car, gap, lane, speed, brake)
  if gap > 3 then
    local fresh = elapsed - (entry.wayAt or -10) > 1
    local side = not fresh and entry.waySide or 0
    if side == 0 or lane * side > 1.5 then
      side = math.abs(lane) > 1 and (lane > 0 and -1 or 1) or ((entry.lateral or 0) >= lane and 1 or -1)
    end
    local margin = clamp((car.speedKmh - 80) / 80, 0, 1) * DRIVE.edgeMargin
    local left, right = lane + roadLimit(entry.sides.x, margin), roadLimit(entry.sides.y, margin) - lane
    local room, other = side > 0 and right or left, side > 0 and left or right
    if room < DRIVE.wayRoom and other >= math.max(DRIVE.wayRoom, room + 1) then
      side = -side
      if fresh or side ~= entry.waySide then
        ac.log(string.format('[Pursuit] way-side car=%d side=%d room=%.1f other=%.1f lane=%.1f gap=%.0f', entry.index,
          side, other, room, lane, gap))
      end
    end
    entry.waySide, entry.wayAt = side, elapsed
    local apart = math.abs((entry.lateral or 0) - lane)
    local back = gap < 40 and clamp((apart - 1.8) / 0.8, 0, 1) or 1
    local targetSpeed = clamp(speed + 5 - 25 * back, 30, 395)
    return entry.waySide * 9, targetSpeed, brake or car.speedKmh > targetSpeed + 12
  end
  local closing = math.max(0, (car.speedKmh - speed) / 3.6)
  local apart = math.abs((entry.lateral or 0) - lane)
  local inLane = gap < -3 and apart < 2.4
  -- Level with the player and more than 5 km/h faster, it brakes and drops behind: left to coast, one alongside a
  -- player slowed by a wall (C1) slid on beside it at 20 km/h more and touched it three times. Right beside it
  -- (centres under 2.4 m apart) it aims 20 km/h below the player rather than 5 (0.8.0), so that it is behind within a
  -- second or two: in 'gtr-pool4' one that had just rammed the player and was passing it, level and touching, kept
  -- its line 5 km/h slower as the Rhino set out, slid at 122 km/h and pushed the player off the road 1.5 s later.
  local beside = gap >= -3 and apart < 2.4
  return entry.offset, clamp(speed - (beside and 20 or 5) - (inLane and clamp(20 + gap, 0, 15) or 0), 30, 395),
    brake or (gap < -3 and -gap < 6 + closing * 0.65 + closing * closing / 9 and closing > 2)
      or (gap >= -3 and closing > 1.4)
end

local function controlOpponent(entry, playerSpeed, lane, projectedLane, dt)
  local car, gap, speed = entry.car, entry.gap, playerSpeed
  local sameRoad = entry.onRoad and entry.distance < 60 and math.abs(gap) < 60
  local closeEnough = entry.sameLevel and entry.distance <= CAPTURE_RADIUS
    and (route.offRoute or (sameRoad and math.abs(gap) <= CAPTURE_RADIUS + 3))
  entry.near = closeEnough
  local hold = speed < 14 and closeEnough and car.speedKmh <= 27
  entry.holding = hold

  -- Faster AI when far behind; the level settles back as the unit closes in. (Raising the grip along with the
  -- level was tried in 0.5.1 development: far-behind units on LA Canyons hit walls no less often, so it was dropped.)
  local behind = entry.splineValid and -gap or entry.distance
  local level = (UNIT_LEVEL[entry.kind] or UNIT_LEVEL.patrol) + (HEAT.tactics.level[pool.heat] or 0)
    + DRIVE.levelCatchUp * clamp((behind - 40) / 260, 0, 1)
  if math.abs(level - (entry.level or 0)) > 0.03 then
    physics.setAILevel(entry.index, level)
    entry.level = level
  end

  -- Units well behind the player keep AC's normal following distance, so one crash does not pile up the cars
  -- behind it. Close to the player they keep none, unless another police car is the car ahead (see policeAhead()).
  local caution = (entry.distance > DRIVE.cautionRange or elapsed < (entry.followUntil or 0)) and 1 or AI_CAUTION
  if caution ~= entry.caution then
    physics.setAICaution(entry.index, caution)
    entry.caution = caution
  end

  -- The Rhino chargeChase s after its run: it drops back out of sight, so that it goes back to the pool and comes at
  -- the player again (pool.check()); in 0.7.0 tests a Rhino that kept up chased for 3 minutes after one run. Not
  -- while the player is slow (it helps to stop it then: from 50 km/h, until below 35, as a test car driving at 50
  -- turned it on and off 18 times in 45 s) or the unit is driven; no ram, block or tactic meanwhile. Logged once a run.
  local fallback = entry.chargedAt and elapsed - entry.chargedAt > DRIVE.chargeChase
    and speed >= (entry.fallback and 35 or 50) and not entry.drive or nil
  if fallback and entry.fallbackLogged ~= entry.chargedAt then
    entry.fallbackLogged = entry.chargedAt
    ac.log(string.format('[Pursuit] rhino-fallback car=%d gap=%.0f speed=%.0f player=%.0f', entry.index, gap,
      car.speedKmh, speed))
  end
  entry.fallback = fallback

  local approach = entry.drive and entry.drive.mode == 'ram' and entry.drive.phase == 'approach'
  -- A unit about to turn round brakes on its line first; the AI does the braking (see driveTurn()).
  local turnBrake = entry.drive and entry.drive.mode == 'turn' and entry.drive.phase == 'brake'
  if entry.drive and not approach and not turnBrake then
    entry.role = entry.drive.kind or DRIVE_ROLE[entry.drive.mode] or 'chase'
    physics.setAIStopCounter(entry.index, 0)
    entry.braking = false
    physics.setAITopSpeed(entry.index, 1e9)
    physics.setAIPitStopRequest(entry.index, false)
    physics.preventAIFromRetiring(entry.index)
    return hold
  end

  local targetSpeed, targetOffset = 1e9, 0
  local role, forceLine, brake, assist = 'chase', false, hold, 0
  local tactical = entry.tacticRole
  local tacticName = currentTactic and currentTactic.name

  if turnBrake then
    role, targetSpeed, brake = 'turn', 0, true
    targetOffset = entry.lateral or entry.offset
  elseif entry.charge then
    -- The Rhino on its run (see pool.charge()): into the player's lane at chargeSpeed, holding its line (the AI
    -- ignores other cars then), and no braking for the player; the lane is fixed for the last chargeCommit m.
    local run = entry.charge
    if not run.lane or gap > DRIVE.chargeCommit then run.lane = projectedLane end
    role, forceLine = 'rhino', true
    targetOffset = run.lane
    targetSpeed = DRIVE.chargeSpeed
    if entry.distance < (run.closest or math.huge) then run.closest = entry.distance end
  elseif entry.fallback then
    -- Dropping back. One still ahead of the player (a run cut short when the player left the AI line ends there)
    -- first makes way (see makeWay()), as units ahead of a Rhino on its run do: in a 0.7.0 test one slowing in its
    -- lane kept the test car behind it at 50 km/h for 45 s.
    role = 'fallback'
    if gap > 3 then
      forceLine = true
      targetOffset, targetSpeed, brake = makeWay(entry, car, gap, lane, speed, brake)
    else
      targetOffset = entry.offset
      targetSpeed = clamp(speed - DRIVE.fallbackSpeed, 25, 395)
      brake = brake or car.speedKmh > targetSpeed + 15
    end
  elseif entry.heading and (entry.lineSign or 1) ~= trackDirectionSign then
    -- Coming back for a slow player, against the chase (see updateHeading()): into its lane while it stands,
    -- stopping 12 m in front of it; once it moves off, to the far side of the road, slowly, so it can pass. (Up to
    -- 35 km/h in the lane, as first written, two units stood nose to nose with a player that set off again and it
    -- could not get by, nor reach the speed that would have moved them.)
    role = 'return'
    entry.yielding = speed >= (entry.yielding and 4 or 8)
    if not entry.yielding then
      -- Short of a police car in the way as well (see policeAhead()): in a 0.6.0 test one unit coming back pushed
      -- the unit blocking ahead of the stopped player back onto it, and a second ran into the first at 19 km/h. The
      -- line is held all the way (the AI's own caution braked a unit to a stop again and again 240 m out).
      local stop, inWay = gap - 14, entry.policeAhead and entry.followed
      local keep = inWay and (entry.halfLength or 2.3) + (inWay.halfLength or 2.3) + 4
      -- Another unit still on its way back is followed 30 m back, at its speed (see returningAhead()).
      local onItsWay = inWay and inWay.heading and inWay.gap > 20
      if inWay and not onItsWay then stop = math.min(stop, entry.policeAhead - keep) end
      targetOffset, forceLine = lane, true
      targetSpeed = stop < 0 and 0 or clamp((stop + 2) * 1.2, 8, 130)
      brake = brake or stop < -2 or car.speedKmh > targetSpeed + 14
      if onItsWay then
        local room, lead = entry.policeAhead - keep - 30, inWay.car.speedKmh
        targetSpeed = math.min(targetSpeed, lead + math.sqrt(10 * math.max(room, 0)) * 3.6)
        brake = brake or (room < 0 and car.speedKmh > lead + 3)
      end
      -- With the player standing, AC's AI coming back often keeps to 20% throttle: in 0.6.0 tests one unit crawled
      -- at 5 km/h for 40 s, another took 10 s to reach 30 km/h, and both took full throttle the moment the test car
      -- moved again. Its throttle is topped up then, until it is within 10 km/h of the speed it should go.
      local creeping = entry.assisted or car.gas < 0.3
      if not brake and car.brake < 0.05 and creeping and car.speedKmh < targetSpeed - (entry.assisted and 10 or 20) then
        assist = clamp((targetSpeed - car.speedKmh) / 50, 0.35, 0.9)
      end
    else
      targetOffset, forceLine = lane > 0 and -9 or 9, true
      targetSpeed = clamp(gap * 0.35, 10, 50)
      brake = car.speedKmh > targetSpeed + 14
    end
  elseif entry.returnWait then
    -- Waiting to come back after another unit (see updateHeading()): it stands where it is.
    targetSpeed, brake = 0, brake or car.speedKmh > 3
  elseif route.offRoute then
    -- The player left the AI line: units behind race to where the player left it, units ahead hold back.
    targetOffset = 0
    if entry.splineValid and gap > 15 then
      targetSpeed = clamp(60 - gap * 0.1, 25, 60)
      brake = car.speedKmh > targetSpeed + 15
    elseif justLeftRoute() and entry.distance < 80 then
      -- Close behind a player that has only just left the line: no racing after it into whatever it hit.
      targetSpeed = clamp(speed + 10, 40, 400)
      brake = car.speedKmh > targetSpeed + 15
    end
  elseif approach then
    -- Ram approach: into the player's lane, closing at up to 45 km/h and less the nearer it gets. The AI still
    -- brakes for bends.
    role, forceLine = 'ram', true
    targetOffset = projectedLane
    targetSpeed = clamp(speed + clamp((entry.distance - 6) * 1.1, 12, 45), 40, 395)
  elseif pool.charging and entry.onRoad and gap > -30 and (entry.distance < 300 or gap < (pool.charging.gap or 0)) then
    -- The Rhino is on its way (see pool.charge()): units ahead of the player leave its lane for the far side and drop
    -- back behind it, units level with it or just behind do not pass it (see makeWay()). Within 300 m of the player,
    -- and since 0.8.1 any unit between the player and the Rhino: one sent ahead (pool.ahead()) is often further off,
    -- and kept its lane would meet the Rhino head-on.
    role, forceLine = 'yield', true
    targetOffset, targetSpeed, brake = makeWay(entry, car, gap, lane, speed, brake)
  elseif gap > 3 and entry.onRoad and deploy.active and deploy.active.kind == 'roadblock' then
    -- A roadblock is set ahead (see deploy.update()): units ahead of the player block no more but make way as for
    -- the Rhino, seeing other cars. Holding the line (blocks and tactics ignore other cars), one blocking ahead in a
    -- 0.7.0 test drove into a parked roadblock unit at 45 km/h and pushed it 2 m.
    role = 'yield'
    targetOffset, targetSpeed, brake = makeWay(entry, car, gap, lane, speed, brake)
  elseif tactical and (tacticName == 'roadblock' or tacticName == 'spikes') then
    local spikes = tacticName == 'spikes'
    role, forceLine = spikes and '钉刺带' or '路障', true
    local side = tactical == 'primary' and -1 or 1
    local partner = tactical == 'primary' and currentTactic.secondary or currentTactic.primary
    local spacingCorrection = clamp((partner.gap - gap) * 0.7, -15, 15)
    targetOffset = projectedLane + side * (spikes and 2.5 or 2.6)
    local formationSpeed = clamp(speed * (spikes and 0.76 or 0.68), 58, 125)
    targetSpeed = formationSpeed + spacingCorrection
    brake = car.speedKmh > targetSpeed + 10
  elseif tacticName == 'box' and tactical == 'primary' then
    role, forceLine = '包夹前车', true
    targetOffset = projectedLane + (entry.kind == 'rhino' and 1.65 or -1.65)
    targetSpeed = clamp(speed - 9, 48, 260)
    brake = car.speedKmh > targetSpeed + 9
  elseif tacticName == 'box' and tactical == 'secondary' then
    role, forceLine = '包夹后车', true
    targetOffset = projectedLane + 1.9
    targetSpeed = clamp(speed + 30 + pool.speedOf(entry), 80, 360)
  elseif tacticName == 'rhino' and tactical == 'primary' then
    role, forceLine = '犀牛拦截', true
    targetOffset = projectedLane
    targetSpeed = clamp(speed + (gap > 0 and -15 or 30), 64, 330)
    brake = gap > 10 and car.speedKmh > targetSpeed + 10
  elseif tacticName == 'pit' and tactical == 'primary' then
    role = 'pass'
    targetOffset = passingOffset(entry, lane)
    targetSpeed = clamp(speed - (gap + 5) * 2.5, 50, 395)
  elseif entry == blocker then
    role, forceLine = 'block', true
    targetOffset = gap > 4 and projectedLane or entry.offset
    local gapPenalty = clamp((gap - 16) * 0.40, 0, 23)
    targetSpeed = speed >= 24 and clamp(speed - 12 - gapPenalty, 39, 340) or 13
    brake = brake or car.speedKmh > targetSpeed + 13
  elseif speed < 27 and sameRoad and gap > 3 then
    -- Ahead of a slow player: no faster than the player, so it does not drive off (0.5.1 gave units ahead the
    -- closing speed meant for those behind and they left the player standing). Further ahead they come back.
    targetOffset = lane * 0.65
    targetSpeed = math.max(0, speed - 3)
    brake = brake or car.speedKmh > speed + 8
  elseif speed < 27 and sameRoad then
    targetOffset = lane * 0.65
    local closing = math.max(0, (car.speedKmh - speed) / 3.6)
    local brakingDistance = 6 + closing * 0.65 + closing * closing / 9
    targetSpeed = clamp(speed + math.max(9, (math.abs(gap) - 7) * 2.3), 12, 100)
    brake = brake or (gap < -3 and -gap < brakingDistance and closing > 2)
  elseif sameRoad and speed >= 28 and gap < BLOCK_ENTER_GAP then
    if car.speedKmh >= 46 and gap > -28 then
      role = 'pass'
      targetOffset = passingOffset(entry, lane)
      targetSpeed = clamp(speed + 40 + pool.speedOf(entry), 85, 395)
    else
      local catchUp = clamp((-gap - 25) * 0.15, 0, 40)
      targetSpeed = clamp(speed + 30 + pool.speedOf(entry) + catchUp, 90, 395)
    end
  elseif entry.onRoad and gap <= -BLOCK_ENTER_GAP and gap > -BLOCK_RANGE then
    local catchUp = clamp((-gap - 25) * 0.12, 0, 50)
    targetSpeed = clamp(speed + 30 + pool.speedOf(entry) + catchUp, 90, 395)
  elseif gap >= BLOCK_ENTER_GAP and gap < 2 * BLOCK_RANGE then
    -- Ahead of a player that has slowed right down they wait for it, rather than drive on at 40 km/h.
    targetSpeed = clamp(speed + 8 - math.max(0, gap - 75) * 0.28, route.slowFor > 0 and 12 or 40, 390)
  end
  if role ~= 'pass' then entry.passSide = 0 end

  local maxStep = (forceLine and 8 or 5) * dt
  -- Faster cars keep further from the edges: pinned to an edge at speed, they met the walls on C1.
  local margin = clamp((car.speedKmh - 80) / 80, 0, 1) * DRIVE.edgeMargin
  local minOffset, maxOffset = -roadLimit(entry.sides.x, margin), roadLimit(entry.sides.y, margin)
  targetOffset = clamp(targetOffset, minOffset, maxOffset)
  if role == 'pass' then forceLine = math.abs(targetOffset - lane) >= 2.05 end
  -- Another police car ahead in the lane: the AI sees other cars again (a held line, forceLine, tells it to ignore
  -- them, so the caution above did nothing), and once close it is no faster than that car than it can still brake
  -- away. In 0.6.0 tests units passing the player held their line into the unit blocking ahead of it.
  local followed = role ~= 'return' and role ~= 'rhino' and entry.policeAhead and entry.followed
  if followed and followed.car then
    forceLine = false
    local ahead = followed.car.speedKmh
    if ahead > 20 then
      local room = entry.policeAhead - (entry.halfLength or 2.3) - (followed.halfLength or 2.3) - 4
      targetSpeed = math.min(targetSpeed, ahead + math.sqrt(10 * math.max(room, 0)) * 3.6)
      brake = brake or (room < 2 and car.speedKmh > ahead + 5)
    end
  end
  entry.offset = clamp(entry.offset + clamp(targetOffset - entry.offset, -maxStep, maxStep), minOffset, maxOffset)

  -- AC's AI stops and waits after an incident; the police only stop when the mode asks them to.
  physics.setAIStopCounter(entry.index, brake and 0.17 or 0)
  entry.braking, entry.role = brake, role

  physics.setAITopSpeed(entry.index, targetSpeed)
  physics.setAISplineAbsoluteOffset(entry.index, (entry.lineSign or 1) * entry.offset, forceLine)
  releaseSteering(entry)
  local stalledInGear = (entry.stalledFor or 0) > 1 and car.gear ~= 1
  if entry.onRoad and not brake and (car.gear == 0 or stalledInGear) and elapsed >= (entry.tryGearAt or 0) then
    if stalledInGear then physics.setAIStopCounter(entry.index, 0) end
    physics.engageGear(entry.index, gearForSpeed(car, car.speedKmh))
    entry.tryGearAt = elapsed + 0.6
  end
  physics.setAIPitStopRequest(entry.index, false)
  physics.preventAIFromRetiring(entry.index)
  assistThrottle(entry, assist)
  return hold
end

local function triggerSpikeStrip(player, lane)
  if not currentTactic or currentTactic.name ~= 'spikes' or currentTactic.triggered then return end
  local first, second = currentTactic.primary, currentTactic.secondary
  if not first.distance or not second.distance or not first.sameLevel or not second.sameLevel
      or math.abs(first.gap - second.gap) > 10 then return end
  local crossing = (math.abs(first.gap) < 6 and first.distance < 9)
    or (math.abs(second.gap) < 6 and second.distance < 9)
  local spansLane = (first.lateral - lane) * (second.lateral - lane) <= 0
    and math.abs(first.lateral - second.lateral) >= 3.4
  if crossing and spansLane and player.speedKmh > 55 then
    physics.setGripDecrease(0, ac.Wheel.All, SPIKE_GRIP_DECREASE)
    spikeGripUntil = elapsed + SPIKE_DURATION
    currentTactic.triggered = true
    contactFlashUntil = elapsed + 1.2
    notice = '钉刺带接触车辆'
    ac.log(string.format('[Pursuit] spike-hit speed=%.0f loss=%.2f seconds=%.2f',
      player.speedKmh, SPIKE_GRIP_DECREASE, SPIKE_DURATION))
  end
end

local function finish(result, message)
  if attacker then finishContact(false) end
  if currentTactic then endTactic() end
  if spikeGripUntil > elapsed then
    physics.setGripDecrease(0, ac.Wheel.All, 0)
    spikeGripUntil = 0
  end
  for _, entry in ipairs(opponents) do
    releaseDrive(entry)
    if entry.braking then physics.setAIStopCounter(entry.index, 0) end
    physics.setAITopSpeed(entry.index, 1e9)
    physics.setAISplineAbsoluteOffset(entry.index, 0, false)
    physics.setAICaution(entry.index, 1)
    physics.setAILevel(entry.index, math.max(0, entry.originalLevel))
    physics.setAIAggression(entry.index, math.max(0, entry.originalAggression))
    physics.setExtraAIGrip(entry.index, 1.2)
    -- Sirens stop either way; light bars stay on at a stop and go dark once the target is lost.
    entry.sirenOn = false
    entry.lightsWanted = result == 'captured'
  end
  state, status = result, message
  route.endedAt = elapsed
  ac.log(string.format('[Pursuit] %s rams=%d ram-hits=%d pit-hits=%d contacts=%d unstuck=%d rejoins=%d walls=%d bumps=%d slides=%d',
    result, route.rams, route.ramHits, route.pitHits, route.hits, route.unstuck, route.rejoins, route.walls, route.bumps,
    route.slides))
end

-- ---------------------------------------------------------------------------------------------
-- Light bars, sirens and strobes.

local SIREN_FILES = {wail = 'siren_wail.wav', yelp = 'siren_yelp.wav'}
local sirenOrder = {}
local sirenCheck = {}

local function sirenEvent(entry, key, file)
  local event = entry[key]
  if event == nil then
    local ok, created = pcall(ac.AudioEvent.fromFile, {
      filename = __dirname .. '/audio/' .. file,
      use3D = true,
      loop = true,
      minDistance = DRIVE.sirenNear,
      maxDistance = 900,
      dopplerEffect = 0.9
    }, true)
    event = ok and created and created:isValid() and created or false
    if event then
      -- Position comes from placeSiren() every frame, in world coordinates.
      event:setVolumeMultipliers(DRIVE.sirenCabin, 1, 1)
      event.pitch = entry.sirenPitch
      event.volume = 0
    else
      ac.warn(string.format('[Pursuit] siren unavailable car=%d file=%s: %s', entry.index, file, tostring(created)))
    end
    entry[key] = event
  end
  return event or nil
end

-- Puts a siren on its car's roof, with the car's heading and velocity (for the doppler effect). 0.5.0 used
-- `linkTo(carIndex)` and a local offset instead; the raw transform then holds only that offset, so the self-check
-- below could not see where the sound was.
local function placeSiren(entry, event, car)
  local at = entry.sirenPosition
  if not at then
    at = vec3()
    entry.sirenPosition = at
  end
  at:set(car.position):addScaled(car.up, 1.3):addScaled(car.look, 0.3)
  event:setPosition(at, car.look, car.up, car.velocity)
end

local function fadeSiren(entry, car, key, levelKey, startedKey, file, target, dt)
  local level = entry[levelKey] or 0
  level = level + clamp(target - level, -dt * 2.5, dt * 2.5)
  entry[levelKey] = level
  local event = entry[key]
  if level > 0.001 then
    event = sirenEvent(entry, key, file)
    if event then
      if car then placeSiren(entry, event, car) end
      event.volume = level * DRIVE.sirenVolume
      -- Started once, then only faded (see stopSirens()). 0.5.0 called `start()` only when `isPlaying()` was false,
      -- which it never is for a file event, so its sirens never started. `resume()` follows `start()` because
      -- CSP's own Mumble app starts its file events with `resume()`.
      if not entry[startedKey] then
        entry[startedKey] = true
        event:start()
        event:resume()
        event:seek((entry.index * 1.37) % 4)
      end
    end
  elseif event then
    event.volume = 0
  end
end

local function createStrobes(entry)
  local car = entry.car or ac.getCar(entry.index)
  if not car then return end
  local ok, node = pcall(ac.findNodes, 'carRoot:' .. entry.index)
  if not ok or not node then return end
  local front = car.aabbCenter.z + car.aabbSize.z * 0.5 - 0.15
  local height = car.aabbCenter.y + car.aabbSize.y * 0.05
  entry.strobeLights = {}
  for side = -1, 1, 2 do
    local light = ac.LightSource(ac.LightType.Regular)
    light:linkTo(node)
    light.position = vec3(side * 0.42, height, front)
    light.direction = vec3(0, 0, 1)
    light.spot = 160
    light.spotSharpness = 0.2
    light.range = 16
    light.fadeAt = 300
    light.fadeSmooth = 60
    light.shadows = false
    light.showInReflections = false
    light.color = rgb(0, 0, 0)
    entry.strobeLights[#entry.strobeLights + 1] = {light = light, red = side < 0}
  end
end

local strobeOff, strobeRed, strobeBlue = rgb(0, 0, 0), rgb(22, 0.6, 0.3), rgb(0.4, 2, 26)

local function updateStrobes(entry, active)
  if not entry.strobes then return end
  if active and not entry.strobeLights and entry.car and entry.car.distanceToCamera < 400 then createStrobes(entry) end
  if not entry.strobeLights then return end
  local phase = (equipmentClock * 2 + entry.index * 0.13) % 1
  local redOn = active and (phase < 0.08 or (phase > 0.16 and phase < 0.24))
  local blueOn = active and ((phase > 0.5 and phase < 0.58) or (phase > 0.66 and phase < 0.74))
  for _, strobe in ipairs(entry.strobeLights) do
    local on = strobe.red and redOn or (not strobe.red and blueOn)
    strobe.light.color = on and (strobe.red and strobeRed or strobeBlue) or strobeOff
  end
end

local function updateEquipment(dt)
  if #opponents == 0 then return end
  local paused = sim.isPaused or sim.isInMainMenu or sim.isReplayActive
  local pursuing = state == 'active' and not paused

  for index, entry in ipairs(opponents) do
    sirenOrder[index] = entry
    local car = entry.car or ac.getCar(entry.index)
    entry.cameraDistance = car and car.distanceToCamera or math.huge
  end
  for index = #opponents + 1, #sirenOrder do sirenOrder[index] = nil end
  table.sort(sirenOrder, function (a, b) return a.cameraDistance < b.cameraDistance end)

  for rank, entry in ipairs(sirenOrder) do
    if paused then
      stopSirens(entry)
    else
      local audible = entry.sirenOn and elapsed >= (entry.sirenStartAt or 0)
        and rank <= DRIVE.sirenVoices and entry.cameraDistance < 900
      local yelp = audible and entry.sirenMode == 'yelp'
      local car = entry.car or ac.getCar(entry.index)
      fadeSiren(entry, car, 'sirenWail', 'wailLevel', 'wailStarted', SIREN_FILES.wail, (audible and not yelp) and 1 or 0, dt)
      fadeSiren(entry, car, 'sirenYelp', 'yelpLevel', 'yelpStarted', SIREN_FILES.yelp, yelp and 1 or 0, dt)
    end
    updateStrobes(entry, entry.lightsWanted and not paused and (pursuing or state == 'captured'))
    if entry.strobes and entry.lightsWanted and pursuing and entry.cameraDistance < 300
        and equipmentClock >= (entry.flashAt or 0) then
      entry.flashAt = equipmentClock + 0.7
      withTargetCar(entry.index, ac.flashLights)
    end
    if entry.lightsWanted ~= nil and (entry.lightsOn ~= entry.lightsWanted or equipmentClock >= (entry.lightsCheckAt or 0)) then
      entry.lightsCheckAt = equipmentClock + 2
      if entry.lightsOn ~= entry.lightsWanted or not lightsMatch(entry, entry.lightsWanted) then
        switchLights(entry, entry.lightsWanted)
        if entry.lightsWanted and not entry.lightsLogged then
          entry.lightsLogged, entry.lightsVerifyAt = true, equipmentClock + 3
          ac.log(string.format('[Pursuit] lights car=%d switches=%s state=%s', entry.index,
            table.concat(entry.lightSwitches, ','), tostring(lightsMatch(entry, true))))
        end
      end
    end
    -- Switch and hazard states can lag the request by a frame: log the settled state once.
    if entry.lightsVerifyAt and equipmentClock >= entry.lightsVerifyAt then
      entry.lightsVerifyAt = nil
      ac.log(string.format('[Pursuit] lights-check car=%d on=%s', entry.index, tostring(lightsMatch(entry, true))))
    end
  end

  -- Once per chase: is every audible siren on its car and unpaused? (`isWithinRange()` returns the event itself
  -- here, not a boolean, and `isPlaying()` is true even for a siren that never started.)
  if pursuing and not sirenCheck.done then
    sirenCheck.at = sirenCheck.at or equipmentClock + 6
    if equipmentClock >= sirenCheck.at then
      sirenCheck.done = true
      local audible, onCar, paused, nearest = 0, 0, 0, math.huge
      for _, entry in ipairs(opponents) do
        local car = entry.car or ac.getCar(entry.index)
        for _, key in ipairs({'sirenWail', 'sirenYelp'}) do
          local event = entry[key]
          if event and car and event.volume > 0.01 then
            audible = audible + 1
            if event:getTransformationRaw().position:distance(car.position) < 5 then onCar = onCar + 1 end
            if event:isPaused() then paused = paused + 1 end
            nearest = math.min(nearest, entry.cameraDistance or math.huge)
          end
        end
      end
      ac.log(string.format('[Pursuit] siren-check audible=%d on-car=%d paused=%d nearest=%.0f', audible, onCar, paused,
        nearest))
    end
  end
end

-- ---------------------------------------------------------------------------------------------
-- Main loop.


-- Catch-up assist: a modest extra push for police cars far behind, only on straights and under throttle.
-- Police chasing from behind get a little more drive than their engines give (more the further back they are),
-- so a fast car cannot simply drive away from them. Within 60 m of the player a unit has to be at its height (3 m)
-- and 10 m behind it along its heading. Further back (0.8.0) the track decides: on the road, behind the player along
-- the AI line and heading its way. Height and the player's heading held the push back from units 200 m behind on
-- the hills of Imola and C1 and round bends: with the faster test car (GT-R) units over 100 m back at levels 3-5 had
-- it 1% of the time on Imola and 7% on C1, fell 150-200 m behind and rammed no more ('gtr-pool2', 'gtr-c1-pool1').
-- entry.boostWhy is what held the push back this frame, or 'push' (for tests).
local function boostUnit(entry, player, dt)
  local car = entry.car
  local why
  if not entry.mass or car.speedKmh < 35 then
    why = 'slow'
  elseif entry.fallback then
    why = 'fallback'
  elseif entry.distance > 60 then
    if not (entry.splineValid and entry.onRoad) then
      why = 'road'
    elseif entry.gap > -10 or car.look:dot(trackDirection(entry.progress)) < 0.5 then
      why = 'front'
    end
  elseif not entry.sameLevel then
    why = 'level'
  elseif (car.position - player.position):dot(player.look) > -10 then
    why = 'front'
  end
  if not why then
    if car.speedKmh > player.speedKmh + 60 then
      why = 'fast'
    elseif car.brake > 0.05 or car.gas < 0.55 then
      why = 'gas'
    elseif entry.policeAhead then
      -- Not into another police car ahead (see policeAhead()).
      why = 'ahead'
    elseif entry.splineValid and math.abs(entry.trackX or 0) > DRIVE.attackEdge then
      -- Nor near the road edge, as for attackers (assistAttack()). Once units far back got the push on C1, the Rhino
      -- chasing after its run was pushed along the wall: 27 contacts in 6 spells against 8 in 6 ('gtr-c1-pool2').
      why = 'edge'
    elseif math.abs(car.localAngularVelocity.y) * car.speedMs > DRIVE.pushCornering then
      -- Not while cornering: extra drive mid-bend pushes a car wide.
      why = 'corner'
    elseif car.velocity:dot(car.look) < car.speedMs * 0.97 then
      why = 'slip'
    end
  end
  entry.boostWhy = why or 'push'
  if why then return end
  local far = clamp((entry.distance - 70) / 280, 0, 1)
  pushUnit(entry, DRIVE.chaseAccel + far * (DRIVE.boostAccel - DRIVE.chaseAccel), dt)
end

-- Close-quarters assist: a rammer or PIT car that is flat out but not closing in gets extra drive, so police can
-- reach a car that accelerates as hard as they do instead of sitting a few metres behind it.
local function assistAttack(entry, player, dt)
  local car, drive = entry.car, entry.drive
  if not entry.mass or car.speedKmh < 30 or car.brake > 0.05 or car.gas < 0.6 then return end
  if entry.policeAhead and entry.policeAhead < 20 then return end
  if entry.splineValid and math.abs(entry.trackX or 0) > DRIVE.attackEdge then return end
  -- Rammers get no push in bends. PIT cars do: they work alongside the player at its own speed.
  if drive.mode == 'ram' and math.abs(car.localAngularVelocity.y) * car.speedMs > DRIVE.pushCornering then return end
  if car.speedKmh > player.speedKmh + 45 or car.velocity:dot(car.look) < car.speedMs * 0.95 then return end
  local relative = car.position - player.position
  local along = relative:dot(player.look)
  local closing, wanted
  if drive.mode == 'ram' then
    if along > 0 then return end
    local distance = math.max(relative:length(), 0.1)
    closing = -(car.velocity - player.velocity):dot(relative) / distance
    wanted = clamp(distance * 0.35, 3.5, 10)
  else
    local targetAlong = -(1.0 + (entry.halfLength or 2.3))
    if drive.phase == 'align' and along > targetAlong + 0.5 then return end
    closing = (car.velocity - player.velocity):dot(player.look)
    wanted = drive.phase == 'hook' and 3 or clamp((targetAlong - along) * 0.6, 1, 8)
  end
  local strength = clamp((wanted - closing) * 1.5, 0, DRIVE.attackAccel)
  if strength > 0.05 then pushUnit(entry, strength, dt) end
end

-- A unit sent ahead stands on its brakes with first gear in, ready to go. (AC's own parked state,
-- physics.setAINoInput(), leaves a car in neutral for good once it lets go: in 0.6.0 tests on Imola every released
-- unit stood revving in neutral, and neither its AI nor engageGear() nor placing it again at speed changed that.)
local function driveParked(entry)
  applyDrive(entry, 0, 0, 1, 1)
  if entry.controls then entry.controls.handbrake = 1 end
  physics.setAIStopCounter(entry.index, 0)
end

local function driveUnits(dt)
  local player = ac.getCar(0)
  if not player then return end
  for _, entry in ipairs(opponents) do
    local drive = entry.drive
    entry.pushNow = 0
    if drive and drive.mode == 'external' then
      -- Driven by a test script: leave the car alone.
    elseif drive and entry.car then
      local mode = drive.mode
      if mode == 'launch' then
        driveLaunch(entry)
      elseif mode == 'park' then
        driveParked(entry)
      elseif not entry.distance then
        -- Not sampled this step (just placed): keep the previous inputs.
      elseif mode == 'ram' then
        driveRam(entry, player)
      elseif mode == 'pit' then
        drivePit(entry, player)
      elseif mode == 'trail' then
        driveTrail(entry, player, dt)
      elseif mode == 'unstuck' then
        driveUnstuck(entry, dt)
      elseif mode == 'turn' then
        driveTurn(entry, dt)
      end
      if entry.drive and mode ~= 'unstuck' and mode ~= 'turn' and entry.driven then gearAssist(entry, dt) end
    elseif entry.car then
      vehicleGeometry(entry)
    end
    -- Parked cars put their gear in themselves (driveParked()).
    if entry.car and not (drive and (drive.mode == 'external' or drive.mode == 'park')) then holdForGear(entry, dt) end
    if entry.distance and entry.car then
      local mode = entry.drive and entry.drive.mode
      if not mode or (mode == 'trail' and hasTrackSpline) then
        boostUnit(entry, player, dt)
      elseif mode == 'ram' or mode == 'pit' then
        assistAttack(entry, player, dt)
      end
    end
  end
end

-- ---------------------------------------------------------------------------------------------
-- Units sent ahead (0.6.0; from the pool since 0.7.0, before that units far behind were taken off the road). A unit
-- comes out of the pool deployNear-deployFar m ahead of the player, at a spot out of view on a stretch the player
-- sees coming, and stands there on its brakes (see driveParked()). Across the road it is a roadblock: one car, or two in
-- a V when one car would leave more than deploySecond m beyond the deployGap m kept open. Every third time, or when a
-- wide road needs two cars and only one is free, the unit waits at the roadside instead and pulls out as the player
-- comes by. A roadblock lets its cars go once the player is past; any parked unit also goes when the chase turns
-- round, after two minutes, or once the player has been off the AI line for 8 s.
-- (Functions of `deploy` and `reverse` rather than locals: the main chunk is close to Lua's 200-local limit.)

-- Room beside the AI line at `at` towards `side` (-1 or 1): the line's own side width, cut short by a wall in the way.
-- The ray runs 0.8 m above the road surface out to the edge, so a banked road does not count as a wall.
-- True when the track hides a car anywhere across the road at `center` from the camera: the rays to 2.6 m above the
-- road (an SUV's roof and light bar, its origin riding ~0.6 m up) in the middle and 1 m in from either edge, and
-- 2.5 m either way along the road in the middle (nose and tail), all end on the track's physics mesh (the ground on a
-- crest, walls, a bridge). Trees and buildings that are not part of it hide nothing here, so a spot behind them counts
-- as seen; a wall that has physics but nothing drawn would count as hiding it. (0.7.0 first cast three rays to
-- 2.3 m: on C1 the test saw the roof of a Rhino put down behind a crest.) The rays are cast from the camera and from
-- where it will be 0.2 s on, following the player: the frame after a car is put down comes some 90 ms later (see
-- deploy.inView()), and on C1 the test, looking then from 3.6 m further on at 134 km/h, saw over a wall.
deploy.ray = vec3()

-- In the camera's view, with a margin round `position` of 0.1 rad (~6 deg) at any distance, or `radius` m if more.
-- A car put down out of view has to stay out of it in the next frame, which comes some 90 ms later (the move stalls
-- the game), the camera having turned meanwhile: on C1 (0.7.0, c1-pool4) a Rhino site out of view by a 14 m sphere,
-- 1.8 deg at 450 m, was in it when the test looked 94 ms later.
function deploy.inView(position, radius)
  return ac.isVisibleInMainCamera(position, math.max(radius, 0.1 * position:distance(sim.cameraPosition)), false)
end

function deploy.hidden(center, across, minus, plus)
  local ray = deploy.ray
  for look = 1, 2 do
    local eye = look == 1 and sim.cameraPosition or sim.cameraPosition + ac.getCar(0).velocity * 0.2
    for step = 1, 5 do
      local lateral = step == 1 and 1 - minus or step == 2 and plus - 1 or 0
      local along = step == 4 and 2.5 or step == 5 and -2.5 or 0
      ray:set(center.x + across.x * lateral + across.z * along - eye.x, center.y + 2.6 - eye.y,
        center.z + across.z * lateral - across.x * along - eye.z)
      local length = ray:length()
      if physics.raycastTrack(eye, ray:scale(1 / length), length - 1) < 0 then return false end
    end
  end
  return true
end

function deploy.room(at, center, side, width)
  local edge = ac.trackCoordinateToWorld(vec3(side, 0, at))
  local from = vec3(center.x, center.y + 0.8, center.z)
  local direction = vec3(edge.x, edge.y + 0.8, edge.z):sub(from)
  local length = direction:length()
  if length < 0.5 then return width end
  local hit = physics.raycastTrack(from, direction:scale(1 / length), length + 0.6)
  return hit >= 0 and math.min(width, hit - 0.3) or width
end

-- A spot deployNear-deployFar m ahead of the player (or `near`-`far` m), or nil: out of the camera's view, no sharp
-- bend in the 150 m before it (the player sees it coming) nor at it, 6 m wide or more, and clear of other cars.
-- `hidden` also takes a spot in the view but hidden behind the track (see deploy.hidden()): isVisibleInMainCamera()
-- looks at the view only, and the road far ahead is often right in it (0.7.0, Imola: the Rhino found no spot
-- 450-800 m ahead for 18 s at 70-120 km/h). Such a site has `hidden` set.
function deploy.site(player, progress, near, far, hidden)
  for distance = near or DRIVE.deployNear, far or DRIVE.deployFar, 40 do
    local at = progressAt(progress, distance)
    local before, entering, leaving = at and progressAt(at, -150), at and progressAt(at, -25), at and progressAt(at, 25)
    if not (before and entering and leaving) then return nil end
    local direction = trackDirection(at)
    if direction:dot(trackDirection(before)) > 0.77 and trackDirection(entering):dot(trackDirection(leaving)) > 0.94 then
      local center, across = roadFrame(at, direction)
      local clear = center:distance(player.position) > 250
      local inView = clear and deploy.inView(center, 14)
      if inView and not hidden then clear = false end
      for _, entry in ipairs(opponents) do
        if clear and entry.car and entry.car.position:distance(center) < 30 then clear = false end
      end
      if clear then
        local sides = ac.getTrackAISplineSides(at)
        local minus, plus = deploy.room(at, center, -1, sides.x), deploy.room(at, center, 1, sides.y)
        if minus + plus >= 6 and not (inView and not deploy.hidden(center, across, minus, plus)) then
          return {progress = at, center = center, across = across, direction = direction, sides = sides,
            minus = minus, plus = plus, distance = distance, hidden = inView or nil}
        end
      end
    end
  end
  return nil
end

-- Parks `entry` at `site`, backed onto side `edge` (-1 or 1) and reaching `extent` m into the road: nose on in the
-- chase's direction, turned towards the middle by the angle at which a car of its length and width spans that much
-- (15° at least, its diagonal's angle at most). A unit that waits parks along the roadside. Returns how far it
-- reaches and its angle in degrees.
function deploy.park(entry, site, edge, extent, block)
  local car = entry.car
  local length = car.aabbSize.z > 2 and car.aabbSize.z or 4.9
  local width = car.aabbSize.x > 1 and car.aabbSize.x or 1.95
  local reach, phi = math.sqrt(length * length + width * width), math.atan2(width, length)
  local angle = 0
  if block.kind ~= 'wait' then
    angle = clamp(math.asin(clamp(extent / reach, 0, 1)) - phi, math.rad(15), math.pi / 2 - phi)
  end
  extent = length * math.sin(angle) + width * math.cos(angle)
  local room = edge > 0 and site.plus or site.minus
  local lateral = edge * math.max(0, room - (block.kind == 'wait' and 0.5 or 0.35) - extent / 2)
  local heading = (site.direction * math.cos(angle) - site.across * (edge * math.sin(angle))):normalize()
  local span = lateral < 0 and site.sides.x or site.sides.y
  local position = groundAt(ac.trackCoordinateToWorld(vec3(span > 0 and lateral / span or 0, 0.25, site.progress)))
  releaseDrive(entry)
  setLine(entry, trackDirectionSign)
  entry.offset = clamp(lateral, -roadLimit(site.sides.x), roadLimit(site.sides.y))
  physics.setAISplineAbsoluteOffset(entry.index, (entry.lineSign or 1) * entry.offset, false)
  physics.setAICarPosition(entry.index, position, heading * aiFacingSign)
  physics.setCarVelocity(entry.index, vec3())
  entry.placed = {direction = heading, speed = 0, position = position:clone(), at = elapsed}
  entry.drive = {mode = 'park', startedAt = elapsed, kind = block.kind}
  entry.parked, entry.heading, entry.distance = block, nil, nil
  entry.stalledFor, entry.stuckFor, entry.needsRecovery, entry.unstuckCycles = 0, 0, false, 0
  return extent, math.deg(angle)
end

function deploy.release(reason)
  local block = deploy.active
  if not block then return end
  deploy.active, deploy.nextAt = nil, elapsed + DRIVE.deployInterval
  for _, entry in ipairs(block.units) do
    if entry.parked == block then
      entry.parked = nil
      entry.sirenOn, entry.lightsWanted, entry.sirenStartAt = true, true, elapsed + 0.1
      physics.setAIStopCounter(entry.index, 0)
      physics.setAITimeToStart(entry.index, 0)
      releaseDrive(entry)
      -- Off after the player, the first metres driven by the mode (the AI pulls away slowly). After the chase turned
      -- round they face the wrong way and turn first (see updateHeading()).
      local car = entry.car
      local at = car and ac.worldCoordinateToTrack(car.position).z
      if at and at >= 0 and (entry.lineSign or 1) == trackDirectionSign and car.look:dot(trackDirection(at)) > 0.2 then
        entry.drive = {mode = 'launch', startedAt = elapsed, speed = 60, untilAt = elapsed + 2, sign = trackDirectionSign}
      end
    end
  end
  if status == block.status then status = route.offRoute and '目标驶离 AI 路线 · 警车沿目标轨迹追踪' or '追击进行中' end
  ac.log(string.format('[Pursuit] roadblock-release kind=%s reason=%s seconds=%.0f', block.kind, reason,
    elapsed - block.at))
  if reason == 'passed' and block.kind == 'roadblock' then pool.addHeat('roadblock', HEAT.gain.roadblock) end
end

function deploy.update(player, progress)
  local block = deploy.active
  if block then
    local gap = progress >= 0 and signedGap(block.progress, progress) or nil
    local reason = gap and gap < (block.kind == 'wait' and 20 or -8) and 'passed'
      or elapsed - block.at > 120 and 'timeout'
      or (route.offRoute and elapsed - (route.offSince or elapsed) > 8) and 'off-route'
      or player.position:distance(block.center) > 1500 and 'far' or nil
    if reason then deploy.release(reason) end
    return
  end
  -- Not while the player is in cooldown (every unit 650 m away): a unit put down ahead would end it. Nor below the
  -- heat level for roadblocks, nor while the Rhino is on its run or due for one (pool.charge()), nor (0.9.0) with a
  -- unit far ahead of the player or sent ahead and not reached (pool.farAhead()), logged every 10 s at most.
  if elapsed < deploy.nextAt or elapsed < (deploy.tryAt or 0) or route.offRoute or progress < 0
      or player.speedKmh < 60 or elapsed - reverse.flippedAt < 8 or clearFor > 0 or pool.heat < HEAT.roadblocks
      or not CONFIG.roadblocks
      or pool.charging or pool.due then return end
  local far = pool.farAhead()
  if far then
    if elapsed >= (deploy.waitLogAt or 0) then
      deploy.waitLogAt = elapsed + 10
      ac.log(string.format('[Pursuit] roadblock-wait reason=ahead car=%d gap=%.0f', far.index, far.gap))
    end
    return
  end
  deploy.tryAt = elapsed + 1
  -- Units waiting in the pool, never one still chasing: one the player left behind went back to the pool first.
  local free = pool.waiting('roadblock')
  if #free == 0 then return end
  -- A spot in view but hidden behind the track will do too (0.8.0, as for the Rhino): with the 6° margin there was
  -- none out of view for 40 s at the start of Imola (0.7.0 'roadblock5').
  local site = deploy.site(player, progress, nil, nil, true)
  if not site then return end
  local width = site.minus + site.plus
  local car = free[1].car
  local length = car.aabbSize.z > 2 and car.aabbSize.z or 4.9
  local carWidth = car.aabbSize.x > 1 and car.aabbSize.x or 1.95
  -- One car spans at most its diagonal; past that the opening grows beyond deployGap.
  local count = width - 0.35 - math.sqrt(length * length + carWidth * carWidth) - DRIVE.deployGap
    > DRIVE.deploySecond and 2 or 1
  deploy.count = deploy.count + 1
  local kind = 'roadblock'
  if deploy.count % 3 == 0 or (count == 2 and #free < 2) then kind, count = 'wait', 1 end
  block = {kind = kind, units = {}, progress = site.progress, center = site.center, at = elapsed,
    status = kind == 'wait' and '前方有警车埋伏' or '前方警车设卡拦截'}
  local edge = deploy.count % 2 == 0 and 1 or -1
  local extent = count == 2 and (width - 0.7 - DRIVE.deployGap) / 2 or width - 0.35 - DRIVE.deployGap
  local parts, covered = {}, 0
  for order = 1, count do
    local entry = free[order]
    local side = order == 1 and edge or -edge
    pool.show(entry)
    local reached, angle = deploy.park(entry, site, side, extent, block)
    -- A roadblock shows its lights, a unit lying in wait nothing; neither sounds its siren before it pulls out.
    entry.sirenOn, entry.lightsWanted = false, kind ~= 'wait'
    covered = covered + reached
    block.units[order] = entry
    parts[order] = string.format('%d:%s%.0f', entry.index, side > 0 and '+' or '-', angle)
  end
  deploy.active = block
  route.roadblocks = route.roadblocks + 1
  status = block.status
  ac.log(string.format('[Pursuit] roadblock-deploy kind=%s cars=%d width=%.1f open=%.1f distance=%.0f s=%.4f units=%s'
    .. ' view=%s', kind, count, width, width - covered - (kind == 'wait' and 0.5 or 0.35 * count), site.distance,
    site.progress, table.concat(parts, ' '), site.hidden and 'hidden' or 'out'))
end

-- ---------------------------------------------------------------------------------------------
-- The chase turns round (0.6.0). A player who turns round on the AI line and drives the other way for flipDelay s
-- takes the chase along: "ahead" and "behind" are measured the other way from then on, and units facing the old way
-- turn round (see updateHeading()). Reversing does not count, only driving nose first. `route.slowFor` counts how
-- long the player has been slower than returnSpeed (units ahead come back, see updateHeading()).
reverse.status = '目标掉头 · 警车调头追击'

function reverse.update(player, progress, dt)
  local onLine = not route.offRoute and progress >= 0
  route.slowFor = (onLine and player.speedKmh < DRIVE.returnSpeed) and route.slowFor + dt or 0
  if status == reverse.status and elapsed - reverse.flippedAt > 6 then status = '追击进行中' end
  if not onLine or not reverse.path then
    reverse.wrongFor = 0
    return
  end
  local direction = trackDirection(progress)
  local against = player.look:dot(direction) < -0.5 and player.velocity:dot(direction) < -DRIVE.flipSpeed / 3.6
  reverse.wrongFor = against and reverse.wrongFor + dt or 0
  if reverse.wrongFor < DRIVE.flipDelay or elapsed - reverse.flippedAt < DRIVE.flipCooldown then return end
  reverse.wrongFor, reverse.flippedAt, reverse.flips = 0, elapsed, reverse.flips + 1
  pool.addHeat('flip', HEAT.gain.flip)
  trackDirectionSign = -trackDirectionSign
  if attacker then finishContact(false) end
  if currentTactic then endTactic() end
  nextTacticAt, blocker, route.slowFor = elapsed + 4, nil, 0
  deploy.release('flip')
  local turning = 0
  for _, entry in ipairs(opponents) do
    local drive = entry.drive
    if drive and drive.mode ~= 'external' and drive.mode ~= 'trail' then
      if drive.mode == 'ram' then
        entry.ramReadyAt = elapsed + DRIVE.ramCooldown
        ac.log(string.format('[Pursuit] ram-end car=%d hits=%d reason=flip', entry.index, drive.hits or 0))
      end
      releaseDrive(entry)
    end
    entry.heading, entry.reblockPending, entry.turnReadyAt = nil, false, nil
    if (entry.lineSign or 1) ~= trackDirectionSign then turning = turning + 1 end
  end
  status = reverse.status
  ac.log(string.format('[Pursuit] chase-reversed sign=%d n=%d speed=%.0f to-turn=%d', trackDirectionSign,
    reverse.flips, player.speedKmh, turning))
end

-- ---------------------------------------------------------------------------------------------
-- The police pool (0.7.0). Every AI car of the session belongs to it; `opponents` are those out on the road. The
-- others wait in their pit boxes, not drawn, without collisions and held at a standstill: ac.disableCar() alone only
-- stops a car being drawn (a 0.7.0 test: the hidden car drove on and the test car ran into it at 100 km/h), and
-- physics.setAINoInput() is not used because a car it had parked never put a gear in again (0.6.0). How many units
-- are out follows the heat level (HEAT). Reinforcements come from behind, out of view, while the chase is on
-- (relocateUnit()), and from heat level 3 on some from ahead (pool.ahead()); roadblocks are set up from the pool
-- (deploy.update()), and the Rhino comes from far ahead (pool.charge()). A unit goes back only out of the camera's
-- view: after recallAfter s at ESCAPE_DISTANCE m or more from the player, or, when it cannot drive on (or is moved
-- ahead, see pool.straggler()), from recallNear m. Nothing near the player vanishes.

-- A car in the pool is also silenced and held on its brakes: whether ac.disableCar() silences it is not known, and
-- in a 0.7.0 test a hidden LX570 began to creep about its pit box at 3 km/h after 38 s with its top speed at 0.
pool.sounds = {'opponents', 'engine', 'transmission', 'tyres', 'surfaces', 'dirt', 'wind'}
function pool.volume(index, value)
  for _, key in ipairs(pool.sounds) do ac.setAudioVolume(key, value, index) end
end

function pool.hide(entry)
  local index = entry.index
  releaseDrive(entry)
  entry.parked, entry.heading, entry.charge, entry.tacticRole = nil, nil, nil, nil
  entry.distance, entry.placed, entry.returnWait, entry.chargedAt, entry.fallback = nil, nil, nil, nil, nil
  entry.aheadAt = nil
  if pool.charging == entry then pool.charging = nil end
  entry.sirenOn, entry.lightsWanted = false, false
  stopSirens(entry)
  updateStrobes(entry, false)
  if entry.lightsOn then switchLights(entry, false) end
  physics.setAITopSpeed(index, 0)
  physics.setAIStopCounter(index, 1e5)
  -- No throttle either (0.10.0): now and then a hidden car still crept along at about 3 km/h in its pit box, top speed
  -- 0 and stop counter set ('v081-gtr-c1-pool1' car 8 after an 'excess' recall, 'v0100r-gtr-pool2' car 8 after a
  -- 'stalled' one, for 23 s).
  physics.setAIThrottleLimit(index, 0)
  physics.teleportCarTo(index, ac.SpawnSet.Pits)
  -- Repaired (0.9.0): with damage on, a unit that broke its engine would come out again unable to drive. Not
  -- physics.resetCarState(), which also sends a car to its pit box (see the test's probe.repair()).
  physics.setCarBodyDamage(index, vec4(0, 0, 0, 0))
  physics.setCarEngineLife(index, 1000)
  physics.setSuspensionDamage(index, ac.Wheel.All, 0)
  entry.playerHitAt, entry.wallReady, entry.wreckCounted, entry.hitEngine = nil, nil, nil, nil
  physics.disableCarCollisions(index, true)
  ac.disableCar(index, true)
  pool.volume(index, 0)
  entry.reserve, entry.hiddenAt = true, elapsed
end

-- Out of the pool, ready to be put down: drawn, solid, free to drive, with its kind's AI settings, lights and siren.
function pool.show(entry)
  local index = entry.index
  ac.disableCar(index, false)
  physics.disableCarCollisions(index, false)
  physics.setAITopSpeed(index, 1e9)
  physics.setAIStopCounter(index, 0)
  physics.setAIThrottleLimit(index, 1)
  pool.volume(index, 1)
  entry.reserve, entry.shownAt, entry.pitGrace = false, elapsed, elapsed + 3
  entry.car = ac.getCar(index)
  entry.level = (UNIT_LEVEL[entry.kind] or UNIT_LEVEL.patrol) + (HEAT.tactics.level[pool.heat] or 0)
  physics.setAILevel(index, entry.level)
  physics.setAIAggression(index, AI_AGGRESSION)
  physics.setExtraAIGrip(index, UNIT_GRIP[entry.kind] or UNIT_GRIP.patrol)
  physics.setAIPitStopRequest(index, false)
  physics.setAICaution(index, AI_CAUTION)
  entry.caution = AI_CAUTION
  entry.lightsWanted, entry.sirenOn, entry.sirenStartAt = true, true, elapsed + 0.2
  entry.stalledFor, entry.stuckFor, entry.needsRecovery, entry.unstuckCycles = 0, 0, false, 0
  entry.lostFor, entry.pitted = 0, false
  opponents[#opponents + 1] = entry
end

-- Replays (0.9.1). ac.disableCar() holds in AC's replay: a car the pool held hidden when the replay opened stayed
-- hidden all through it, even where it chased the player, while the cars out then were drawn as recorded (test
-- 'v091-replay-base3': at three moments of the chase a unit out on the road was not drawn). And after a replay two
-- units the mode had put out in the frame before it opened stayed hidden on the road, collisions on
-- ('v091-replay-base2'). So the mode records, frame by frame, which cars the pool holds and whose lights are on, in a
-- replay stream of its own (pool.recordReplay()). In a replay it hides and draws each car as it was at that frame and
-- flashes its own strobes on the replay's clock (pool.playReplay()); once the replay closes, the pool's cars are
-- hidden again and the others drawn (pool.leaveReplay()). AC calls no script.update() in a replay, only the timers
-- ('v091-replay-base1'), so this runs on one. One byte a car, 0 or 255, read as set above 127: CSP blends stream
-- values between frames. A replay without the stream reads 0, so there every car is drawn and no siren sounds.
-- Sirens (0.9.2; 0.9.1 kept them silent in a replay): a second stream holds which siren each car sounds, wail or
-- yelp, as the chase had it before the voices were shared out. A stream of its own, as CSP finds a stream in a replay
-- by its layout: the first keeps 0.9.1's, so replays saved with 0.9.1 still show their police. The replay's camera
-- is another, so in a replay the DRIVE.sirenVoices units nearest to it within 900 m get their sirens, as in the chase
-- (pool.replaySirens()). They fade on real time (ac.getUI().dt), as quickly in slow motion, and a paused replay
-- (sim.dt 0) is silent, as a paused chase. Leaving the replay silences them, and the chase fades its own back in.
pool.replayCars = ac.ReplayStream({hidden = ac.StructItem.array(ac.StructItem.uint8(), 32),
  lights = ac.StructItem.array(ac.StructItem.uint8(), 32)})
pool.replayTones = ac.ReplayStream({wail = ac.StructItem.array(ac.StructItem.uint8(), 32),
  yelp = ac.StructItem.array(ac.StructItem.uint8(), 32)})
pool.replayShown, pool.replayVoices = {}, {}

function pool.recordReplay()
  local stream, tones = pool.replayCars, pool.replayTones
  if not stream or not tones then return end
  local lit = state == 'active' or state == 'captured'
  for _, entry in ipairs(pool.all) do
    local index = entry.index
    if index < 32 then
      local siren = entry.sirenOn and elapsed >= (entry.sirenStartAt or 0)
      local yelp = siren and entry.sirenMode == 'yelp'
      stream.hidden[index] = entry.reserve and 255 or 0
      stream.lights[index] = lit and entry.lightsWanted and 255 or 0
      tones.wail[index] = siren and not yelp and 255 or 0
      tones.yelp[index] = yelp and 255 or 0
    end
  end
end

function pool.playReplay()
  if not pool.inReplay then
    pool.inReplay = true
    for _, entry in ipairs(pool.all) do stopSirens(entry) end
  end
  local stream = pool.replayCars
  if not stream then return end
  for index = 1, math.min(sim.carsCount, 32) - 1 do
    local shown = stream.hidden[index] <= 127
    if pool.replayShown[index] ~= shown or ac.getCar(index).isActive ~= shown then
      pool.replayShown[index] = shown
      ac.disableCar(index, not shown)
    end
  end
  equipmentClock = equipmentClock + sim.dt
  for _, entry in ipairs(pool.all) do
    if entry.strobes and entry.index < 32 then
      updateStrobes(entry, pool.replayShown[entry.index] and stream.lights[entry.index] > 127)
    end
  end
  if pool.replayTones then pool.replaySirens(pool.replayTones) end
end

function pool.nearerInReplay(a, b) return a.replayDistance < b.replayDistance end

-- The sirens of a replay frame, see above.
function pool.replaySirens(tones)
  local voices, count = pool.replayVoices, 0
  local playing = sim.dt ~= 0 and not sim.isInMainMenu
  for _, entry in ipairs(pool.all) do
    local index = entry.index
    entry.replayTone = nil
    if playing and index < 32 and pool.replayShown[index] then
      local tone = tones.wail[index] > 127 and 'wail' or tones.yelp[index] > 127 and 'yelp' or nil
      local distance = ac.getCar(index).distanceToCamera
      if tone and distance < 900 then
        entry.replayTone, entry.replayDistance = tone, distance
        count = count + 1
        voices[count] = entry
      end
    end
  end
  for rank = count + 1, #voices do voices[rank] = nil end
  table.sort(voices, pool.nearerInReplay)
  for rank = DRIVE.sirenVoices + 1, count do voices[rank].replayTone = nil end
  local dt = ac.getUI().dt
  for _, entry in ipairs(pool.all) do
    if playing then
      local car, tone = ac.getCar(entry.index), entry.replayTone
      fadeSiren(entry, car, 'sirenWail', 'wailLevel', 'wailStarted', SIREN_FILES.wail, tone == 'wail' and 1 or 0, dt)
      fadeSiren(entry, car, 'sirenYelp', 'yelpLevel', 'yelpStarted', SIREN_FILES.yelp, tone == 'yelp' and 1 or 0, dt)
    else
      stopSirens(entry)
    end
  end
end

function pool.leaveReplay()
  pool.inReplay = nil
  pool.replayShown = {}
  for _, entry in ipairs(pool.all) do
    ac.disableCar(entry.index, entry.reserve == true)
    stopSirens(entry)
  end
end

-- Every frame, in the chase and in a replay (AC calls script.update() only out of one); the player's car under the
-- radio in both (0.12.0).
setInterval(function ()
  if sim.isReplayActive then
    pool.playReplay()
    heli.replay()
  elseif pool.inReplay then
    pool.leaveReplay()
    heli.leaveReplay()
  else
    pool.recordReplay()
    heli.record()
  end
end, 0)

-- Back to the pool, out of any job it had.
function pool.recall(entry, reason)
  if attacker == entry then finishContact(false) end
  if blocker == entry then blocker = nil end
  if currentTactic and (currentTactic.primary == entry or currentTactic.secondary == entry) then
    endTactic()
    nextTacticAt = elapsed + 2.5
  end
  if entry.charge then pool.nextChargeAt = elapsed + DRIVE.chargeInterval end
  for order = #opponents, 1, -1 do
    if opponents[order] == entry then table.remove(opponents, order) end
  end
  route.recalls = route.recalls + 1
  ac.log(string.format('[Pursuit] recall car=%d kind=%s reason=%s distance=%.0f gap=%.0f units=%d engine=%.0f',
    entry.index, entry.kind, reason, entry.distance or -1, entry.gap or 0, #opponents,
    entry.car and entry.car.engineLifeLeft or -1))
  pool.hide(entry)
end

-- Units waiting in the pool, best first. For the chase: the kind the heat level allowed last, then the earlier ones,
-- then the kinds still to come. For a roadblock: patrol cars, then interceptors. The Rhino comes out only for its run.
-- Among equals the one waiting longest goes first. None that went back less than a second ago: put down in the frame
-- it was sent to its pit box, a unit stayed in the pit lane (0.7.0 test).
function pool.waiting(purpose)
  local list, heat = {}, pool.heat
  for _, entry in ipairs(pool.all) do
    if entry.reserve and entry.kind ~= 'rhino' and elapsed - (entry.hiddenAt or -10) >= 1 then
      local need = HEAT.kinds[entry.kind] or 1
      entry.rank = purpose == 'roadblock' and (pool.roadblockRank[entry.kind] or 5)
        or (need <= heat and 10 - need or 20 + need)
      list[#list + 1] = entry
    end
  end
  table.sort(list, function (a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.hiddenAt ~= b.hiddenAt then return a.hiddenAt < b.hiddenAt end
    return a.index < b.index
  end)
  return list
end

-- Whether a unit out on the road goes back to the pool now, and why (see above).
function pool.check(entry, player, dt)
  local car = entry.car
  -- Stalled: crawling while the player drives on. Off the road (gravel, grass) a unit well behind the player counts
  -- as stalled at a higher speed.
  local turning = entry.drive and entry.drive.mode == 'turn'
  local offRoadLimit = entry.distance > 50 and 45 or 26
  local crawling = car.speedKmh < (entry.onRoad and 11 or math.min(offRoadLimit, player.speedKmh * 0.5))
  if crawling and player.speedKmh >= 30 and not entry.holding and not turning and not entry.parked then
    entry.stalledFor = (entry.stalledFor or 0) + dt
  else
    entry.stalledFor = 0
  end
  -- Not a parked unit (its roadblock lets it go first), nor the Rhino on its run, nor a unit just out.
  if entry.parked or entry.charge or elapsed - (entry.shownAt or -10) < 3 or elapsed < (entry.nextRecoveryAt or 0) then
    entry.lostFor = 0
    return nil
  end
  -- unitFar m off or more counts as out of view (0.9.0): a car is a few pixels there. Units AC had put back on the
  -- road 2 km ahead on C1 (after a wall, see 0.8.0's tests) stayed out for 70 s and more, in the camera's view
  -- through the walls.
  local unseen = entry.distance >= DRIVE.unitFar or not ac.isVisibleInMainCamera(car.position, 6, false)
  entry.lostFor = unseen and entry.distance >= ESCAPE_DISTANCE and (entry.lostFor or 0) + dt or 0
  if entry.lostFor >= DRIVE.recallAfter then return 'lost' end
  if unseen and entry.distance >= DRIVE.recallNear then
    if entry.pitted then return 'pitlane' end
    if entry.needsRecovery then return 'stuck' end
    if entry.stalledFor >= STALL_DELAY then return 'stalled' end
    -- The Rhino after its run, left behind or still far ahead (where a run cut short ends): back to the pool, from
    -- where it comes at the player again. Before any run (all units out from the start, in tests) only behind.
    if entry.kind == 'rhino' and entry.heading ~= -1 and ((entry.gap or 0) < 0 or entry.chargedAt) then
      return 'rhino'
    end
  end
  return nil
end

-- A unit ahead of the player, short of where the Rhino may set out (0.9.0): more than chargeClear m ahead, or sent
-- ahead (pool.ahead()) and not reached yet, however near. The Rhino does not set out then (pool.charge()), nor is a
-- roadblock set (deploy.update()). Units nearer the player get out of the Rhino's way (see makeWay()); ones further
-- ahead, sent ahead or blocking far ahead, did not in time:
-- since 0.8.1 the Rhino met other police cars 10 times in 38 runs of 7 pool tests (0.8.0: once in 58 of 10). In
-- 'v090-gtr-c1-pool2' one sent ahead, 171 m from the player as the Rhino set out and still on the AI line making way
-- at 145 km/h, met it at 140 km/h; the test car ran into it 2.5 s later. Making way for a roadblock set after it
-- was sent ahead, one in 'v090-gtr-c1-pool3b' drove into the parked roadblock car at 43 km/h, another unit making
-- way ran into it, and the test car into both. A unit sent ahead waits for the player in its path, and on a narrow
-- road may have nowhere to go: in 'v090-gtr-c1-pool4' one 118 m ahead as the Rhino set out, making way at 184 km/h
-- where C1 runs 2.3-2.8 m right of the AI line and 3.0-3.5 m left, could not leave the line (roadLimit()), met the
-- Rhino head-on, and the test car ran into it.
function pool.farAhead()
  for _, unit in ipairs(opponents) do
    if unit.distance and not unit.parked and unit.kind ~= 'rhino'
        and ((unit.gap or 0) > DRIVE.chargeClear or unit.aheadAt and (unit.gap or 0) > 0)
        and unit.gap < DRIVE.chargeFar then
      return unit
    end
  end
  return nil
end

-- The Rhino's run: put down chargeNear-chargeFar m ahead of the player, out of view, on the AI line running against
-- the chase and in the player's lane, it drives at the player head-on (see controlOpponent()). Past the player, or
-- after a hit, it turns and joins the chase (updateHeading()); once back in the pool it may come again. Not during a
-- tactic or a roadblock; while it runs there are none, no unit blocks, and units ahead of the player make way.
-- A run that is due and waits only for a tactic to end, or for a spot, holds back new tactics and roadblocks for
-- chargeHold s (pool.due); if it has not started by then, it tries again as long later. Without this the Rhino of
-- the 0.7.0 tests waited 45-87 s at heat level 3, through one tactic after another.
function pool.charge(player, progress, lane)
  if pool.charging or not CONFIG.rhino or pool.heat < (HEAT.kinds.rhino or 1) then
    pool.due, pool.dueSince = nil, nil
    return
  end
  if elapsed < pool.nextChargeAt then return end
  local rhino
  for _, entry in ipairs(pool.all) do
    if entry.reserve and entry.kind == 'rhino' and elapsed - (entry.hiddenAt or -10) >= 1 then
      rhino = entry
      break
    end
  end
  -- The line against the chase: the reverse copy, or the track's own one when the chase runs backwards.
  if not rhino or not (trackDirectionSign > 0 and reverse.path or reverse.mainPath) then
    pool.due, pool.dueSince = nil, nil
    return
  end
  -- What it waits for, written every 10 s at most. A tactic comes last: only a run that nothing else holds back
  -- holds back new tactics (a slow player is left to the tactics that stop it).
  -- A unit far ahead of the player holds the run back too (0.9.0, see pool.farAhead()), but no tactic or
  -- roadblock: once the run has waited chargeHold s for one, no more units are sent ahead until the Rhino has set
  -- out (pool.rhinoFirst, see pool.aheadBlock()); at level 5 two may be out ahead, one after the other.
  local wait = deploy.active and 'roadblock' or clearFor > 0 and 'cooldown'
    or (route.offRoute or progress < 0) and 'off-route' or player.speedKmh < 60 and 'speed'
    or elapsed - reverse.flippedAt < 8 and 'turned' or currentTactic and 'tactic'
    or pool.farAhead() and 'ahead' or nil
  pool.aheadSince = wait == 'ahead' and (pool.aheadSince or elapsed) or nil
  if pool.aheadSince and not pool.rhinoFirst and elapsed - pool.aheadSince >= DRIVE.chargeHold then
    pool.rhinoFirst = true
    ac.log(string.format('[Pursuit] rhino-first held=%.0f units=%d', DRIVE.chargeHold, #opponents))
  end
  if wait == nil or wait == 'tactic' then
    pool.dueSince = pool.dueSince or elapsed
    if elapsed - pool.dueSince >= DRIVE.chargeHold then
      pool.due, pool.dueSince, pool.nextChargeAt = nil, nil, elapsed + DRIVE.chargeHold
      ac.log(string.format('[Pursuit] rhino-wait reason=%s held=%.0f', wait or 'no-site', DRIVE.chargeHold))
      return
    end
    pool.due = true
  else
    pool.due, pool.dueSince = nil, nil
  end
  local site, position, direction, offset, at
  if not wait then
    pool.nextChargeAt = elapsed + 1
    site = deploy.site(player, progress, DRIVE.chargeNear, DRIVE.chargeFar, true)
    if site then position, direction, offset, at = stagePoint(progress, site.distance, lane) end
  end
  if not position then
    if elapsed >= (pool.chargeLogAt or 0) then
      pool.chargeLogAt = elapsed + 10
      ac.log(string.format('[Pursuit] rhino-wait reason=%s speed=%.0f', wait or 'no-site', player.speedKmh))
    end
    return
  end
  pool.due, pool.dueSince = nil, nil
  pool.show(rhino)
  rhino.offset, rhino.passSide, rhino.heading = offset, 0, -1
  rhino.charge = {startedAt = elapsed}
  pool.charging, pool.rhinoFirst = rhino, nil
  local speed = launchUnit(rhino, position, trackDirection(at, -trackDirectionSign), at, DRIVE.chargeSpeed,
    -trackDirectionSign)
  pool.nextChargeAt = elapsed + DRIVE.chargeInterval
  route.charges = route.charges + 1
  ac.log(string.format('[Pursuit] rhino-start car=%d ahead=%.0f lane=%.1f speed=%.0f heat=%d view=%s', rhino.index,
    site.distance, offset, speed, pool.heat, site.hidden and 'hidden' or 'out'))
end

-- More units out than the heat level calls for (a roadblock's cars join the chase once the player is through, and so
-- does the Rhino after its run): one at least recallNear m away and out of view goes back to the pool, the Rhino first
-- (so that it can come again), else the one furthest away, and one sent ahead that the player has yet to reach last
-- (see pool.ahead()). At most one a second.
function pool.trim()
  if elapsed < (pool.nextTrimAt or 0) then return end
  pool.nextTrimAt = elapsed + 1
  local best, bestScore
  for _, entry in ipairs(opponents) do
    if entry.distance and entry.distance >= DRIVE.recallNear and not entry.parked and not entry.charge
        and entry ~= attacker and elapsed >= (entry.nextRecoveryAt or 0) and elapsed - (entry.shownAt or -10) >= 3
        and not ac.isVisibleInMainCamera(entry.car.position, 6, false) then
      local score = entry.distance + (entry.kind == 'rhino' and 1000 or 0) - (entry.aheadAt and 2000 or 0)
      if not best or score > bestScore then best, bestScore = entry, score end
    end
  end
  if best then pool.recall(best, 'excess') end
end

-- Escalation (0.8.0): the level's DRIVE settings (see HEAT.tactics).
function pool.applyHeat(level)
  for key, values in pairs(HEAT.tactics) do
    if DRIVE[key] ~= nil then DRIVE[key] = values[level] or values[#values] end
  end
end

-- Reinforcements from ahead (0.8.1). From the heat level whose aheadUnits is above 0, while fewer units than that are
-- ahead of the player, a unit enters aheadNear-aheadFar m ahead of it, out of view or hidden behind the track (a spot
-- as for a roadblock, see deploy.site()), on the AI line and going the chase's way at the speed units ahead keep
-- there (see controlOpponent()): well below the player's, so that the player catches up with it. Once within
-- BLOCK_LEAD m it blocks (pickBlocker()) or takes part in a tactic, and once passed it chases. Units from behind
-- could not catch a fast player: in the 0.8.0 tests on C1 the GT-R, at 142-167 km/h, had its nearest unit a median
-- 98-175 m away at levels 3-5, and at level 5 every unit the level calls for was out most of the time, so that no
-- reinforcement came at all. So with all of them out, one left behind (pool.straggler()) is moved ahead instead.
-- Either comes only while another unit is within dispatchContact m of the player (see pool.update()): a player that
-- gets away from all of them meets roadblocks, as before. Not while a roadblock stands or the Rhino is on its run or
-- due (units ahead of the player make way then), nor off the AI line, nor for a player slower than aheadSpeed km/h.
-- Units ahead are counted up to ESCAPE_DISTANCE m off: one further on is out of the chase (in 'v081-gtr-c1-pool1'
-- AC moved one that had hit a wall 1.9 km away, where it stood for 25 s). Returns whether the unit was put down.
function pool.ahead(entry, player, progress)
  if pool.aheadBlock(player, progress) then return false end
  local site = deploy.site(player, progress, DRIVE.aheadNear, DRIVE.aheadFar, true)
  local position, direction, lane, at
  if site then position, direction, lane, at = stagePoint(progress, site.distance, 0) end
  if not position then return false end
  local from = not entry.reserve and entry.gap
  if entry.reserve then pool.show(entry) else entry.shownAt = elapsed end
  entry.offset, entry.passSide = lane, 0
  local speed = launchUnit(entry, position, direction, at,
    clamp(player.speedKmh + 8 - (site.distance - 75) * 0.28, 50, 200))
  entry.distance, entry.stalledFor, entry.stuckFor, entry.needsRecovery = nil, 0, 0, false
  entry.unstuckCycles, entry.heading, entry.lostFor, entry.aheadAt = 0, nil, 0, elapsed
  route.aheads = route.aheads + 1
  if not from then route.dispatches = route.dispatches + 1 end
  ac.log(string.format('[Pursuit] dispatch car=%d kind=%s heat=%d gap=%d speed=%.0f reason=ahead trail=false units=%d'
    .. ' from=%s view=%s', entry.index, entry.kind, pool.heat, site.distance, speed, #opponents,
    from and string.format('%.0f', from) or 'pool', site.hidden and 'hidden' or 'out'))
  return true
end

-- Why no unit may come from ahead now (see pool.ahead()), or nil.
function pool.aheadBlock(player, progress)
  if DRIVE.aheadUnits < 1 then return 'level' end
  if player.speedKmh < DRIVE.aheadSpeed then return 'speed' end
  if route.offRoute or progress < 0 then return 'off-route' end
  if deploy.active then return 'roadblock' end
  if pool.charging or pool.due or pool.rhinoFirst then return 'rhino' end
  local ahead = 0
  for _, unit in ipairs(opponents) do
    if unit.distance and not unit.parked and unit.gap > 0 and unit.distance < ESCAPE_DISTANCE then ahead = ahead + 1 end
  end
  if ahead >= DRIVE.aheadUnits then return 'ahead' end
  return nil
end

-- The unit to move ahead when every unit the level calls for is out (see pool.ahead()): the one furthest behind,
-- recallNear m or more back along the AI line and in a straight line, out of the camera's view, no faster than the
-- player (one closing in stays where it is), and free of any job. Not the Rhino, which comes back for its runs.
function pool.straggler(player)
  local best
  for _, entry in ipairs(opponents) do
    local car = entry.car
    if entry.distance and entry.splineValid and entry.distance >= DRIVE.recallNear and entry.gap <= -DRIVE.recallNear
        and entry.kind ~= 'rhino' and not entry.drive and not entry.parked and not entry.heading and not entry.returnWait
        and not entry.pitted and not entry.tacticRole and entry ~= attacker and entry ~= blocker
        and elapsed - (entry.shownAt or -10) >= 3 and elapsed >= (entry.nextRecoveryAt or 0)
        and car.speedKmh < player.speedKmh + 10 and not ac.isVisibleInMainCamera(car.position, 6, false)
        and (not best or entry.gap < best.gap) then
      best = entry
    end
  end
  return best
end

-- Heat points for something the player did (0.9.0, see HEAT): only while the chase is on, out of cooldown, and below
-- the top level. Logged, counted by reason, and shown next to the meter for a moment (hud.drawGains()).
function pool.addHeat(reason, points, unit)
  if state ~= 'active' or clearFor > 0 or pool.heat >= HEAT.top or points <= 0 then return end
  pool.heatPoints = pool.heatPoints + points
  pool.gainCounts[reason] = (pool.gainCounts[reason] or 0) + 1
  local list = pool.gains
  list[#list + 1] = {reason = reason, points = points, at = os.preciseClock()}
  if #list > 6 then table.remove(list, 1) end
  ac.log(string.format('[Pursuit] heat-gain reason=%s points=%.1f total=%.1f level=%d car=%d engine=%.0f', reason,
    points, pool.heatPoints, pool.heat, unit and unit.index or -1, unit and unit.car and unit.car.engineLifeLeft or -1))
end

-- How fast the player and `unit` were closing (km/h) just before they touched, and how much more of it was the
-- player's own speed towards the unit than the unit's towards the player (more than 0: the player drove into it;
-- less: it drove into the player, as a unit catching up from behind does). From the speeds sampled last (see
-- sampleOpponent() and pool.update()), as in the contact's own frame they are already the ones after it.
function pool.closing(unit)
  local car, velocity = unit.car, unit.sampledVelocity
  if not car or not velocity then return 0, 0 end
  local toUnit = car.position - ac.getCar(0).position
  local length = toUnit:length()
  if length < 0.1 then return 0, 0 end
  local player, police = pool.playerVelocity:dot(toUnit) / length * 3.6, -velocity:dot(toUnit) / length * 3.6
  return player + police, player - police
end

-- Heat for the player driving into a police car (see HEAT.gain): closing at hitClosing km/h or more, more of it the
-- player's speed than the unit's (pool.closing()), and not a car that is ramming, PITing or charging at the player,
-- or turning or getting unstuck, nor one of the contacts that follow such a one, or one with another police car,
-- within 2 s, the cars still tangled ('v090-gtr-c1-pool1': the Rhino turning 1.4 s after its head-on hit counted as
-- the player's hit; 'v090-gtr-c1-pool2': 2.7 s; 'v090-gtr-pool2': a unit the Rhino met head-on, spun back at the
-- player 0.3 s later). Each car counts at most every 2 s. It is noted
-- on the car for the wall and wreck that may follow (pool.wallHeat(), pool.update()), with the engine life then: an
-- engine the police car broke itself is not the player's wreck.
function pool.hitHeat(unit)
  local mode, gain = unit.drive and unit.drive.mode, HEAT.gain
  if mode == 'ram' or mode == 'pit' or mode == 'turn' or mode == 'unstuck' or unit.charge or unit == attacker
      or elapsed - (unit.policeContactAt or -10) < 2 then
    unit.policeContactAt = elapsed
    return
  end
  if elapsed - (unit.hitHeatAt or -10) < 2 then return end
  local closing, lead = pool.closing(unit)
  if closing < gain.hitClosing or lead <= 0 then return end
  unit.hitHeatAt, unit.playerHitAt, unit.wallReady = elapsed, elapsed, true
  unit.hitEngine = unit.car.engineLifeLeft
  pool.addHeat('hit', math.min(gain.hit + math.floor((closing - gain.hitClosing) / 10), gain.hitMax), unit)
end

-- Heat for a police car the player drove into meeting a wall within wallAfter s, as fast as wallSpeed km/h just
-- before (the speed sampled last), once a hit.
function pool.wallHeat(unit)
  local gain, velocity = HEAT.gain, unit.sampledVelocity
  if unit.wallReady and elapsed - (unit.playerHitAt or -100) <= gain.wallAfter and velocity
      and velocity:length() * 3.6 >= gain.wallSpeed then
    unit.wallReady = false
    pool.addHeat('wall', gain.wall, unit)
  end
end

-- A unit's chase speed over the player's (km/h): its kind's, and more at higher levels (0.8.0).
function pool.speedOf(entry)
  return (UNIT_SPEED[entry.kind] or 0) + (HEAT.tactics.speed[pool.heat] or 0)
end

-- Once a step in the chase: the heat level, the Rhino's run, and a reinforcement when fewer units are out than the
-- level calls for (or a unit back to the pool when more are, see pool.trim()), from ahead when it may (pool.ahead()),
-- else from behind; with all of them out, from heat level 3 a unit left far behind is moved ahead.
function pool.update(player, progress, lane)
  -- The heat level goes by heat points (0.9.0, see HEAT): a point a second chased, not counting cooldown (no more
  -- units come then, see above), more above HEAT.gain.speedFrom km/h, and more for what the player does
  -- (pool.addHeat()).
  local step = elapsed - pool.updatedAt
  pool.updatedAt = elapsed
  pool.playerVelocity:set(player.velocity)
  if clearFor == 0 then
    pool.heatTime = pool.heatTime + step
    if pool.heat < HEAT.top then
      local gain = HEAT.gain
      pool.heatPoints = pool.heatPoints + step
      local over = player.speedKmh - gain.speedFrom
      if over > 0 then
        pool.speedBank = pool.speedBank + math.min(over / 100 * gain.speed, gain.speedMax) * step
        if pool.speedBank >= gain.speedShow then
          pool.addHeat('speed', pool.speedBank)
          pool.speedBank = 0
        end
      end
    end
  end
  local level = pool.heat
  while level < HEAT.top and pool.heatPoints >= HEAT.points[level + 1] do level = level + 1 end
  if level ~= pool.heat then
    pool.heat = level
    pool.applyHeat(level)
    ac.log(string.format('[Pursuit] heat level=%d seconds=%.0f points=%.0f units=%d rams=%d pit=%.0f strike=%.1f'
      .. ' boost=%.1f pin=%.0f', level, pool.heatTime, pool.heatPoints, #opponents, DRIVE.ramUnits, DRIVE.pitMaxSpeed,
      DRIVE.attackAccel, DRIVE.boostAccel, DRIVE.pinDecel[level] or 0))
  end
  -- A car of the pool stays hidden (CSP's revenant mode disables its hidden car again every frame: AC may show it).
  for _, entry in ipairs(pool.all) do
    if entry.reserve and entry.car.isActive then
      ac.disableCar(entry.index, true)
      -- Not in the frame it went back: it is still active then (0.7.0 logged every recall the mode made itself, and
      -- only once per car, so a real case for the same car later went unlogged).
      if not entry.shownAgain and elapsed - (entry.hiddenAt or -10) > 0.5 then
        entry.shownAgain = true
        ac.log(string.format('[Pursuit] pool car=%d was shown again', entry.index))
      end
    end
  end
  pool.charge(player, progress, lane)
  -- A helicopter that sees the player counts as a unit close by (0.11.0): it calls the way, and units come.
  local out, contact = 0, heli.sees == true
  for _, entry in ipairs(opponents) do
    if not entry.parked then out = out + 1 end
    if entry.distance and entry.distance <= DRIVE.dispatchContact then contact = true end
    -- Heat (0.9.0): its engine broken within wreckAfter s of the player driving into it (see pool.hitHeat()).
    if entry.playerHitAt and not entry.wreckCounted and entry.car and entry.car.engineLifeLeft <= 0
        and (entry.hitEngine or 0) > 0 and elapsed - entry.playerHitAt <= HEAT.gain.wreckAfter then
      entry.wreckCounted = true
      pool.addHeat('wreck', HEAT.gain.wreck, entry)
    end
    -- A unit from ahead (see pool.ahead()), logged once the player draws level with it.
    if entry.aheadAt and entry.distance and entry.gap <= 0 then
      route.aheadsReached = route.aheadsReached + 1
      ac.log(string.format('[Pursuit] ahead-reached car=%d seconds=%.1f speed=%.0f player=%.0f', entry.index,
        elapsed - entry.aheadAt, entry.car.speedKmh, player.speedKmh))
      entry.aheadAt = nil
    end
  end
  local units = HEAT.units[pool.heat]
  if out > units then pool.trim() end
  if out > units or not contact or elapsed < pool.nextDispatchAt or clearFor > 0
      or player.speedKmh < 40 or elapsed - reverse.flippedAt < 8 then return end
  local entry = out < units and pool.waiting('chase')[1]
  if entry then
    local ahead = pool.ahead(entry, player, progress)
    local placed = ahead or relocateUnit(entry, player, progress, 'heat')
    pool.nextDispatchAt = elapsed + (placed and DRIVE.dispatchInterval or 1)
  elseif out == units and DRIVE.aheadUnits > 0 then
    entry = pool.straggler(player)
    local ahead = entry and pool.ahead(entry, player, progress)
    pool.nextDispatchAt = elapsed + (ahead and DRIVE.dispatchInterval or 1)
  end
end

-- Pinning (0.8.0): a unit touching the player (see ac.onCarCollision()) and no faster along the player's way holds
-- the player back with a force against its motion: pinDecel m/s2 by heat level, for pinHold s after the last such
-- touch, fading out below 2 m/s. That is a unit ahead in the player's path (its centre 2 m or more ahead, at most
-- 2.2 m to the side), or one beside the player that blocks or boxes it (pin.roles). A car that boxes or blocks the
-- player cannot be driven through, but the player can still steer away from it. A ram or PIT does not pin, nor does a
-- unit overtaking or chasing that touches the player's side ('pool1': an overtaking unit took the player from 118 to
-- 96 km/h, a ram that struck the side from 117 to 89). Only a player going forwards is held: reversing away is a way
-- out, and a car the Rhino pushed backwards was held against that, into the Rhino ('pool3'). One addForce() lasts one
-- physics step, hence dt * physicsRate (see pushUnit()).
function pin.update(player, dt)
  local holder
  local playerAlong = player.velocity:dot(player.look)
  local forwards = playerAlong > 0.5
  for _, entry in ipairs(opponents) do
    local car = entry.car
    -- A steady push brings no new collision reports (0.8.0 'pin2': 1.7 s pushing a unit at 3 km/h, 4.2 m apart, with
    -- none), so the unit holding the player stays in touch while it is no further away than at its last report.
    local touching = entry.distance and elapsed - (entry.touchAt or -10) < DRIVE.pinTouch
    if touching then entry.touchDistance = entry.distance end
    touching = touching or entry == pin.unit and entry.distance and entry.distance <= (entry.touchDistance or 0) + 0.3
    local attacking = entry == attacker or entry.drive and (entry.drive.mode == 'ram' or entry.drive.mode == 'pit')
    if touching and forwards and entry.distance < 9 and not attacking
        and car.velocity:dot(player.look) <= playerAlong + 0.5 then
      local relative = car.position - player.position
      local along = relative:dot(player.look)
      -- The unit already holding the player keeps it whatever its role turns into ('gtr-pin1': block, then chase
      -- once the two had run off the road).
      if along > -1.5 and (along >= 2 and math.abs(relative:dot(player.side)) <= 2.2 or pin.roles[entry.role]
          or entry == pin.unit) then
        holder = entry
        break
      end
    end
  end
  local decel = DRIVE.pinDecel[pool.heat] or 6
  if holder then
    if not pin.startedAt then
      pin.startedAt, pin.fromSpeed, pin.unit = elapsed, player.speedKmh, holder
      pin.target, pin.peak = player.speedMs, 0
      route.pins = (route.pins or 0) + 1
      local relative = holder.car.position - player.position
      ac.log(string.format('[Pursuit] pin-start car=%d role=%s along=%.1f side=%.1f speed=%.0f player=%.0f decel=%.0f',
        holder.index, tostring(holder.role), relative:dot(player.look), relative:dot(player.side),
        holder.car.speedKmh, player.speedKmh, decel))
    end
    pin.endsAt = elapsed + DRIVE.pinHold
  elseif pin.startedAt and elapsed >= pin.endsAt then
    ac.log(string.format('[Pursuit] pin-end car=%d seconds=%.1f from=%.0f to=%.0f peak=%.1f', pin.unit.index,
      elapsed - pin.startedAt, pin.fromSpeed, player.speedKmh, pin.peak))
    pin.startedAt, pin.unit, pin.target = nil, nil, nil
  end
  pin.wanted = 0
  if elapsed < pin.endsAt and forwards and decel > 0 then
    -- A fixed decel did not stop a powerful car: in 'gtr-pin1' a GT-R (592 bhp) at full throttle went from 62 to only
    -- 36 km/h in 4.7 s at 4 m/s2 and shoved the unit off the road. So the target speed falls at decel, and the brake
    -- grows with the speed above it: the player slows at decel whatever the throttle, and no faster if it lifts off.
    pin.target = math.max(0, math.min(pin.target or player.speedMs, player.speedMs) - decel * dt)
    pin.wanted = math.min(DRIVE.pinMax, decel + DRIVE.pinGain * (player.speedMs - pin.target))
    pin.peak = math.max(pin.peak, pin.wanted)
    pin.brake(0, player, player.mass > 0 and player.mass or 1300, pin.wanted, dt)
    -- The unit holding the player brakes towards the same target, so that the two stay together; otherwise the
    -- player falls back, is let go and runs into it again.
    local unit = pin.unit
    if unit and unit.distance and unit.distance < 9 and unit.car.velocity:dot(player.look) > 0.5 then
      pin.brake(unit.index, unit.car, unit.mass,
        math.min(DRIVE.pinMax, decel + DRIVE.pinGain * (unit.car.speedMs - pin.target)), dt)
    end
  end
end

local function updatePursuit(player, progress, center, across, dt)
  elapsed = elapsed + dt
  if spikeGripUntil > 0 and elapsed >= spikeGripUntil then
    physics.setGripDecrease(0, ac.Wheel.All, 0)
    spikeGripUntil = 0
    ac.log('[Pursuit] spike-effects-ended')
  end
  updateRoute(player, progress, dt)
  reverse.update(player, progress, dt)

  for _, entry in ipairs(opponents) do sampleOpponent(entry, player, progress) end
  deploy.update(player, progress)
  -- Units going back to the pool, taken off the list after the loop.
  local recalls
  for _, entry in ipairs(opponents) do
    entry.recallReason = entry.distance and pool.check(entry, player, dt) or nil
    if entry.recallReason then
      recalls = recalls or {}
      recalls[#recalls + 1] = entry
    end
  end
  for _, entry in ipairs(recalls or {}) do pool.recall(entry, entry.recallReason) end

  if route.offRoute or progress < 0 then
    if currentTactic then
      endTactic()
      nextTacticAt = elapsed + 2.5
    end
    blocker = nil
  else
    chooseTactic(player)
    pickBlocker()
  end
  pickAttacker(player)
  updateRams(player)
  for _, entry in ipairs(opponents) do
    if entry.distance then
      updateHeading(entry, player)
      updateTrail(entry, player)
      updateStuck(entry, player, dt)
    end
  end

  local lane = (player.position - center):dot(across)
  local projectedLane = lane + clamp(player.velocity:dot(across) * 0.32, -1.3, 1.3)
  pool.update(player, progress, lane)
  if not route.offRoute then triggerSpikeStrip(player, lane) end
  local canCapture, close = false, false
  local nearest, nearestUnit = math.huge, nil
  for _, entry in ipairs(opponents) do
    if entry.distance then
      if entry.distance < nearest then nearest, nearestUnit = entry.distance, entry end
      entry.policeAhead, entry.followed = policeAhead(entry, lane,
        entry.heading and 60 or clamp(entry.car.speedMs * DRIVE.followTime, 25, 60))
      if entry.policeAhead then entry.followUntil = elapsed + 1 end
      local held = controlOpponent(entry, player.speedKmh, lane, projectedLane, dt)
      canCapture, close = canCapture or held, close or entry.near
      -- Loss of control: sliding more than 30 degrees at speed. Counted once per 3 s per car.
      local car = entry.car
      if car.speedKmh > 40 and car.velocity:dot(car.look) < car.speedMs * 0.866
          and elapsed - (entry.lastSlideAt or -10) >= 3 then
        entry.lastSlideAt = elapsed
        route.slides = route.slides + 1
        ac.log(string.format('[Pursuit] slide car=%d mode=%s role=%s speed=%.0f slip=%.0f level=%.2f push=%.1f x=%.2f',
          entry.index, entry.drive and entry.drive.mode or 'ai', tostring(entry.role), car.speedKmh,
          math.deg(math.acos(clamp(car.velocity:dot(car.look) / car.speedMs, -1, 1))), entry.level or 0,
          entry.pushNow or 0, entry.trackX or 0))
      end
      local mode = entry.drive and entry.drive.mode
      entry.sirenMode = (mode == 'ram' or mode == 'pit' or entry.distance < 35) and 'yelp' or 'wail'
    end
  end

  pin.update(player, dt)
  capturedFor = canCapture and capturedFor + dt or 0
  -- The second way to be caught (0.8.0): too slow for slowCaptureTime s with a unit close by, though not stopped.
  pin.slowFor = player.speedKmh < DRIVE.slowCaptureSpeed and close and pin.slowFor + dt or 0
  -- The helicopter's crew seeing the player keeps the cooldown from running, as a unit close by does (0.11.0); units
  -- close by tell the crew where the player is (heli.know()).
  heli.unitsNear = nearest < ESCAPE_DISTANCE
  clearFor = player.speedKmh >= START_SPEED and nearest >= ESCAPE_DISTANCE and not heli.sees and clearFor + dt or 0
  if capturedFor >= CAPTURE_SECONDS or pin.slowFor >= DRIVE.slowCaptureTime then
    pin.captureReason = capturedFor >= CAPTURE_SECONDS and 'stopped' or 'slow'
    ac.log(string.format('[Pursuit] capture reason=%s held=%.1f slow=%.1f speed=%.0f pins=%d', pin.captureReason,
      capturedFor, pin.slowFor, player.speedKmh, route.pins or 0))
    finish('captured', '被截停 · 在暂停菜单重新开始')
  elseif clearFor >= ESCAPE_SECONDS then
    finish('escaped', '成功甩脱 · 在暂停菜单重新开始')
  end
end

local initialized = false

local function pursuitStep(step)
  if not initialized then
    local ready, reason = initialize()
    if not ready then
      state, status = 'unavailable', reason
      ac.warn('[Pursuit] ' .. reason)
      return
    end
    initialized = true
  end

  local player = ac.getCar(0)
  if not player then return end
  local position = ac.worldCoordinateToTrack(player.position)
  local progress = position.z
  if not hasTrackSpline then
    if state == 'waiting' then
      if player.isInPit or player.isInPitlane or player.speedKmh < 8 then
        trail.count, trail.head, trail.last = 0, 0, nil
        reverse.trailReady, reverse.helperHead, reverse.helper = false, nil, false
        status = '驶出维修区，连续行驶 ' .. DRIVE.trailStartLength .. ' 米并达到 35 km/h'
        return
      end
      recordTrail(player, false)
      local first = trail.head - trail.count + 1
      local history = 0
      for id = trail.head, first + 1, -1 do
        local point, previous = trailPoint(id), trailPoint(id - 1)
        history = history + point.pos:distance(previous.pos)
        if history >= DRIVE.trailStartLength then break end
      end
      reverse.trailReady = history >= DRIVE.trailStartLength
      if not reverse.trailReady then
        status = string.format('记录路线  %d / %d 米 · 起追速度 35 km/h', math.floor(history), DRIVE.trailStartLength)
      elseif player.speedKmh < START_SPEED then
        status = '路线已就绪，加速至 35 km/h 开始追捕'
      elseif reverse.helper then
        startTrailPursuit(player, history)
      else
        status = '路线已就绪，正在准备警车'
      end
      return
    end
    if state ~= 'active' then return end
    local direction = vec3(player.look.x, 0, player.look.z):normalize()
    local across = vec3(-direction.z, 0, direction.x)
    updatePursuit(player, -1, player.position, across, step)
    return
  end
  if progress < 0 and state ~= 'active' then return end

  local direction, center, across
  if progress >= 0 then
    direction = trackDirection(progress)
    center, across = roadFrame(progress, direction)
  else
    direction = vec3(player.look.x, 0, player.look.z):normalize()
    center, across = player.position, vec3(-direction.z, 0, direction.x)
  end
  if state == 'waiting' then
    local playerOnRoad = not player.isInPit and not player.isInPitlane and math.abs(position.x) <= 1
    if not playerOnRoad or player.speedKmh < START_SPEED then
      directionProbe = nil
      return
    end
    if not trackDirectionResolved then
      -- Which way the player drives along the AI line, measured over 15 m of travel rather than one frame.
      if not directionProbe then
        directionProbe = {progress = progress, position = player.position:clone()}
        return
      end
      local moved = player.position:distance(directionProbe.position)
      if moved > 80 then
        directionProbe = nil
        return
      end
      if moved < 15 then return end
      local along = progress - directionProbe.progress
      if closedTrack then along = (along + 0.5) % 1 - 0.5 end
      along = along * trackLength
      if math.abs(along) < moved * 0.6 then
        directionProbe = nil
        return
      end
      trackDirectionSign = along > 0 and 1 or -1
      trackDirectionResolved = true
      direction = trackDirection(progress)
      center, across = roadFrame(progress, direction)
      ac.log(string.format('[Pursuit] track direction resolved sign=%d facing=%.3f moved=%.0f',
        trackDirectionSign, player.look:dot(direction), moved))
    end
    if player.look:dot(direction) < 0.6 then return end
    -- Units are put on the AI line that runs the chase's way, which may be the reverse copy (built in a few frames).
    if not reverse.path and not reverse.failed then return end
    startPursuit(player, progress, (player.position - center):dot(across))
    return
  end

  updatePursuit(player, progress, center, across, step)
end

local audioPreload = {}

-- Creating an audio event reads and decodes its file (about 15 ms, measured on C1), so every siren is created
-- ahead of use, one per frame, instead of stalling a frame when the pursuit starts.
local function preloadAudio()
  if audioPreload.done or not initialized then return end
  local queue = audioPreload.queue
  if not queue then
    queue = {}
    for _, entry in ipairs(pool.all) do
      queue[#queue + 1] = {entry = entry, key = 'sirenWail', file = SIREN_FILES.wail}
      queue[#queue + 1] = {entry = entry, key = 'sirenYelp', file = SIREN_FILES.yelp}
    end
    audioPreload.queue, audioPreload.next = queue, 1
  end
  local item = queue[audioPreload.next]
  if not item then
    audioPreload.done = true
    ac.log(string.format('[Pursuit] audio preloaded items=%d', #queue))
    return
  end
  audioPreload.next = audioPreload.next + 1
  if item.entry[item.key] == nil then sirenEvent(item.entry, item.key, item.file) end
end

-- The reverse AI line (0.6.0). AC's AI drives its line one way only, so police that turn round get a copy of the
-- line written back to front. It is sampled from the track's own line a share per frame once per session, then saved
-- in the format of CSP's lane exporter (traffic tool): points about 1.55 m apart as in the track files, no grid and
-- no recorded speeds, which the AI works out itself. Radius, turn direction and grade are worked out from the points
-- as the track files have them (checked against Imola and C1: radius from the points 4 either side, direction the
-- opposite sign of the turn in x/z, grade the forward vector's height).
local function buildReverseSpline()
  if reverse.path or reverse.failed or not initialized then return end
  -- Without a native line AC otherwise holds the brakes even with input overrides. Keep the
  -- control file current, but steer only with the live trail. CSP caches loaded lines by path.
  if not hasTrackSpline then
    -- Use the same measured distance as pursuitStep for the initial line. A fixed 40 samples
    -- required at least 156 m even when the HUD had already indicated a complete route.
    if state == 'waiting' and not reverse.trailReady then return end
    if trail.count < 4 or (reverse.helperHead and trail.head - reverse.helperHead < 60) then return end
    local count = trail.count
    local data = {count = count, done = count, points = {}, normals = {}, left = {}, right = {},
      started = os.preciseClock()}
    local first = trail.head - count + 1
    for i = 1, count do
      local point = trailPoint(first + i - 1)
      data.points[i] = point.pos:clone()
      data.normals[i], data.left[i], data.right[i] = vec3(0, 1, 0), 5, 5
    end
    reverse.job = data
  end
  local job = reverse.job
  if not job then
    job = {count = math.max(64, math.floor(trackLength / 1.55 + 0.5)), done = 0, points = {}, normals = {},
      left = {}, right = {}, started = os.preciseClock()}
    reverse.job = job
  end
  local count, points = job.count, job.points
  if job.done < count then
    local hit, normal, down, from = vec3(), vec3(), vec3(0, -1, 0), vec3()
    for i = job.done, math.min(count, job.done + 1200) - 1 do
      local progress = closedTrack and ((count - i) % count) / count or 1 - i / (count - 1)
      local point = ac.trackProgressToWorldCoordinate(progress)
      points[i + 1] = point
      from:set(point.x, point.y + 2, point.z)
      local depth = physics.raycastTrack(from, down, 4, hit, normal)
      job.normals[i + 1] = (depth >= 0 and normal.y > 0.5) and normal:clone() or vec3(0, 1, 0)
      local sides = ac.getTrackAISplineSides(progress)
      job.left[i + 1], job.right[i + 1] = sides.x, sides.y
    end
    job.done = math.min(count, job.done + 1200)
    return
  end

  local word = ac.StructItem.combine({value = ac.StructItem.int32()}, true)
  local base = ac.StructItem.combine([[
    vec3 position;
    float length;
    int id;
  ]], true)
  local ext = ac.StructItem.combine([[
    float speed;
    float gas;
    float brake;
    float obsoleteLatG;
    float radius;
    float sideLeft;
    float sideRight;
    float camber;
    float direction;
    vec3 normal;
    float length;
    vec3 forward;
    float tag;
    float grade;
  ]], true)
  local function int32(value)
    word.value = value
    return ac.structBytes(word)
  end
  -- Writes the samples as a line: back to front (the reverse copy), or front to back (`forward`, a copy of the
  -- track's own line for tracks without a usable line file). Returns the line's length, nil if it was not saved.
  local function write(path, forward)
    local function sample(i)
      if closedTrack then
        i = i % count
        return forward and (count - i) % count + 1 or i + 1
      end
      i = clamp(i, 0, count - 1)
      return forward and count - i or i + 1
    end
    local out = {int32(7), int32(count), int32(0), int32(0)}
    local total = 0
    for i = 0, count - 1 do
      base.position = points[sample(i)]
      base.length = total
      base.id = i
      out[#out + 1] = ac.structBytes(base)
      if i < count - 1 then total = total + points[sample(i)]:distance(points[sample(i + 1)]) end
    end
    out[#out + 1] = int32(count)
    for i = 0, count - 1 do
      local k = sample(i)
      local point = points[k]
      local nextPoint = (closedTrack or i < count - 1) and points[sample(i + 1)] or nil
      if nextPoint then
        ext.forward:set(nextPoint):sub(point):normalize()
        ext.length = point:distance(nextPoint)
      end
      local a, c = points[sample(i - 4)], points[sample(i + 4)]
      local ux, uz, vx, vz = point.x - a.x, point.z - a.z, c.x - point.x, c.z - point.z
      local cross = ux * vz - uz * vx
      local sides = math.sqrt(ux * ux + uz * uz) * math.sqrt(vx * vx + vz * vz)
        * math.sqrt((c.x - a.x) ^ 2 + (c.z - a.z) ^ 2)
      ext.radius = math.abs(cross) > 1e-6 and math.min(sides / (2 * math.abs(cross)), 10000) or 10000
      ext.direction = cross > 0 and -1 or 1
      -- Left and right swap on the reverse copy: it runs the other way.
      if forward then
        ext.sideLeft, ext.sideRight = job.left[k], job.right[k]
      else
        ext.sideLeft, ext.sideRight = job.right[k], job.left[k]
      end
      ext.normal = job.normals[k]
      ext.grade = ext.forward.y
      out[#out + 1] = ac.structBytes(ext)
    end
    out[#out + 1] = int32(0)
    return io.save(path, table.concat(out)) and total or nil
  end

  local folder = ac.getFolder(ac.FolderID.ExtCache) .. '/pursuit'
  io.createDir(folder)
  local name = folder .. '/' .. (ac.getTrackFullID('_') or 'track'):gsub('[^%w_%-]', '_')
  if not hasTrackSpline then
    local version = (reverse.helperVersion or 0) + 1
    local helper = name .. '-controls-' .. version .. '.ai'
    local length = write(helper, false)
    reverse.job = nil
    local ready = length ~= nil
    if ready then
      for _, entry in ipairs(pool.all) do
        if physics.setAISpline(entry.index, helper) then
          entry.lineFile, entry.lineSign = helper, 1
        else
          ready = false
        end
      end
    end
    reverse.helperHead, reverse.helperVersion = trail.head, version
    if ready then
      if reverse.mainPath and io.fileExists(reverse.mainPath) then io.deleteFile(reverse.mainPath) end
      reverse.helper, reverse.mainPath = true, helper
      ac.log(string.format('[Pursuit] trail controls enabled version=%d points=%d length=%.0f units=%d',
        version, count, length, #pool.all))
    elseif reverse.helper then
      ac.warn('[Pursuit] trail controls refresh failed')
    else
      reverse.failed, state, status = true, 'unavailable', '无法启用无线路追捕'
      ac.warn('[Pursuit] failed to enable trail controls')
    end
    return
  end
  local path = name .. '-reverse.ai'
  local total = write(path, false)
  if total then
    reverse.path = path
    -- The track's own line, by file (see setLine()): the track's file with its hints, or a copy if it has none that
    -- fits (missing, a stub, or so large that loading it again would take long).
    local layout = ac.getFolder(ac.FolderID.CurrentTrackLayout)
    local own = layout .. '/ai/fast_lane.ai'
    local size = io.fileSize(own)
    if size > 4096 and size < 40e6 then
      reverse.mainPath = own
      local hints = layout .. '/data/ai_hints.ini'
      reverse.mainHints = io.fileExists(hints) and hints or nil
    elseif write(name .. '-forward.ai', true) then
      reverse.mainPath = name .. '-forward.ai'
    end
  else
    reverse.failed = true
  end
  reverse.job = nil
  ac.log(string.format('[Pursuit] reverse line points=%d length=%.0f ms=%.0f saved=%s file=%s own=%s hints=%s',
    count, total or 0, (os.preciseClock() - job.started) * 1000, tostring(reverse.path ~= nil), path,
    tostring(reverse.mainPath), tostring(reverse.mainHints ~= nil)))
end

-- ---------------------------------------------------------------------------------------------------------------
-- Keep detailed adjustments out of Quick Drive. Positions persist independently of the CM preset.
hud = {last = {}}
hud.menu = ac.addMainMenuSettings(function ()
  local h = hud.settings
  ui.setNextItemWidth(240)
  DRIVE.sirenVolume = ui.slider('##sirenVolume', DRIVE.sirenVolume * 100, 0, 200, '警笛音量 %.0f%%') / 100
  if ui.checkbox('警用直升机（通缉等级 ' .. heli.heat .. ' 起出动）', heli.settings.on) then heli.settings.on = not heli.settings.on end
  if ui.checkbox('白天开启探照灯', heli.settings.light) then heli.settings.light = not heli.settings.light end
  ui.separator()
  ui.text('追捕界面 · 勾选显示，展开调整位置')
  for _, item in ipairs({{'meter','追捕状态条',0.5,1}, {'banner','顶部提示',0.5,0.2},
      {'warnings','警告',0.5,0.9}, {'gains','热度积分',0.625,0.905}}) do
    local k, name = item[1], item[2]
    if ui.checkbox(name, h[k]) then h[k] = not h[k] end
    ui.sameLine()
    if ui.button((hud.editing == k and '收起' or '位置') .. '##' .. k) then
      if hud.editing == k then hud.editing = nil else hud.editing = k end
    end
    if hud.editing == k then
      for _, axis in ipairs({'X', 'Y'}) do
        ui.setNextItemWidth(240)
        h[k .. axis] = ui.slider('##' .. k .. axis, h[k .. axis] * 100, 0, 100, axis .. '  %.1f%%') / 100
      end
      if ui.button('恢复默认位置##' .. k) then h[k .. 'X'], h[k .. 'Y'] = item[3], item[4] end
    end
  end
end, nil, 430)

-- The police helicopter (0.11.0), asked for in the comments on the first video (C19). It is no AC
-- car: the mode's own model (models/police_heli.kn5, made by work\heli\make_heli.py: a light twin in white and navy,
-- POLICE on the doors and the boom) under the cars' root node, flown by the mode, with its rotors turning, its lights
-- flashing, the sound of its rotors and a searchlight on the player (0.11.x at night only; 0.12.0 by day too unless
-- switched off, see heli.beam()). From heat level `heat` dispatch calls
-- it; it comes `delay` s later from `from` m off, flies `height` m over the ground and stays `station` s, then runs low
-- on fuel and leaves; the next comes no sooner than `again` s after. While its crew sees the player (heli.watch():
-- within `sight` m and nothing solid in between) the cooldown does not run (pursuitStep()) and units keep coming as if
-- one were close (pool.update()). It loses the player in a tunnel or under a bridge, behind buildings or hills, under
-- trees thick enough, or to a player faster than it (`speed` m/s, 259 km/h). While units are close to the player
-- they tell it where the player is (heli.know()); else it flies to where the player would be by now, along the AI
-- line at the speed it was last known to go, for `searchFor` s (heli.fly()). It finds the player again only within
-- `search` m.
-- 0.12.0: from heat level 4 (the user: not before; 0.11.x from 3).
heli.heat, heli.delay, heli.station, heli.again, heli.from = CONFIG.heliHeat, 22, 150, 90, 1300
heli.height, heli.speed, heli.climb, heli.sight, heli.search, heli.blind = 28, 72, 9, 480, 320, 2.5
-- 0.12.0 (the user: in a third-person view the helicopter is hard to see): where it keeps over a moving player,
-- `ahead` m in front of where the player will be in `lead` s and `side` m to the left, and the circle it flies round
-- a slow one, `ring` m out (see heli.fly()); never lower than `low` m over the ground under it (heli.probe()). 0.11.x
-- flew 62 m over the ground (never under 30), 45 m behind and 30 m to the left of where the player would be in 1.5 s,
-- and circled 75 m out: over and behind a chase camera, out of its view (a chase camera sees about 20 degrees up; at
-- 100 km/h the helicopter is now about 17 degrees up from it).
heli.ahead, heli.side, heli.lead, heli.ring, heli.low = 70, 24, 0.5, 50, 26
-- While it sees a player slower than `speed` it may go as fast as `dash` m/s (331 km/h) and change its speed by up to
-- `accel` m/s2 across, to get out in front: at `speed` and 6 m/s2 it trailed a player at 200 km/h on Imola, 100-370 m
-- off and in the chase camera's view 9 % of the time ('v0120-imola1'). A player faster than `speed` still outruns it.
heli.dash, heli.accel = 92, 9
-- The angle over the horizontal it keeps from the game's camera while it sees the player (see heli.fly()).
heli.view, heli.camDir, heli.camSeen = 13, vec3(0, 0, 1), false
-- 0.12.0 (the user: at heat level 5 more daring, even across the road a few metres up to stop the player): from heat
-- level `blockHeat`, while it sees a player going along the AI line at 15 m/s or more, it picks a point on the line
-- ahead (14 s at the player's speed, 450-900 m), with nothing over the road there for 30 m (bridge, tunnel, gantry,
-- trees: the track's physics and meshes), flies there as fast as it can, comes down to `blockHeight` m over the road
-- and hovers across it, the searchlight on the player. It comes down only within 150 m of the point, never under 3 m
-- over the ground beneath it (going down at once it went 16 m into a hill on Imola, 'v0120-imola-block1'; from
-- 350 m since 'v0120-*3', where it came down too late from 150). It climbs
-- back once the player is past, after `blockFor` s or with the player 1 km off; not for losing sight of the player:
-- low over the road, trees and barriers hide the car, and all four holds of that run ended so before the player came.
-- The next no sooner than `blockAgain` s on. It is no car: the player can drive under it.
-- Road blocks and low passes at the top level (options: HELI_STUNTS off leaves them out, 99 is never).
heli.blockHeat, heli.blockHeight, heli.blockFor, heli.blockAgain = CONFIG.heliStunts
  and math.max(CONFIG.heliHeat, CONFIG.maxHeat) or 99, 5, 30, 40
heli.blocks, heli.blockNext = 0, 0
-- The other move from heat level `blockHeat` (one or the other by chance, `passShare` of them this): it drops in
-- `passBack` m behind the player and comes over the car `passHeight` m above it, up to `passGain` m/s faster than
-- the car. Within `passReach` m of the car its downwash shoves the car sideways at its nose for `pushFor` s, at
-- `pushWeak` m/s2, or by chance (`spinShare`) at `pushStrong` m/s2, enough to put a car at speed into a slide. Not
-- with anything over the road at the car or 60 m on (looked at every half second); over when it is 80 m past the
-- car, after `passFor` s, or when the chase ends.
heli.passShare, heli.passBack, heli.passHeight, heli.passGain, heli.passFor = 0.5, 70, 6, 30, 16
heli.passReach, heli.pushFor, heli.pushWeak, heli.pushStrong, heli.spinShare = 10, 0.6, 4, 10, 0.4
heli.passes, heli.pushes, heli.pushPoint, heli.pushForce = 0, 0, vec3(), vec3()
heli.volume = 0.9
heli.settings = ac.storage({on = true, light = true}, 'heli.')
heli.settings.on, heli.settings.light = CONFIG.heli, CONFIG.heliLight
heli.file = __dirname .. '/models/police_heli.kn5'
heli.soundFile = __dirname .. '/audio/heli_rotor.ogg'
heli.unit = {kind = 'air', index = 1}
heli.clock, heli.nextAt, heli.calls, heli.losses, heli.regains, heli.orbit = 0, 0, 0, 0, 0, 0
heli.yaw, heli.pitch, heli.roll, heli.rotorAngle, heli.tailAngle, heli.blindFor = 0, 0, 0, 0, 0, 0
heli.pos, heli.vel, heli.look, heli.up, heli.left = vec3(), vec3(), vec3(0, 0, 1), vec3(0, 1, 0), vec3(1, 0, 0)
heli.goal, heli.match, heli.want, heli.guess, heli.eye = vec3(), vec3(), vec3(), vec3(), vec3()
heli.aimDir, heli.lampDir, heli.known, heli.knownVel = vec3(0, -0.5, 0.86), vec3(), vec3(), vec3()
heli.guessVel, heli.searchFor, heli.unitsNear = vec3(), 30, false
heli.rayFrom, heli.rayDir, heli.zero = vec3(), vec3(), vec3()
heli.axisX, heli.axisY, heli.axisZ, heli.down = vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1), vec3(0, -1, 0)
-- Replays: where the recorded helicopter is drawn (the live one keeps its own state).
heli.rPos, heli.rLook, heli.rUp, heli.rLeft, heli.rEye, heli.rAim, heli.rPrev, heli.rVel = vec3(), vec3(), vec3(),
  vec3(), vec3(), vec3(), vec3(), vec3()
heli.glowOn, heli.rayTime, heli.rays = {}, 0, 0
-- Where the searchlight is on the model (axes as an AC car's: +Z forward, +X left, +Y up).
heli.lampAt = vec3(-0.46, 0.40, 1.50)
heli.colors = {off = rgb(0, 0, 0), beacon = rgb(30, 0.8, 0.4), police_red = rgb(40, 0.8, 0.4),
  police_blue = rgb(0.6, 4, 40), beam = rgb(30, 29, 26), beamDay = rgb(120, 116, 104)}
heli.lightAt = vec3()

-- The model, loaded in the background once the mode starts, under a node of its own.
function heli.load()
  heli.holder = false
  local ok, cars = pcall(ac.findNodes, 'carsRoot:yes')
  local holder = ok and cars and cars:createBoundingSphereNode('pursuitHeli', 9)
  if not holder then
    ac.warn('[Pursuit] heli unavailable: no node for it')
    return
  end
  heli.holder, heli.scene, heli.hit = holder, ac.findNodes('trackRoot:yes'), ac.emptySceneReference()
  holder:setVisible(false)
  local started = os.preciseClock()
  holder:loadKN5Async(heli.file, function (err, model)
    if err or not model then
      ac.warn('[Pursuit] heli model failed: ' .. tostring(err))
      return
    end
    heli.rotor, heli.blur = model:findNodes('MAIN_ROTOR'), model:findNodes('ROTOR_BLUR')
    heli.tail, heli.lamp = model:findNodes('TAIL_ROTOR'), model:findNodes('SEARCHLIGHT')
    heli.glow = {}
    for _, name in ipairs({'beacon', 'police_red', 'police_blue'}) do
      heli.glow[name] = model:findMeshes('material:heli_' .. name)
    end
    heli.model = model
    ac.log(string.format('[Pursuit] heli-model seconds=%.2f rotor=%d blur=%d tail=%d lamp=%d beacon=%d red=%d blue=%d',
      os.preciseClock() - started, heli.rotor:size(), heli.blur:size(), heli.tail:size(), heli.lamp:size(),
      heli.glow.beacon:size(), heli.glow.police_red:size(), heli.glow.police_blue:size()))
    -- Opened now, so that the frame it is first heard does not wait for the file.
    heli.openSound()
  end)
end

function heli.angle(a)
  return (a + math.pi) % (2 * math.pi) - math.pi
end

-- What the helicopter keeps clear of and looks past. Rays against the track's meshes cost a lot on some tracks: CSP
-- tests every triangle of each mesh whose bounding sphere a ray crosses, so on C1 a ray from 400 m down took 2 to
-- 28 ms and one from the helicopter to the player 2 to 17 ms, against 0.08 ms on Imola, and casting against only the
-- meshes within 160 m hardly helped ('v0110-c1-bench3'). A ray against the track's physics took 0.003 ms there. So
-- under the helicopter: the physics (road, ground, walls, bridges), which it keeps `height` m over, and a map of
-- `grid.size` m squares, each with the highest top of the static meshes up to `grid.span` m across that reach into it
-- (buildings, trees, poles; from their boxes, made a little each frame at the start of a session), which it keeps
-- `clear` m over. Keeping `height` m over the map instead, it flew 102 m over the player on Imola, not 65: the boxes
-- of trees and of the ground on slopes reach high ('v0110h-imola3'). Between it and the player: the physics every
-- time, and the meshes (buildings, trees, roofs without physics) as often as that costs 3 ms a second
-- (heli.clearTo()).
heli.grid = {size = 32, span = 256, cells = {}, frames = 0, took = 0, used = 0, skipped = 0}
heli.clear, heli.rayCost, heli.meshesAt, heli.meshesUntil = 18, 0.1, 0, 0
heli.looks, heli.physicsBlocks, heli.meshLooks, heli.meshBlocks, heli.unseenPhysics = 0, 0, 0, 0, 0

function heli.gridKey(cx, cz)
  return (cx + 32768) * 65536 + cz + 32768
end

-- 0.6 ms a frame at most.
function heli.gridStep()
  local grid = heli.grid
  if grid.done or not heli.scene then return end
  local start = os.preciseClock()
  grid.frames = grid.frames + 1
  if not grid.meshes then
    grid.meshes, grid.ref, grid.at = heli.scene:findMeshes('?'), ac.emptySceneReference(), 1
    grid.count = grid.meshes:size()
  end
  local meshes, ref, cells, size, span = grid.meshes, grid.ref, grid.cells, grid.size, grid.span
  while grid.at <= grid.count and os.preciseClock() - start < 0.0006 do
    meshes:at(grid.at, ref)
    grid.at = grid.at + 1
    local low, high, n = ref:getStaticAABB()
    if n and n > 0 and low and high and high.x - low.x <= span and high.z - low.z <= span then
      grid.used = grid.used + 1
      for cx = math.floor(low.x / size), math.floor(high.x / size) do
        for cz = math.floor(low.z / size), math.floor(high.z / size) do
          local key = heli.gridKey(cx, cz)
          if (cells[key] or -1e9) < high.y then cells[key] = high.y end
        end
      end
    else
      grid.skipped = grid.skipped + 1
    end
  end
  grid.took = grid.took + os.preciseClock() - start
  if grid.at > grid.count then
    local squares = 0
    for _ in pairs(cells) do squares = squares + 1 end
    grid.done, grid.meshes, grid.ref, grid.squares = true, nil, nil, squares
    ac.log(string.format('[Pursuit] heli-grid meshes=%d used=%d skipped=%d squares=%d frames=%d ms=%.1f', grid.count,
      grid.used, grid.skipped, squares, grid.frames, grid.took * 1000))
  end
end

-- A ray against the track's meshes: the distance to the first one hit (-1 for none), that mesh in `out` if given.
function heli.cast(from, dir, length, out)
  local start = os.preciseClock()
  local d = heli.scene:raycast(render.createRay(from, dir, length), out)
  local took = os.preciseClock() - start
  heli.rays, heli.rayTime, heli.rayCost = heli.rays + 1, heli.rayTime + took, heli.rayCost * 0.9 + took * 100
  return d
end

-- Under x, z: the height of the track's physics from `top` down (`fallback` where there is none), and the highest top
-- of the meshes of its square and the eight around it (-1e9 for none).
function heli.groundAt(x, z, top, fallback)
  heli.rayFrom:set(x, top, z)
  local d = physics.raycastTrack(heli.rayFrom, heli.down, 1500)
  local cells, size, high = heli.grid.cells, heli.grid.size, -1e9
  local cx, cz = math.floor(x / size), math.floor(z / size)
  for i = cx - 1, cx + 1 do
    for k = cz - 1, cz + 1 do
      local mesh = cells[heli.gridKey(i, k)]
      if mesh and mesh > high and mesh < top then high = mesh end
    end
  end
  return d >= 0 and top - d or fallback, high
end

-- Four times a second: the ground under where it is going, under itself and 3 s on its way, and the tops of the meshes
-- there. The floor it keeps `height` m over is the highest ground, or the highest top less `height - clear` where that
-- is higher, so that it passes `clear` m over roofs and trees; it rises at once and comes down slowly. It never goes
-- lower than `low` m over floorHere: the ground under it and on its way, and `clear - low` m over the tops there.
function heli.probe(player)
  local top = math.max(player.position.y, heli.pos.y) + 400
  local P, V = heli.pos, heli.vel
  local here, hereTop = heli.groundAt(P.x, P.z, top, heli.groundHere or player.position.y)
  local ahead, aheadTop = heli.groundAt(P.x + V.x * 3, P.z + V.z * 3, top, here)
  local goal, goalTop = heli.groundAt(heli.goal.x, heli.goal.z, top, player.position.y)
  local roofs = math.max(hereTop, aheadTop, goalTop) + heli.clear - heli.height
  local floor = math.max(goal, here, ahead, player.position.y - 5, roofs)
  heli.floor = floor > (heli.floor or -1e9) and floor or heli.floor + (floor - heli.floor) * 0.3
  heli.groundHere = math.max(here, ahead)
  heli.floorHere = math.max(heli.groundHere, math.max(hereTop, aheadTop) + heli.clear - heli.low)
end

-- In from `from` m off, behind the player or to a side, a little higher than it will fly.
function heli.spawn(player)
  local v = player.velocity
  local speed = math.sqrt(v.x * v.x + v.z * v.z)
  local fx, fz = player.look.x, player.look.z
  if speed > 3 then fx, fz = v.x / speed, v.z / speed end
  local norm = math.sqrt(fx * fx + fz * fz)
  fx, fz = fx / norm, fz / norm
  local a = (math.random() * 2 - 1) * 1.1
  local dx, dz = -fx * math.cos(a) + fz * math.sin(a), -fz * math.cos(a) - fx * math.sin(a)
  local P = heli.pos
  P:set(player.position.x + dx * heli.from, 0, player.position.z + dz * heli.from)
  heli.goal:set(player.position)
  local top = player.position.y + 450
  local ground, roofs = heli.groundAt(P.x, P.z, top, player.position.y)
  heli.groundHere = math.max(ground, player.position.y)
  heli.floor = math.max(heli.groundHere, roofs + heli.clear - heli.height)
  heli.floorHere = math.max(heli.groundHere, roofs + heli.clear - heli.low)
  P.y = heli.floor + heli.height + 25
  heli.vel:set(-dx * 40, 0, -dz * 40)
  heli.yaw, heli.pitch, heli.roll = math.atan2(-dx, -dz), 0, 0
  heli.phase, heli.sees, heli.blindFor, heli.endAt, heli.circling = 'inbound', false, 0, nil, false
  heli.spawnedAt, heli.arrivedAt, heli.fuelAt, heli.lostAt, heli.chatAt = heli.clock, nil, nil, nil, nil
  heli.holder:setVisible(true)
  heli.pose()
  ac.log(string.format('[Pursuit] heli-in distance=%.0f height=%.0f ground=%.1f player=%.1f', heli.from,
    P.y - player.position.y, heli.floor, player.position.y))
end

-- Off to base: away from the player, climbing; gone once far from both the player and the camera (heli.update()).
function heli.leave(why, player)
  heli.phase, heli.sees, heli.leftAt, heli.nextAt = 'leaving', false, heli.clock, heli.clock + heli.again
  local dx, dz = heli.pos.x - player.position.x, heli.pos.z - player.position.z
  local d = math.sqrt(dx * dx + dz * dz)
  if d < 30 then dx, dz, d = heli.look.x, heli.look.z, math.sqrt(heli.look.x ^ 2 + heli.look.z ^ 2) end
  heli.awayX, heli.awayZ = dx / math.max(d, 1e-3), dz / math.max(d, 1e-3)
  ac.log(string.format('[Pursuit] heli-leave reason=%s station=%.0f losses=%d regains=%d', why,
    heli.clock - (heli.arrivedAt or heli.clock), heli.losses, heli.regains))
end

function heli.remove(why)
  ac.log(string.format('[Pursuit] heli-off reason=%s seconds=%.0f', why, heli.clock - (heli.spawnedAt or heli.clock)))
  heli.phase, heli.sees, heli.callAt = 'off', false, nil
  if heli.holder then heli.holder:setVisible(false) end
  heli.beam(false)
  heli.sound(0)
end

-- Calls, arrivals and departures.
function heli.decide(player)
  local chasing, on = state == 'active', heli.settings.on
  if heli.phase == 'off' then
    if heli.callAt and not (chasing and on) then heli.callAt = nil end
    if chasing and on and not heli.callAt and pool.heat >= heli.heat and heli.clock >= heli.nextAt then
      heli.callAt, heli.calls = heli.clock + heli.delay, heli.calls + 1
      ac.log(string.format('[Pursuit] heli-call n=%d heat=%d in=%.0f', heli.calls, pool.heat, heli.delay))
    elseif heli.callAt and heli.clock >= heli.callAt then
      heli.callAt = nil
      heli.spawn(player)
    end
    return
  end
  if not on or state == 'waiting' or state == 'unavailable' then
    heli.remove(on and 'reset' or 'switched-off')
    return
  end
  if heli.phase == 'leaving' then return end
  if chasing then
    if heli.phase == 'tracking' and heli.clock >= heli.fuelAt then heli.leave('fuel', player) end
  else
    -- The chase is over: over a stopped suspect it stays 20 s, else it leaves at once.
    heli.endAt = heli.endAt or heli.clock + (state == 'captured' and heli.sees and 20 or 0)
    if heli.clock >= heli.endAt then heli.leave('end', player) end
  end
end

-- The flight: a point to be at and a speed to match there, the speed it wants from both, and the acceleration it
-- can give (6 m/s2 across, 4 up or down). Over a player it sees (and on the way in: dispatch tells the crew where),
-- else over where it guesses the player is: where it last saw it, carried on the player's way for up to 10 s.
-- Slow (under 6 m/s) it circles that point `ring` m out, 31 s a turn; fast (over 16 m/s) it keeps `ahead` m in front
-- of where the player will be in `lead` s and `side` m to the left, where a chase camera sees it; in between, some of
-- both. It faces its way when fast, else the point.
-- Heat level 5: a point across the road ahead to hold (see heli.blockHeat), or nil.
function heli.blockStart(player)
  local speed = math.sqrt(player.velocity.x ^ 2 + player.velocity.z ^ 2)
  if speed < 15 then return end
  local progress = heli.onLine(player)
  if not progress then return end
  local sign = heli.knownSign
  -- Far enough on that it is there, down and across, 4 s before the player (at 80 m/s, 5 s to come down; 'v0120-*3':
  -- 14 s on, the player passed it 25-50 m up), 500-1200 m along the road.
  local ahead, p, at
  for try = 0, 7 do
    ahead = clamp(speed * (14 + try * 2), 500, 1200)
    p = progressAt(progress, ahead, sign)
    if not p then return end
    at = ac.trackProgressToWorldCoordinate(p)
    if heli.pos:distance(at) / 80 + 9 < ahead / speed and heli.blockClear(p, at, sign) then break end
    if ahead >= 1200 then
      heli.blockNext = heli.clock + 2
      return
    end
  end
  heli.block = {at = at, dir = trackDirection(p, sign), started = heli.clock, ahead = ahead, progress = p, sign = sign}
  heli.blocks = heli.blocks + 1
  ac.log(string.format('[Pursuit] heli-block n=%d ahead=%.0f speed=%.0f', heli.blocks, ahead, speed * 3.6))
end

-- The point is clear: nothing over the road there for 30 m, and the player coming up to it sees it, from 60 and 120 m
-- before it along the road, 1.2 m up (on Imola it held the road behind a bridge, hidden from the player till under the
-- bridge, 'v0120-imola-block4').
function heli.blockClear(p, at, sign)
  local up = vec3(0, 1, 0)
  local from = vec3(at.x, at.y + 1.5, at.z)
  if physics.raycastTrack(from, up, 30) >= 0 or heli.scene and heli.scene:raycast(render.createRay(from, up, 30)) >= 0 then
    return false
  end
  local to = vec3(at.x, at.y + heli.blockHeight, at.z)
  for _, back in ipairs({60, 120}) do
    local q = progressAt(p, -back, sign)
    if q then
      local c = ac.trackProgressToWorldCoordinate(q)
      from:set(c.x, c.y + 1.2, c.z)
      local dir = to - from
      local len = dir:length()
      dir:scale(1 / len)
      if physics.raycastTrack(from, dir, len - 3) >= 0
          or heli.scene and heli.scene:raycast(render.createRay(from, dir, len - 3)) >= 0 then
        return false
      end
    end
  end
  return true
end

function heli.blockEnd(why, player)
  local b = heli.block
  ac.log(string.format('[Pursuit] heli-block-end n=%d why=%s after=%.1f distance=%.0f over-road=%.1f', heli.blocks, why,
    heli.clock - b.started, player.position:distance(b.at), heli.pos.y - b.at.y))
  heli.block, heli.blockNext = nil, heli.clock + heli.blockAgain
end

-- Nothing over the road for 25 m at `at` (physics and meshes).
function heli.clearAbove(at)
  local from, up = vec3(at.x, at.y + 1.5, at.z), vec3(0, 1, 0)
  return physics.raycastTrack(from, up, 25) < 0 and not (heli.scene and heli.scene:raycast(render.createRay(from, up, 25)) >= 0)
end

-- The way along the AI line at the player, or along the player's motion off it; nil under 20 m/s.
function heli.passWay(player)
  local v = player.velocity
  local speed = math.sqrt(v.x * v.x + v.z * v.z)
  if speed < 20 then return end
  local progress = heli.onLine(player)
  local ahead = progress and progressAt(progress, 60, heli.knownSign)
  local at = ahead and ac.trackProgressToWorldCoordinate(ahead) or vec3(player.position):addScaled(v, 60 / speed)
  return vec3(v.x / speed, 0, v.z / speed), speed, at
end

function heli.passStart(player)
  local dir, speed, ahead = heli.passWay(player)
  if not dir or speed > heli.dash - 10 then return false end
  if not heli.clearAbove(player.position) or not heli.clearAbove(ahead) then return false end
  heli.pass = {stage = 'behind', started = heli.clock, dir = dir, checkAt = heli.clock + 0.5}
  heli.passes = heli.passes + 1
  ac.log(string.format('[Pursuit] heli-pass n=%d speed=%.0f', heli.passes, speed * 3.6))
  return true
end

function heli.passEnd(why, player)
  local s = heli.pass
  ac.log(string.format('[Pursuit] heli-pass-end n=%d why=%s after=%.1f pushed=%s strong=%s closest-side=%.1f up=%.1f',
    heli.passes, why, heli.clock - s.started, tostring(s.pushed ~= nil), tostring(s.strong or false), s.closest or -1,
    s.closestUp or -1))
  heli.pass, heli.blockNext = nil, heli.clock + heli.blockAgain
end

-- The run from behind: its stage, the way, and the downwash on the car (once a frame, not in a replay).
function heli.passStep(player, dt)
  local s = heli.pass
  local dir, speed = heli.passWay(player)
  if dir then s.dir = dir end
  local P, at = heli.pos, player.position
  local dx, dz = P.x - at.x, P.z - at.z
  local along = dx * s.dir.x + dz * s.dir.z
  if heli.phase ~= 'tracking' or state ~= 'active' then return heli.passEnd('chase', player) end
  if heli.clock - s.started > heli.passFor then return heli.passEnd('time', player) end
  if s.stage == 'run' and along > 80 then return heli.passEnd('done', player) end
  if heli.clock >= s.checkAt then
    s.checkAt = heli.clock + 0.5
    local _, _, ahead = heli.passWay(player)
    if not heli.clearAbove(at) or ahead and not heli.clearAbove(ahead) then
      return heli.passEnd('overhead', player)
    end
  end
  if s.stage == 'behind' and along < -heli.passBack + 25 and along > -heli.passBack - 40 then
    s.stage = 'run'
    hud.show('直升机低空逼近', '旋翼下洗气流可能导致车辆失控', 'heli', hud.colors.red, 3)
    ac.log(string.format('[Pursuit] heli-pass-run n=%d over-car=%.1f', heli.passes, P.y - at.y))
  end
  local side = dx * s.dir.z - dz * s.dir.x
  if s.stage == 'run' and math.abs(along) < 15 then
    local miss = math.abs(side)
    if not s.closest or miss < s.closest then s.closest, s.closestUp = miss, P.y - at.y end
  end
  if s.stage == 'run' and not s.pushed and math.abs(along) < heli.passReach and math.abs(side) < heli.passReach
      and P.y - at.y < heli.passHeight + 6 then
    s.strong = math.random() < heli.spinShare
    s.pushed, s.push = heli.clock, (math.random() < 0.5 and 1 or -1) * (s.strong and heli.pushStrong or heli.pushWeak)
    heli.pushes = heli.pushes + 1
    s.look = vec3(player.look)
    ac.log(string.format('[Pursuit] heli-push n=%d strong=%s speed=%.0f over-car=%.1f', heli.passes,
      tostring(s.strong), player.speedKmh, P.y - at.y))
  end
  if s.pushed and heli.clock - s.pushed < heli.pushFor then
    -- Sideways to the car, at its nose: it turns the car as well as moving it.
    local side, look = player.side, player.look
    local m = (player.mass > 0 and player.mass or 1300) * s.push * dt * DRIVE.physicsRate
    heli.pushForce:set(side.x * m, 0, side.z * m)
    heli.pushPoint:set(at.x + look.x * 1.6, at.y + 0.3, at.z + look.z * 1.6)
    physics.addForce(0, heli.pushPoint, false, heli.pushForce, false)
  elseif s.pushed and not s.told and heli.clock - s.pushed > 1.5 then
    s.told = true
    local v = player.velocity
    local slip = math.deg(math.acos(clamp((v.x * player.look.x + v.z * player.look.z)
      / math.max(1, math.sqrt(v.x * v.x + v.z * v.z)), -1, 1)))
    local turned = math.deg(math.acos(clamp(s.look.x * player.look.x + s.look.z * player.look.z, -1, 1)))
    ac.log(string.format('[Pursuit] heli-push-after n=%d slip=%.0f turned=%.0f speed=%.0f', heli.passes, slip, turned,
      player.speedKmh))
  end
end

-- Once a frame: start or end the hold across the road or the run from behind.
function heli.blockCheck(player, dt)
  if heli.pass then return heli.passStep(player, dt) end
  local b = heli.block
  if b then
    local dx, dz = player.position.x - b.at.x, player.position.z - b.at.z
    -- Past it: along the AI line (on a winding road a point 700 m on may lie behind the player in a straight line:
    -- three holds of 'v0120-*3' ended so at once), or off the line within 60 m and beyond it.
    local coords, gone = ac.worldCoordinateToTrack(player.position), nil
    if coords.z >= 0 and math.abs(coords.x) <= 1.6 then
      local gap = (coords.z - b.progress) * b.sign
      if closedTrack then gap = (gap + 0.5) % 1 - 0.5 end
      gone = gap * trackLength > 15
    else
      gone = dx * dx + dz * dz < 60 * 60 and dx * b.dir.x + dz * b.dir.z > 15
    end
    if heli.phase ~= 'tracking' or state ~= 'active' then
      heli.blockEnd('chase', player)
    elseif gone then
      heli.blockEnd('passed', player)
    elseif heli.clock - b.started > heli.blockFor then
      heli.blockEnd('time', player)
    elseif dx * dx + dz * dz > 1000 * 1000 then
      heli.blockEnd('far', player)
    end
  elseif heli.phase == 'tracking' and heli.sees and state == 'active' and pool.heat >= heli.blockHeat
      and heli.clock >= heli.blockNext then
    if math.random() < heli.passShare and heli.passStart(player) then return end
    heli.blockStart(player)
  end
end

function heli.fly(player, dt)
  local P, V, goal, match = heli.pos, heli.vel, heli.goal, heli.match
  local at = player.position
  local block, pass = heli.block, heli.pass
  if pass then
    local d, v = pass.dir, player.velocity
    if pass.stage == 'behind' then
      goal:set(at.x - d.x * heli.passBack, at.y + heli.passHeight + 10, at.z - d.z * heli.passBack)
    else
      -- 35 m on: from 120 m on it cut across bends and went over the car 10 m or more to its side, 0 pushes in 5
      -- ('v0120-imola-pass5').
      goal:set(at.x + d.x * 35, at.y + heli.passHeight, at.z + d.z * 35)
    end
    match:set(v.x, 0, v.z)
  elseif block then
    local bx, bz = block.at.x - P.x, block.at.z - P.z
    block.near = bx * bx + bz * bz < 350 * 350
    goal:set(block.at.x, block.near and block.at.y + heli.blockHeight
      or math.max((heli.floor or block.at.y) + heli.height, block.at.y + heli.height), block.at.z)
    match:set(0, 0, 0)
  elseif heli.phase == 'leaving' then
    goal:set(P.x + heli.awayX * 800, P.y + 60, P.z + heli.awayZ * 800)
    match:set(0, 0, 0)
  else
    local vel = player.velocity
    if heli.phase == 'tracking' and not heli.sees then
      -- Searching: where the player would be by now, driving on along the AI line at the speed it was last known to
      -- go (for `searchFor` s, then it circles there). Off the line, straight on for 10 s. Going straight on, it lost
      -- the player for good on the Nordschleife's bends ('v0110h-nord3').
      local since = heli.clock - (heli.knownAt or heli.clock)
      local v = heli.knownVel
      local speed = math.sqrt(v.x * v.x + v.z * v.z)
      local progress = heli.knownProgress
        and progressAt(heli.knownProgress, speed * math.min(since, heli.searchFor), heli.knownSign)
      if progress then
        at = heli.guess:set(ac.trackProgressToWorldCoordinate(progress))
        local dir = trackDirection(progress, heli.knownSign)
        vel = since < heli.searchFor and heli.guessVel:set(dir.x * speed, 0, dir.z * speed) or heli.zero
      else
        since = math.min(since, 10)
        at = heli.guess:set(heli.known):addScaled(heli.knownVel, since)
        vel = since < 10 and heli.knownVel or heli.zero
      end
    end
    local speed = math.sqrt(vel.x * vel.x + vel.z * vel.z)
    local fx, fz = heli.look.x, heli.look.z
    if speed > 3 then fx, fz = vel.x / speed, vel.z / speed end
    local norm = math.max(math.sqrt(fx * fx + fz * fz), 1e-3)
    fx, fz = fx / norm, fz / norm
    local slow = clamp(1 - (speed - 6) / 10, 0, 1)
    if slow > 0 then
      if not heli.circling then heli.circling, heli.orbit = true, math.atan2(P.x - at.x, P.z - at.z) end
      heli.orbit = heli.orbit + dt * 0.2 * slow
    else
      heli.circling = false
    end
    local ox, oz = math.sin(heli.orbit) * heli.ring, math.cos(heli.orbit) * heli.ring
    local bx, bz = fx * heli.ahead + fz * heli.side, fz * heli.ahead - fx * heli.side
    goal:set(at.x + vel.x * heli.lead + ox * slow + bx * (1 - slow),
      (heli.floor or at.y) + heli.height + math.sin(heli.clock * 0.13) * 3,
      at.z + vel.z * heli.lead + oz * slow + bz * (1 - slow))
    match:set(vel.x, 0, vel.z)
    -- 0.12.0: while it sees the player and the game's camera is with the player, where that camera looks, `side` m
    -- to its left, as far out as puts it `view` degrees up from the camera (90-230 m): kept in front of the player by
    -- the player's speed and way it was 13 % of the time on Imola ('v0120-imola2'), the test car braking from 240 to
    -- under 10 km/h for corners and its way swinging round in them.
    local eye = sim.cameraPosition
    if heli.sees and heli.phase == 'tracking' and eye:distance(at) < 40 then
      local look, cd = sim.cameraLook, heli.camDir
      local lx, lz = look.x, look.z
      local ln = math.sqrt(lx * lx + lz * lz)
      if ln > 0.2 then
        local k = heli.camSeen and math.min(1, dt * 1.2) or 1
        cd:set(cd.x + (lx / ln - cd.x) * k, 0, cd.z + (lz / ln - cd.z) * k)
        cd:normalize()
        heli.camSeen = true
      end
      local up = goal.y - eye.y
      local far = clamp(up / math.tan(math.rad(heli.view)), 90, 230)
      goal.x, goal.z = eye.x + cd.x * far + cd.z * heli.side, eye.z + cd.z * far - cd.x * heli.side
    else
      heli.camSeen = false
    end
  end
  heli.target = at
  local want = heli.want
  want:set(match.x + (goal.x - P.x) * 0.4, 0, match.z + (goal.z - P.z) * 0.4)
  local h = math.sqrt(want.x * want.x + want.z * want.z)
  local pv = player.velocity
  local chasing = heli.phase == 'tracking' and (block or heli.sees and pv.x * pv.x + pv.z * pv.z < heli.speed * heli.speed)
  local top, accel = chasing and heli.dash or heli.speed, chasing and heli.accel or 6
  if pass then
    top, accel = math.min(heli.dash + 18, math.sqrt(pv.x * pv.x + pv.z * pv.z) + heli.passGain), heli.accel + 3
  end
  if h > top then want:set(want.x * top / h, 0, want.z * top / h) end
  want.y = clamp((goal.y - P.y) * 0.5, (block or pass) and -12 or -6, heli.climb)
  local ax, az = (want.x - V.x) * 1.1, (want.z - V.z) * 1.1
  local a = math.sqrt(ax * ax + az * az)
  if a > accel then ax, az = ax * accel / a, az * accel / a end
  local ay = clamp((want.y - V.y) * 1.5, (block or pass) and -7 or -4, 4)
  V:set(V.x + ax * dt, V.y + ay * dt, V.z + az * dt)
  P:addScaled(V, dt)
  local low = block and block.near and math.max(block.at.y + heli.blockHeight - 1, (heli.groundHere or block.at.y) + 3)
    or pass and math.max(at.y + heli.passHeight - 1, (heli.groundHere or at.y) + 4)
    or (heli.floorHere or P.y) + heli.low
  if P.y < low then
    P.y = P.y + (low - P.y) * math.min(1, dt * 3)
    if V.y < 0 then V.y = 0 end
  end
  -- Heading, then the attitude from the acceleration: the nose down to speed up and somewhat at speed, banked into
  -- turns.
  local hs = math.sqrt(V.x * V.x + V.z * V.z)
  local face = math.atan2(at.x - P.x, at.z - P.z)
  local course = math.atan2(V.x, V.z)
  local wantYaw = heli.phase == 'leaving' and course or face + heli.angle(course - face) * clamp((hs - 8) / 12, 0, 1)
  -- Holding the road: across it once slow.
  if block and hs < 15 then wantYaw = math.atan2(block.dir.z, -block.dir.x) end
  heli.yaw = heli.yaw + clamp(heli.angle(wantYaw - heli.yaw) * 1.5, -0.8, 0.8) * dt
  local cy, sy = math.cos(heli.yaw), math.sin(heli.yaw)
  local forward, left = ax * sy + az * cy, ax * cy - az * sy
  local pitch = clamp(math.atan(forward / 9.81) + (V.x * sy + V.z * cy) / heli.speed * 0.1, -0.22, 0.3)
  local roll = clamp(math.atan(-left / 9.81), -0.45, 0.45)
  local k = math.min(1, dt * 2)
  heli.pitch, heli.roll = heli.pitch + (pitch - heli.pitch) * k, heli.roll + (roll - heli.roll) * k
end

-- The node from yaw, pitch (nose down) and roll (right side down); `eye` is the searchlight, where the crew looks
-- from.
function heli.pose()
  local cy, sy = math.cos(heli.yaw), math.sin(heli.yaw)
  local cp, sp = math.cos(heli.pitch), math.sin(heli.pitch)
  local cr, sr = math.cos(heli.roll), math.sin(heli.roll)
  local ux, uy, uz = sy * sp, cp, cy * sp
  heli.look:set(sy * cp, -sp, cy * cp)
  heli.up:set(ux * cr - cy * sr, uy * cr, uz * cr + sy * sr)
  heli.left:set(cy * cr + ux * sr, uy * sr, -sy * cr + uz * sr)
  heli.holder:setPosition(heli.pos)
  heli.holder:setOrientation(heli.look, heli.up)
  local at = heli.lampAt
  heli.eye:set(heli.pos):addScaled(heli.left, at.x):addScaled(heli.up, at.y):addScaled(heli.look, at.z)
end

-- Rotors and lights: the red beacons flash once a second; the police lights, red and blue in turn, while `lit`.
function heli.spin(dt, clock, lit)
  heli.rotorAngle = (heli.rotorAngle + dt * 21) % (2 * math.pi)
  heli.tailAngle = (heli.tailAngle + dt * 47) % (2 * math.pi)
  heli.rotor:setRotation(heli.axisY, heli.rotorAngle)
  heli.blur:setRotation(heli.axisY, -heli.rotorAngle * 0.2)
  heli.tail:setRotation(heli.axisX, heli.tailAngle)
  local phase = (clock * 1.6) % 1
  heli.glowSet('beacon', clock % 1.1 < 0.1)
  heli.glowSet('police_red', lit and (phase < 0.1 or phase > 0.18 and phase < 0.28))
  heli.glowSet('police_blue', lit and (phase > 0.5 and phase < 0.6 or phase > 0.68 and phase < 0.78))
  heli.lit = lit
end

function heli.glowSet(name, on)
  on = on == true
  if heli.glowOn[name] == on then return end
  heli.glowOn[name] = on
  heli.glow[name]:setMaterialProperty('ksEmissive', on and heli.colors[name] or heli.colors.off)
end

-- A mesh the crew can see through: see-through foliage and fences (alpha-tested or transparent), and meshes only
-- for physics.
function heli.seeThrough(mesh)
  if mesh:isTransparent() or mesh:isPhysicsOnlyMesh() then return true end
  local shader = mesh:shaderName() or ''
  local low = shader:lower()
  return shader:find('AT', 1, true) ~= nil or low:find('tree', 1, true) ~= nil or low:find('grass', 1, true) ~= nil
end

-- Whether the crew sees the player: within range (`sight`, or `search` while it looks for a player it lost) and
-- nothing between the searchlight and the car's roof: no physics of the track, looked at each time, and no solid
-- mesh, through two layers of foliage at most, as at the edge of a wood but not into it. The meshes are looked at as
-- often as that costs 3 ms a second (on Imola each time, on C1 about once a second), and what they showed holds 2 s
-- at most; physics in the way counts only if the meshes were not looked at this time or show something there too.
-- Returns whether, why not ('far', 'solid', 'trees') and the distance.
function heli.clearTo(player)
  local top = player.aabbSize.y > 0.5 and player.aabbCenter.y + player.aabbSize.y * 0.45 or 1.2
  local ex, ey, ez = heli.eye.x, heli.eye.y - 0.4, heli.eye.z
  local dx = player.position.x + player.up.x * top - ex
  local dy = player.position.y + player.up.y * top - ey
  local dz = player.position.z + player.up.z * top - ez
  local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
  local range = (heli.sees or heli.phase == 'inbound') and heli.sight or heli.search
  if dist > range then return false, 'far', dist end
  local dir, from = heli.rayDir:set(dx / dist, dy / dist, dz / dist), heli.rayFrom:set(ex, ey, ez)
  heli.looks = heli.looks + 1
  local physicsHit = physics.raycastTrack(from, dir, dist - 1.5) >= 0
  local now = heli.clock
  local fresh = now >= heli.meshesAt
  if fresh then
    local start = os.preciseClock()
    heli.meshesWhy = heli.meshesBlock(from, dir, dist - 1.5)
    heli.meshesAt, heli.meshesUntil = now + (os.preciseClock() - start) * 1000 / 3, now + 2
    heli.meshLooks, heli.meshBlocks = heli.meshLooks + 1, heli.meshBlocks + (heli.meshesWhy and 1 or 0)
  end
  if physicsHit then
    heli.physicsBlocks = heli.physicsBlocks + 1
    -- Physics that no mesh shows, as an invisible wall, does not hide the player when the meshes were looked at
    -- just now: on the Nordschleife the test found no mesh on 11 of 12 rays the physics stopped ('v0110h-nord4').
    if not fresh then return false, 'solid', dist end
    if heli.meshesWhy then return false, heli.meshesWhy, dist end
    heli.unseenPhysics = heli.unseenPhysics + 1
  end
  if heli.meshesWhy and now < heli.meshesUntil then return false, heli.meshesWhy, dist end
  return true, nil, dist
end

-- Why the track's meshes hide the end of a ray ('solid', 'trees'), nil if they do not. Moves `from`.
function heli.meshesBlock(from, dir, left)
  local soft = 0
  for _ = 1, 5 do
    local d = heli.cast(from, dir, left, heli.hit)
    if d < 0 then return nil end
    if not heli.seeThrough(heli.hit) then return 'solid' end
    soft = soft + 1
    if soft > 2 then return 'trees' end
    from:addScaled(dir, d + 0.3)
    left = left - d - 0.3
    if left <= 0 then return nil end
  end
  return nil
end

-- Something over the player within 40 m: a tunnel, a bridge, a roof. The physics, and the meshes where a ray against
-- them costs under 1 ms.
function heli.covered(player)
  heli.rayFrom:set(player.position):addScaled(player.up, 1.5)
  if physics.raycastTrack(heli.rayFrom, heli.axisY, 40) >= 0 then return true end
  return heli.rayCost < 1 and heli.cast(heli.rayFrom, heli.axisY, 40) >= 0
end

-- The player's progress along the AI line, and in heli.knownSign the way it drives along it (1 the line's own, -1
-- against it); nil off the road or where there is no AI line.
function heli.onLine(player)
  if not trackLength or trackLength <= 0 then return nil end
  local coords = ac.worldCoordinateToTrack(player.position)
  if coords.z < 0 or math.abs(coords.x) > 1.6 or math.abs(coords.y) > 8 then return nil end
  local dir, v = trackDirection(coords.z, 1), player.velocity
  heli.knownSign = v.x * dir.x + v.z * dir.z >= 0 and 1 or -1
  return coords.z
end

-- Where the crew knows the player to be: seen from the air, or told by units within ESCAPE_DISTANCE m of the player
-- (as close as the escape rule has it, see pursuitStep()); heli.fly() searches on from there. Searching from where
-- it had seen the player last, it lost the player both times on C1 for good: walls and the road above hid the player
-- slowed down to 43 and 1 km/h, and it circled there while the player drove on at 200 km/h ('v0110h-c1-night4').
function heli.know(player, now)
  heli.knownAt = now
  heli.known:set(player.position)
  heli.knownVel:set(player.velocity)
  heli.knownProgress = heli.onLine(player)
end

-- Five times a second: seen or not. Lost after `blind` s unseen; the radio says how (outrun, under cover, out of
-- sight) and when it has the player again.
function heli.watch(player, step)
  local clear, why, dist = heli.clearTo(player)
  heli.distance, heli.why = dist, why
  local now = heli.clock
  if clear then
    heli.blindFor = 0
    heli.know(player, now)
    if not heli.sees then
      heli.sees = true
      if heli.phase == 'inbound' then
        heli.phase, heli.arrivedAt, heli.fuelAt = 'tracking', now, now + heli.station
        heli.chatAt = now + 20
      else
        heli.regains, heli.chatAt = heli.regains + 1, math.max(heli.chatAt or 0, now + 15)
      end
      ac.log(string.format('[Pursuit] heli-sees phase=%s distance=%.0f height=%.0f in=%.0f', heli.phase, dist,
        heli.pos.y - player.position.y, now - (heli.lostAt or heli.spawnedAt)))
    end
    -- While it sees the player, the crew calls the way now and then (the radio keeps it from crowding out others).
    if heli.phase == 'tracking' and now >= (heli.chatAt or 0) then
      heli.chatAt = now + 25 + math.random() * 10
    end
  elseif heli.sees then
    heli.blindFor = heli.blindFor + step
    if heli.blindFor >= heli.blind then
      heli.sees, heli.lostAt, heli.losses = false, now, heli.losses + 1
      local cover = why ~= 'far' and heli.covered(player)
      heli.lostWhy = why == 'far' and 'far' or cover and 'cover' or why
      ac.log(string.format('[Pursuit] heli-lost why=%s distance=%.0f speed=%.0f player=%.0f', heli.lostWhy, dist,
        heli.vel:length() * 3.6, player.speedKmh))
    end
  end
  if not clear and heli.unitsNear then heli.know(player, now) end
end

-- The searchlight: a spot from `eye` along `aim`; the lamp on the model turns with it (L, U, F: the model's left, up
-- and forward). 0.12.0: by `day` too (heli.settings.light), four times as bright then and without shadows (they do
-- not show in sunlight and cost a shadow map a frame); the light starts 5 m out along the beam, clear of the fuselage,
-- now that the helicopter flies in front of the player and shines back past itself.
function heli.beam(on, eye, aim, L, U, F, day)
  local light = heli.light
  if on and not light then
    light = ac.LightSource(ac.LightType.Regular)
    light.spot, light.spotSharpness = 18, 0.65
    light.range, light.fadeAt, light.fadeSmooth = 260, 700, 150
    light.volumetricLight, light.shadows, light.showInReflections = true, true, false
    light.color = heli.colors.off
    heli.light = light
  end
  heli.beamOn = on and light ~= nil
  if light then
    if on then
      light.position = heli.lightAt:set(eye):addScaled(aim, 5)
      light.direction, light.color = aim, day and heli.colors.beamDay or heli.colors.beam
      if heli.beamShadows ~= not day then
        heli.beamShadows = not day
        light.shadows = heli.beamShadows
      end
    elseif heli.beamWasOn ~= false then
      light.color = heli.colors.off
    end
  end
  heli.beamWasOn = heli.beamOn
  if not heli.lamp or not L then return end
  local lx, ly, lz = 0, -0.3, 0.95
  if on then lx, ly, lz = aim:dot(L), math.min(aim:dot(U), -0.1), aim:dot(F) end
  heli.lampDir:set(lx, ly, lz):normalize()
  heli.lamp:setOrientation(heli.lampDir, math.abs(heli.lampDir.y) < 0.95 and heli.axisY or heli.axisZ)
end

-- Where the beam points: at the player while seen (and on the way in), else sweeping round the point the crew
-- searches; it follows at a lag.
function heli.aimAt(player, dt)
  local tx, ty, tz
  if heli.sees or heli.phase == 'inbound' then
    tx, ty, tz = player.position.x, player.position.y + 0.5, player.position.z
  else
    local t, at = heli.clock * 0.8, heli.target or player.position
    tx, ty, tz = at.x + math.sin(t) * 22, at.y, at.z + math.cos(t * 0.7) * 22
  end
  local dx, dy, dz = tx - heli.eye.x, ty - heli.eye.y, tz - heli.eye.z
  local d = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-3)
  local a, k = heli.aimDir, math.min(1, dt * 4)
  a:set(a.x + (dx / d - a.x) * k, a.y + (dy / d - a.y) * k, a.z + (dz / d - a.z) * k):normalize()
end

-- The rotors' sound: a loop of its own (audio/heli_rotor.ogg, made by work\heli\make_rotor_sound.py), 3D, under the
-- radio as the sirens are.
function heli.openSound()
  if heli.audio ~= nil then return heli.audio end
  local ok, event = pcall(ac.AudioEvent.fromFile, {filename = heli.soundFile, use3D = true, loop = true,
    minDistance = 40, maxDistance = 2500, dopplerEffect = 0.6}, true)
  heli.audio = ok and event and event:isValid() and event or false
  if heli.audio then
    heli.audio.volume = 0
    heli.audio:setVolumeMultipliers(0.75, 1, 1)
  else
    ac.warn('[Pursuit] heli sound unavailable: ' .. tostring(event))
  end
  return heli.audio
end

function heli.sound(level, pos, look, up, vel)
  local audio = heli.audio
  if level <= 0 then
    if audio then audio.volume = 0 end
    return
  end
  audio = heli.openSound()
  if not audio then return end
  audio:setPosition(pos or heli.pos, look or heli.look, up or heli.up, vel or heli.vel)
  audio.volume = level * heli.volume
  if not heli.soundStarted then
    heli.soundStarted = true
    audio:start()
    audio:resume()
  end
end

-- Every frame but in a replay (see heli.replay()).
function heli.update(dt)
  if heli.holder == nil then heli.load() end
  if sim.isPaused or sim.isInMainMenu or dt <= 0 then
    heli.sound(0)
    return
  end
  heli.clock = heli.clock + dt
  local player = ac.getCar(0)
  if not heli.model or not player then return end
  if heli.settings.on and not heli.grid.done then heli.gridStep() end
  heli.decide(player)
  if heli.phase == 'off' then return end
  if heli.clock >= (heli.probeAt or 0) then
    heli.probeAt = heli.clock + 0.25
    heli.probe(player)
  end
  heli.blockCheck(player, dt)
  heli.fly(player, dt)
  heli.pose()
  if heli.phase ~= 'leaving' and heli.clock >= (heli.watchAt or 0) then
    heli.watchAt = heli.clock + 0.2
    heli.watch(player, 0.2)
  end
  if heli.clock >= (heli.nightAt or 0) then
    heli.nightAt = heli.clock + 5
    heli.night = ac.getSkyFeatureDirection(ac.SkyFeature.Sun).y < 0.05
  end
  heli.aimAt(player, dt)
  heli.beam((heli.night or heli.settings.light) and heli.phase ~= 'leaving', heli.eye, heli.aimDir, heli.left, heli.up,
    heli.look, not heli.night)
  heli.spin(dt, heli.clock, heli.phase ~= 'leaving' and state ~= 'escaped')
  heli.sound(1)
  if heli.phase == 'leaving' and (heli.clock - heli.leftAt > 75 or heli.pos:distance(player.position) > 1600
      and heli.pos:distance(sim.cameraPosition) > 1600) then
    heli.remove('gone')
  end
end

-- Replays: the helicopter frame by frame (where, which way, its beam and lights), drawn from that in a replay, its
-- rotors turning and its sound on the replay's clock (silent while the replay is paused). Shown only with `shown` at
-- 255: CSP blends stream values between frames, and the frame it came in from far away would be drawn half way.
heli.stream = ac.ReplayStream({pos = ac.StructItem.vec3(), look = ac.StructItem.vec3(), up = ac.StructItem.vec3(),
  aim = ac.StructItem.vec3(), shown = ac.StructItem.uint8(), beam = ac.StructItem.uint8(), lit = ac.StructItem.uint8()})

function heli.record()
  local s = heli.stream
  if not s then return end
  local shown = heli.phase ~= 'off' and heli.model ~= nil
  s.shown = shown and 255 or 0
  if not shown then return end
  s.pos:set(heli.pos)
  s.look:set(heli.look)
  s.up:set(heli.up)
  s.aim:set(heli.aimDir)
  s.beam = heli.beamOn and 255 or 0
  s.lit = heli.lit and 255 or 0
end

function heli.replay()
  local s = heli.stream
  if not s or not heli.model then return end
  local shown = s.shown > 250
  if heli.replayShown ~= shown then
    heli.replayShown = shown
    heli.holder:setVisible(shown)
    heli.rPrev:set(s.pos)
  end
  if not shown then
    heli.beam(false)
    heli.sound(0)
    return
  end
  local dt = sim.dt
  local P, F, U, L = heli.rPos:set(s.pos), heli.rLook:set(s.look):normalize(), heli.rUp:set(s.up), heli.rLeft
  U:addScaled(F, -U:dot(F)):normalize()
  L:set(U.y * F.z - U.z * F.y, U.z * F.x - U.x * F.z, U.x * F.y - U.y * F.x)
  heli.holder:setPosition(P)
  heli.holder:setOrientation(F, U)
  heli.spin(dt, equipmentClock, s.lit > 127)
  local at = heli.lampAt
  heli.rEye:set(P):addScaled(L, at.x):addScaled(U, at.y):addScaled(F, at.z)
  local clock = os.preciseClock()
  if clock >= (heli.replayNightAt or 0) then
    heli.replayNightAt = clock + 5
    heli.replayNight = ac.getSkyFeatureDirection(ac.SkyFeature.Sun).y < 0.05
  end
  heli.beam(s.beam > 127, heli.rEye, heli.rAim:set(s.aim):normalize(), L, U, F, not heli.replayNight)
  if dt > 0 and not sim.isInMainMenu then
    heli.rVel:set((P.x - heli.rPrev.x) / dt, (P.y - heli.rPrev.y) / dt, (P.z - heli.rPrev.z) / dt)
    -- A jump in the replay is not a speed (the Doppler effect would whine for a frame).
    if heli.rVel:lengthSquared() > 120 * 120 then heli.rVel:set(0, 0, 0) end
    heli.sound(1, P, F, U, heli.rVel)
  else
    heli.sound(0)
  end
  heli.rPrev:set(P)
end

function heli.leaveReplay()
  heli.replayShown = nil
  if heli.holder then heli.holder:setVisible(heli.phase ~= 'off') end
  heli.beam(false)
  heli.sound(0)
end

ac.onRelease(function ()
  if heli.audio then heli.audio:dispose() end
  if heli.light then heli.light:dispose() end
  if heli.holder then heli.holder:dispose() end
end)

function script.update(dt)
  preloadAudio()
  buildReverseSpline()
  equipmentClock = equipmentClock + dt
  updateEquipment(dt)
  if not sim.isReplayActive then heli.update(dt) end
  if state == 'captured' or state == 'escaped' or state == 'unavailable' then return end
  if sim.isPaused or sim.isInMainMenu or sim.isReplayActive or dt <= 0 then return end
  accumulator = math.min(accumulator + dt, 0.25)
  if accumulator >= UPDATE_STEP then
    local step = accumulator
    accumulator = 0
    pursuitStep(step)
  end
  if state == 'active' then driveUnits(dt) end
end

-- ---------------------------------------------------------------------------------------------
-- HUD (0.6.0): what a driver on the run would know, and nothing of what each unit is doing. Drawn in the manner of
-- CSP's own modes (rally, overtake): no panels, CSP's icons, thin flat bars, and the text plain white and bold in the
-- system font, without an outline. (A metal look with drawn plates, then outlined text, were tried in 0.6.0
-- development and dropped.) The icons and bars carry the colour, one meaning each: red busted, blue evade and
-- cooldown, green away, amber warnings; not the theme's accent colour, which may itself be red. At the bottom middle (a mirror app often sits at the top): the busted side of the meter fills while the
-- player is stopped with police close, the evade side as the nearest police car falls behind; with every unit out of
-- range the meter turns into the cooldown, and once that runs out the player is away. Above it the state, the heat
-- level (HEAT, 0.7.0) and the pursuit time; below it the cars on the player's tail. Changes of state and of the heat
-- level come as messages in the upper middle, warnings above the meter. Sizes are for 1080 p and scale with the screen.

hud.settings = ac.storage({
  meter = true, banner = true, warnings = true, gains = true,
  meterX = 0.5, meterY = 1, bannerX = 0.5, bannerY = 0.2,
  warningsX = 0.5, warningsY = 0.9,
  gainsX = 0.625, gainsY = 0.905
}, 'hud.')
hud.settings.meter, hud.settings.banner, hud.settings.warnings, hud.settings.gains =
  CONFIG.hudMeter, CONFIG.hudBanner, CONFIG.hudWarnings, CONFIG.hudGains
hud.colors = {
  text = rgbm(1, 1, 1, 1),
  track = rgbm(1, 1, 1, 0.22),
  red = rgbm(1, 0.36, 0.32, 1),
  blue = rgbm(0.38, 0.66, 1, 1),
  amber = rgbm(1, 0.74, 0.32, 1),
  green = rgbm(0.45, 0.88, 0.55, 1),
  dim = rgbm(1, 1, 1, 0.45)
}
-- The heat's colour by level, amber to red (0.8.0), and the flame's core.
hud.heatColors = {rgbm(1, 0.78, 0.34, 1), rgbm(1, 0.66, 0.28, 1), rgbm(1, 0.54, 0.24, 1), rgbm(1, 0.44, 0.22, 1),
  rgbm(1, 0.32, 0.24, 1)}
hud.flameCore = rgbm(1, 0.92, 0.62, 1)

-- What the HUD shows, from the mode's state. A test can set hud.preview to draw a state of its own.
function hud.collect()
  if hud.preview then return hud.preview end
  local view = hud.view or {}
  hud.view = view
  local units, nearest = 0, math.huge
  for _, entry in ipairs(opponents) do
    if entry.distance then
      nearest = math.min(nearest, entry.distance)
      -- Cars on the player's tail: one standing in a roadblock ahead is not given away.
      if entry.distance < ESCAPE_DISTANCE and not entry.parked then units = units + 1 end
    end
  end
  local active = state == 'active'
  view.state, view.status, view.units, view.heat = state, status, units, pool.heat
  -- How far the heat points are towards the next level (0.9.0), and the points just gained.
  local from, to = HEAT.points[pool.heat], pool.heat < HEAT.top and HEAT.points[pool.heat + 1] or nil
  view.heatProgress = active and to and clamp((pool.heatPoints - from) / (to - from), 0, 1) or nil
  view.gains = pool.gains
  view.busted = clamp(math.max(capturedFor / CAPTURE_SECONDS, pin.slowFor / DRIVE.slowCaptureTime), 0, 1)
  view.pinned = active and elapsed < pin.endsAt
  -- With every unit back in the pool the player is as far away as can be.
  view.evade = nearest < math.huge and clamp(nearest / ESCAPE_DISTANCE, 0, 1) or (#opponents == 0 and 1 or 0)
  view.cooldown = clearFor > 0 and clamp(clearFor / ESCAPE_SECONDS, 0, 1) or nil
  view.cooldownLeft = math.max(0, ESCAPE_SECONDS - clearFor)
  -- Out of range of every unit but too slow for the cooldown to run (see pursuitStep()).
  view.slow = active and clearFor == 0 and nearest >= ESCAPE_DISTANCE
  -- The helicopter (0.11.0): 'sees' while its crew sees the player, else what it does ('inbound', 'tracking' when it
  -- has lost the player, 'leaving'); heliBlocks when it alone keeps the cooldown from running.
  view.heli = active and heli.phase ~= 'off' and (heli.sees and 'sees' or heli.phase) or nil
  view.heliBlocks = view.slow and heli.sees
  view.time = route.startedAt and (route.endedAt or elapsed) - route.startedAt or 0
  -- Warnings: a roadblock ahead within sight (an ambush is not given away), a hit, spiked tyres.
  local block = deploy.active
  local ahead = active and block and block.kind ~= 'wait' and route.player and route.player.z >= 0
    and signedGap(block.progress, route.player.z)
  view.roadblock = ahead and ahead > 0 and ahead < 450 and ahead or nil
  -- The Rhino coming at the player (0.7.0), from 350 m.
  local rhino = active and pool.charging
  view.rhino = rhino and rhino.distance and rhino.gap > 0 and rhino.gap < 350 and rhino.gap or nil
  view.hit = active and elapsed < contactFlashUntil and spikeGripUntil <= elapsed
  view.spiked = active and spikeGripUntil > elapsed
  return view
end

function hud.show(title, subtitle, icon, color, seconds)
  hud.banner = {title = title, subtitle = subtitle, icon = icon, color = color, seconds = seconds,
    at = os.preciseClock()}
end

-- Messages for changes of state, worked out from what the HUD shows.
function hud.track(view)
  local last, c, now = hud.last, hud.colors, os.preciseClock()
  if view.state ~= last.state then
    if view.state == 'active' then
      hud.show('追捕开始', '摆脱全部警车并完成冷却即可脱逃', ui.Icons.Shield, c.text, 3.5)
    elseif view.state == 'captured' then
      hud.show('被捕', '在暂停菜单中重新开始', ui.Icons.Padlock, c.red)
    elseif view.state == 'escaped' then
      hud.show('成功脱逃', '在暂停菜单中重新开始', ui.Icons.Confirm, c.green)
    end
  elseif view.state == 'active' then
    if view.cooldown and not last.cooldown and now - (hud.cooledAt or -100) > 6 then
      hud.cooledAt = now
      hud.show('进入冷却', '保持远离警车直至冷却结束', ui.Icons.Search, c.blue, 3)
    elseif not view.cooldown and last.cooldown and last.cooldown > 0.1 then
      hud.show('再次被发现', '冷却中断，追捕继续', ui.Icons.Eye, c.red, 3)
    elseif view.heat > (last.heat or view.heat) then
      hud.heatAt = now
      hud.show('通缉等级 ' .. view.heat, HEAT.notes[view.heat] or '', 'flame', hud.heatColor(view.heat), 3)
      hud.banner.level = view.heat
    elseif view.heli == 'inbound' and last.heli ~= 'inbound' then
      hud.show('警用直升机出动', '空中监视中 · 隧道、桥下和树林可遮挡视线', 'heli', c.amber, 4)
    elseif view.heli == 'leaving' and last.heli ~= 'leaving' then
      hud.show('直升机返航', '燃油不足，退出追捕', 'heli', c.green, 3)
    end
  end
  last.state, last.cooldown, last.heat, last.heli = view.state, view.cooldown, view.heat, view.heli
end

function hud.alpha(color, alpha)
  return rgbm(color.r, color.g, color.b, color.mult * alpha)
end

-- Text: white and bold in the system font, aligned in the box from x1, y1 to x2, y2; `alpha` fades it.
function hud.text(text, size, x1, y1, x2, y2, align, alpha)
  ui.pushDWriteFont('@System;Weight=Bold')
  ui.dwriteDrawTextClipped(text, size, vec2(x1, y1), vec2(x2, y2), align, ui.Alignment.Center, false,
    alpha and hud.alpha(hud.colors.text, alpha) or hud.colors.text)
  ui.popDWriteFont()
end

function hud.measure(text, size)
  ui.pushDWriteFont('@System;Weight=Bold')
  local width = ui.measureDWriteText(text, size).x
  ui.popDWriteFont()
  return width
end

function hud.icon(icon, x, y, size, color)
  if icon == 'heli' then return hud.heliGlyph(x, y, size, color) end
  ui.drawIcon(icon, vec2(x - size / 2, y - size / 2), vec2(x + size / 2, y + size / 2), color)
end

-- What the row of units says of the helicopter (0.11.0), by view.heli.
hud.heliNotes = {sees = '直升机 · 已锁定', tracking = '直升机 · 目标丢失', inbound = '直升机 · 赶赴中', leaving = '直升机 · 返航'}

-- CSP's icons have no helicopter (0.11.0): a side view `size` px across round x, y, the nose to the left.
function hud.heliGlyph(x, y, size, color)
  local u = size / 24
  ui.drawEllipseFilled(vec2(x - 3 * u, y + 1.5 * u), vec2(6.5 * u, 4.5 * u), color, 18)
  ui.drawLine(vec2(x + 2 * u, y + 0.5 * u), vec2(x + 11 * u, y - 1 * u), color, 2.4 * u)
  ui.drawLine(vec2(x + 10.5 * u, y - 0.5 * u), vec2(x + 12 * u, y - 5 * u), color, 2 * u)
  ui.drawLine(vec2(x - 2 * u, y - 3 * u), vec2(x - 2 * u, y - 6.5 * u), color, 1.6 * u)
  ui.drawLine(vec2(x - 12 * u, y - 6.5 * u), vec2(x + 8 * u, y - 6.5 * u), color, 1.8 * u)
  ui.drawLine(vec2(x - 9 * u, y + 8.5 * u), vec2(x + 2.5 * u, y + 8.5 * u), color, 1.6 * u)
  ui.drawLine(vec2(x - 6.5 * u, y + 5.5 * u), vec2(x - 6.5 * u, y + 8.5 * u), color, 1.3 * u)
  ui.drawLine(vec2(x - 0.5 * u, y + 5.5 * u), vec2(x - 0.5 * u, y + 8.5 * u), color, 1.3 * u)
end

function hud.clock(seconds)
  seconds = math.max(0, math.floor(seconds))
  return string.format('%02d:%02d', math.floor(seconds / 60), seconds % 60)
end

-- A thin flat bar from x1 to x2 at y.
function hud.bar(x1, x2, y, s, color)
  if x2 - x1 >= 0.5 then ui.drawRectFilled(vec2(x1, y - 3 * s), vec2(x2, y + 3 * s), color, 1.5 * s) end
end

function hud.heatColor(level)
  return hud.heatColors[math.max(1, math.min(5, level or 1))]
end

-- Builds the path of a flame `size` high centred on x, y: the outer teardrop, or with core the lighter one inside it.
-- sway moves the tip sideways (px), lift stretches the flame.
function hud.flamePath(x, y, size, sway, lift, core)
  local width = core and size * 0.34 or size * 0.64
  local height = (core and size * 0.58 or size) * lift
  local base = y + size / 2 - (core and size * 0.04 or 0)
  local tip = x + sway * (core and 0.6 or 1)
  local r = width / 2
  ui.pathClear()
  ui.pathArcTo(vec2(x, base - r), r, 0, math.pi, 14)
  ui.pathBezierCurveTo(vec2(x - r, base - r - height * 0.3), vec2(tip - r * 0.3, base - height * 0.72),
    vec2(tip, base - height), 10)
  ui.pathBezierCurveTo(vec2(tip + r * 0.3, base - height * 0.72), vec2(x + r, base - r - height * 0.3),
    vec2(x + r, base - r), 10)
end

-- A flame `size` high centred on x, y: an outer teardrop in the heat's colour and a lighter core, the tips swaying
-- more and faster the higher the level. phase (s) keeps flames side by side from swaying in step. (CSP's icons
-- have no flame; ac.Particles.Flame is a 3D effect.)
function hud.flame(x, y, size, level, alpha, phase)
  local heat = math.max(1, math.min(5, level or 1))
  local t = os.preciseClock() + (phase or 0)
  local sway = math.sin(t * (5 + heat)) * (0.04 + 0.025 * heat) * size
  local lift = 1 + math.sin(t * 11.3) * 0.008 * heat
  hud.flamePath(x, y, size, sway, lift, false)
  ui.pathFillConvex(hud.alpha(hud.heatColor(heat), alpha or 1))
  hud.flamePath(x, y, size, sway, lift, true)
  ui.pathFillConvex(hud.alpha(hud.flameCore, alpha or 1))
end

-- Heat (0.8.0): five flames ending at `right`, as many lit as the level, in the heat's colour; the others are dim
-- outlines. The flame just lit swells for a moment. (First a flame and five stars, then all flames as the user asked;
-- 0.6.0-0.7.0: a thermometer and five short bars.) The next one fills from the bottom in its level's colour as the
-- heat points build up towards it (`progress`, 0-1; 0.9.0), half see-through: opaque, 85% full looked lit already
-- (the colours of levels 1 and 2 are close).
function hud.heatGauge(level, right, y, s, progress)
  local size, step = 21 * s, 16 * s
  local x = right - 4 * step - 0.32 * size
  local lit = level or 0
  local since = os.preciseClock() - (hud.heatAt or -10)
  for i = 1, 5 do
    local cx = x + (i - 1) * step
    if i <= lit then
      local grow = (i == lit and since < 1.2) and 1 + 0.7 * (1 - since / 1.2) ^ 2 or 1
      hud.flame(cx, y, size * grow, lit, 1, i * 1.7)
    else
      if i == lit + 1 and progress and progress > 0 then
        ui.pushClipRect(vec2(cx - size, y + size / 2 - size * progress), vec2(cx + size, y + size), true)
        hud.flamePath(cx, y, size, 0, 1, false)
        ui.pathFillConvex(hud.alpha(hud.heatColor(i), 0.5))
        ui.popClipRect()
      end
      hud.flamePath(cx, y, size, 0, 1, false)
      ui.pathStroke(hud.colors.dim, true, 1.4 * s)
    end
  end
end

function hud.drawMeter(view, screen, s)
  local c = hud.colors
  local width = 440 * s
  local center = screen.x * hud.settings.meterX
  local left, right = center - width / 2, center + width / 2
  local bottom = screen.y * hud.settings.meterY - 34 * s
  local active = view.state == 'active'
  local rowA = bottom - (active and 70 or 48) * s

  if not active then
    local title, color, icon = '等待追捕', c.text, ui.Icons.Clock
    if view.state == 'captured' then
      title, color, icon = '被捕', c.red, ui.Icons.Padlock
    elseif view.state == 'escaped' then
      title, color, icon = '成功脱逃', c.green, ui.Icons.Confirm
    elseif view.state == 'unavailable' then
      title, color, icon = '追捕模式不可用', c.amber, ui.Icons.Warning
    end
    hud.icon(icon, left + 11 * s, rowA + 13 * s, 20 * s, color)
    hud.text(title, 22 * s, left + 28 * s, rowA, right, rowA + 26 * s, ui.Alignment.Start)
    local line = view.status or ''
    if view.state == 'captured' or view.state == 'escaped' then
      line = '追捕时长 ' .. hud.clock(view.time)
      hud.heatGauge(view.heat, right, rowA + 13 * s, s)
    end
    hud.text(line, 16 * s, left, rowA + 30 * s, right, rowA + 52 * s, ui.Alignment.Start)
    return
  end

  -- State, heat and pursuit time.
  local cooling = view.cooldown ~= nil
  hud.icon(cooling and ui.Icons.Search or ui.Icons.Shield, left + 11 * s, rowA + 13 * s, 20 * s,
    cooling and c.blue or c.text)
  hud.text(cooling and '冷却中' or '追捕中', 22 * s, left + 28 * s, rowA, left + 200 * s, rowA + 26 * s,
    ui.Alignment.Start)
  local clock = hud.clock(view.time)
  local clockWidth = hud.measure(clock, 18 * s)
  hud.text(clock, 18 * s, right - clockWidth - 2 * s, rowA, right, rowA + 26 * s, ui.Alignment.End)
  hud.icon(ui.Icons.Stopwatch, right - clockWidth - 14 * s, rowA + 13 * s, 15 * s, c.text)
  hud.heatGauge(view.heat, right - clockWidth - 34 * s, rowA + 13 * s, s, view.heatProgress)
  if hud.settings.gains then
    hud.drawGains(view, screen.x * hud.settings.gainsX, screen.y * hud.settings.gainsY, s)
  end

  -- The meter: busted fills red from the middle to the left, evade blue to the right; the cooldown, blue from the left.
  local rowB = rowA + 40 * s
  local barLeft, barRight = left + 44 * s, right - 44 * s
  hud.bar(barLeft, barRight, rowB, s, c.track)
  if cooling then
    hud.text('冷却', 16 * s, left, rowB - 11 * s, barLeft - 8 * s, rowB + 11 * s, ui.Alignment.End)
    hud.bar(barLeft, barLeft + (barRight - barLeft) * view.cooldown, rowB, s, c.blue)
    hud.text(string.format('%.0f 秒', math.ceil(view.cooldownLeft)), 16 * s, barRight + 8 * s, rowB - 11 * s, right,
      rowB + 11 * s, ui.Alignment.Start)
  else
    local middle = (barLeft + barRight) / 2
    local half = middle - barLeft
    hud.text('被捕', 16 * s, left, rowB - 11 * s, barLeft - 8 * s, rowB + 11 * s, ui.Alignment.End)
    hud.text('逃脱', 16 * s, barRight + 8 * s, rowB - 11 * s, right, rowB + 11 * s, ui.Alignment.Start)
    if view.busted > 0 then hud.bar(middle - half * view.busted, middle, rowB, s, c.red) end
    if view.evade > 0 then hud.bar(middle, middle + half * view.evade, rowB, s, c.blue) end
    ui.drawRectFilled(vec2(middle - 1 * s, rowB - 7 * s), vec2(middle + 1 * s, rowB + 7 * s), c.text)
  end

  -- The cars on the player's tail, or why the cooldown does not start; the helicopter next to them while it is
  -- about (0.11.0).
  local rowC = rowB + 22 * s
  local line, color, icon = string.format('追捕警车  %d', view.units), c.text, ui.Icons.CarFront
  if cooling then
    line, color, icon = '警方正在搜索', c.blue, ui.Icons.Search
  elseif view.heliBlocks then
    line, color, icon = '空中监视中 · 冷却暂停', c.amber, 'heli'
  elseif view.slow then
    line, color, icon = '车速需高于 35 km/h 方可冷却', c.amber, ui.Icons.Speedometer
  end
  local extra = view.heli and icon ~= 'heli' and hud.heliNotes[view.heli]
  local lineWidth = hud.measure(line, 16 * s)
  local extraWidth = extra and hud.measure(extra, 16 * s) + 40 * s or 0
  local lx = (screen.x - lineWidth - extraWidth) / 2 + 10 * s
  hud.icon(icon, lx - 12 * s, rowC, icon == 'heli' and 17 * s or 14 * s, color)
  hud.text(line, 16 * s, lx, rowC - 11 * s, lx + lineWidth + 4 * s, rowC + 11 * s, ui.Alignment.Start)
  if extra then
    local ex = lx + lineWidth + 40 * s
    hud.heliGlyph(ex - 13 * s, rowC, 17 * s, view.heli == 'sees' and c.amber or c.dim)
    hud.text(extra, 16 * s, ex, rowC - 11 * s, ex + extraWidth, rowC + 11 * s, ui.Alignment.Start)
  end

end

-- Heat points just gained (0.9.0, see pool.addHeat()), right of the meter's top row and newest at the bottom: a small
-- flame and "+N what" each, for 2.8 s, fading out. At most four.
hud.gainNames = {speed = '高速驾驶', hit = '撞击警车', wall = '致警车撞墙', wreck = '撞毁警车', roadblock = '冲破路障',
  rhino = '避开犀牛', flip = '掉头逆行'}
function hud.drawGains(view, x, y, s)
  local list, now, row = view.gains, os.preciseClock(), 0
  if not list then return end
  for i = #list, 1, -1 do
    local item = list[i]
    item.at = item.at or now
    local age = now - item.at
    if age < 2.8 and row < 4 then
      local alpha = math.min(1, age / 0.15) * math.min(1, (2.8 - age) / 0.6)
      local top = y - row * 24 * s
      hud.flame(x + 7 * s, top + 12 * s, 15 * s, view.heat, alpha, i)
      hud.text(string.format('+%d  %s', math.floor(item.points + 0.5), hud.gainNames[item.reason] or item.reason),
        16 * s, x + 19 * s, top, x + 240 * s, top + 24 * s, ui.Alignment.Start, alpha)
      row = row + 1
    end
  end
end

-- Warnings above the meter, a line each: an icon in the warning's colour and the text. (The spiked-tyres line waits
-- for the weapon system: spike strips are off until then, see TACTICS.)
function hud.drawWarnings(view, cx, bottom, s)
  local c = hud.colors
  local list = {}
  if view.rhino then
    list[#list + 1] = {ui.Icons.CarFront, string.format('犀牛迎面冲来  %d m', math.floor(view.rhino / 10 + 0.5) * 10), c.red}
  end
  if view.roadblock then
    list[#list + 1] = {ui.Icons.Hazard, string.format('前方路障  %d m', math.floor(view.roadblock / 10 + 0.5) * 10), c.amber}
  end
  if view.spiked then list[#list + 1] = {ui.Icons.Tyre, '轮胎被刺破 · 抓地力下降', c.amber} end
  if view.pinned then
    list[#list + 1] = {ui.Icons.Padlock, '被警车拦停', c.red}
  elseif view.hit then
    list[#list + 1] = {ui.Icons.Collision, '遭到撞击', c.red}
  end
  for i, item in ipairs(list) do
    local width = hud.measure(item[2], 17 * s)
    local y = bottom - i * 28 * s
    local x = cx - width / 2 + 12 * s
    hud.icon(item[1], x - 14 * s, y + 12 * s, 18 * s, item[3])
    hud.text(item[2], 17 * s, x, y, x + width + 4 * s, y + 24 * s, ui.Alignment.Start)
  end
end

-- The message in the upper middle: slides in, and fades out unless it stays (busted, escaped).
function hud.drawBanner(screen, s)
  local banner = hud.banner
  if not banner then return end
  local age = os.preciseClock() - banner.at
  local alpha = math.min(1, age / 0.25)
  if banner.seconds then
    if age > banner.seconds then
      hud.banner = nil
      return
    end
    alpha = alpha * math.min(1, (banner.seconds - age) / 0.5)
  end
  local titleWidth = hud.measure(banner.title, 34 * s)
  local slide = 40 * s * (1 - math.min(1, age / 0.25)) ^ 2
  local x = screen.x * hud.settings.bannerX - (titleWidth + 40 * s) / 2 - slide
  local y = screen.y * hud.settings.bannerY
  if banner.icon == 'flame' then
    hud.flame(x + 14 * s, y + 21 * s, 30 * s, banner.level, alpha)
  else
    hud.icon(banner.icon, x + 14 * s, y + 21 * s, 28 * s, hud.alpha(banner.color, alpha))
  end
  hud.text(banner.title, 34 * s, x + 40 * s, y, x + 44 * s + titleWidth, y + 42 * s, ui.Alignment.Start, alpha)
  hud.text(banner.subtitle, 18 * s, x - 200 * s, y + 44 * s, x + titleWidth + 240 * s, y + 68 * s,
    ui.Alignment.Center, alpha)
end

function script.drawUI()
  if sim.isInMainMenu or sim.isReplayActive then return end
  local view = hud.collect()
  hud.track(view)
  local screen = ui.windowSize()
  local s = clamp(math.min(screen.y / 1080, screen.x / 1920), 0.6, 3)
  if hud.settings.meter then hud.drawMeter(view, screen, s) end
  if hud.settings.gains and not hud.settings.meter then
    hud.drawGains(view, screen.x * hud.settings.gainsX, screen.y * hud.settings.gainsY, s)
  end
  if hud.settings.warnings then
    hud.drawWarnings(view, screen.x * hud.settings.warningsX, screen.y * hud.settings.warningsY, s)
  end
  if hud.settings.banner then hud.drawBanner(screen, s) end
end

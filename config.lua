Config = {}

-- Command that opens the ECU laptop (must be in the driver seat)
Config.Command = 'ecu'

-- Framework: 'auto' (detects qb-core / es_extended), 'qb', 'esx' or 'standalone'
Config.Framework = 'auto'

-- Require the ace permission "redline_ecu.use" to open the laptop (works with any framework).
-- Example in server.cfg:  add_ace group.mechanic redline_ecu.use allow
Config.RequireAce = false

-- QBCore / ESX only ---------------------------------------------------------
-- Jobs allowed to use the laptop: job name = minimum grade. Empty {} = everyone.
-- Example: Config.Jobs = { mechanic = 0, bennys = 2 }
Config.Jobs = {}
-- QBCore: also require the player to be on duty
Config.RequireOnDuty = false
-- Require the laptop item in the inventory to use /ecu (the item also opens the laptop when used)
Config.RequireItem = false
Config.ItemName = 'ecu_laptop'
-- Price taken from the bank each time you flash a map (0 = free)
Config.FlashPrice = 0
-- ---------------------------------------------------------------------------

-- How much extra power each bar of boost gives (0.30 = +30% per bar)
Config.PowerPerBar = 0.30
-- How much extra power each degree of ignition advance gives (when not knocking)
Config.PowerPerDegree = 0.012

-- Stock boost every car runs (bar). Tuned boost is added on top of this.
Config.StockBoost = 0.5
-- Above this total boost the turbo is being pushed past its limit
Config.SafeBoost = 1.6

-- Engine damage from a bad map (engine health is 0-1000, checked 4 times a second)
-- Below smokeAt the engine smokes and loses power. At blownAt it blows and won't run until repaired.
Config.Damage = {
    knock     = 25,   -- per heavy knock event (too much timing / lean)
    lean      = 8,    -- per tick when running lean on boost (scaled by how lean)
    overboost = 20,   -- per tick, per bar over SafeBoost
    overheat  = 4,    -- per tick above 115°C coolant
    smokeAt   = 400,
    blownAt   = 120,
}
-- Engine damage when the turbo lets go
Config.TurboDamage = 60

-- Seconds of data kept in the datalog (logged 4 times a second)
Config.LogSeconds = 30

-- Tune limits the laptop allows
Config.Limits = {
    boost  = { min = 0.0,  max = 1.8,  step = 0.1 },  -- extra bar over stock
    timing = { min = -6,   max = 10,   step = 1 },    -- degrees of ignition advance
    fuel   = { min = -10,  max = 45,   step = 1 },    -- % fuel enrichment
}

-- Fuel types: safeTiming = degrees of advance before knock starts,
-- stoich = stoichiometric AFR, extraFuel = % more fuel needed than petrol
Config.Fuels = {
    ['95']  = { label = '95 RON',  safeTiming = 2, stoich = 14.7, extraFuel = 0,  bonus = 0.00 },
    ['98']  = { label = '98 RON',  safeTiming = 4, stoich = 14.7, extraFuel = 0,  bonus = 0.02 },
    ['e85'] = { label = 'E85',     safeTiming = 8, stoich = 9.8,  extraFuel = 30, bonus = 0.05 },
}

-- Launch control RPM range (display rpm). 0 in a tune = launch control off.
Config.Launch = { min = 3000, max = 6500, step = 500 }
-- Extra power for a moment after a launch (0.15 = +15%) and how long it lasts (ms)
Config.LaunchBoost = 0.15
Config.LaunchBoostTime = 1500

-- Pops & bangs modes (picked per car in the laptop)
-- 'off'  = GTA's built-in exhaust pops are switched OFF
-- 'mild' = GTA's built-in exhaust pops only (the game decides when they fire)
-- 'aggressive' = built-in pops + extra flames/bangs on a hard lift-off
Config.Pops = {
    mild       = { extra = false },
    aggressive = { extra = true, flame = 1.0 },
}
-- Extra pops only fire if you held full throttle this long (ms) before lifting
Config.PopsMinHold = 400
-- Gap after a crackle before another one can start (ms)
Config.PopsCooldown = 1200
-- Pop sliders in the laptop (saved per car). Used by Aggressive pops and launch control.
--   rpm    = pops only fire if you lift off above this rpm
--   time   = how long the crackle lasts after lifting (ms)
--   amount = % chance of a bang on each crackle tick
--   volume = loudness, bass = deep thump, crack = sharp gunshot-like snap (0-100)
Config.PopTune = {
    rpm    = { min = 2500, max = 6500, step = 250, default = 5000 },
    time   = { min = 400,  max = 3000, step = 100, default = 1200 },
    amount = { min = 10,   max = 100,  step = 5,   default = 70 },
    volume = { min = 0,    max = 200,  step = 5,   default = 100 },
    bass   = { min = 0,    max = 100,  step = 5,   default = 50 },
    crack  = { min = 0,    max = 100,  step = 5,   default = 50 },
    pitch  = { min = 0,    max = 100,  step = 5,   default = 50 },  -- low = deep V8 boom, high = small-car snap
    tail   = { min = 0,    max = 100,  step = 5,   default = 50 },  -- how long each bang rings
    echo   = { min = 0,    max = 100,  step = 5,   default = 30 },  -- echo off buildings
    flameSize   = { min = 25, max = 300, step = 25, default = 100 }, -- % flame size
    flameLength = { min = 0,  max = 100, step = 10, default = 30 },  -- longer = a chain of flames per bang
}
-- Players within this distance hear other cars' pops
Config.PopsHearDistance = 60.0

-- Anti-lag: how long boost is held after lifting (ms), coolant heat it adds, turbo wear chance per tick
Config.AntiLagHold = 2000
Config.AntiLagHeat = 0.15
Config.AntiLagWear = 0.002

-- Displayed redline (GTA rpm is 0-1, this scales it for the laptop)
Config.DisplayRedline = 7000

local RES = GetCurrentResourceName()
local DATA_FILE = 'data/tunes.json'
local STATE_KEY = 'redlineTune'

-- tunes[plate] = { tune = {...} }
local tunes = {}
local lastFlash = {}

local function load()
    local raw = LoadResourceFile(RES, DATA_FILE)
    if raw and raw ~= '' then
        local ok, data = pcall(json.decode, raw)
        if ok and type(data) == 'table' then tunes = data end
    end
end

local function save()
    SaveResourceFile(RES, DATA_FILE, json.encode(tunes), -1)
end

local function cleanPlate(plate)
    if type(plate) ~= 'string' then return nil end
    plate = plate:gsub('^%s+', ''):gsub('%s+$', '')
    if #plate == 0 or #plate > 8 then return nil end
    return plate
end

local function clampStep(v, lim)
    v = tonumber(v) or 0
    if v < lim.min then v = lim.min end
    if v > lim.max then v = lim.max end
    return math.floor(v / lim.step + 0.5) * lim.step
end

-- Clamp one of the Config.PopTune settings, falling back to its default
local function popSetting(v, key)
    local lim = Config.PopTune[key]
    if tonumber(v) == nil then return lim.default end
    return clampStep(v, lim)
end

local function allowed(src)
    return (Bridge.canUse(src))
end

-- Never trust the client: rebuild the tune from clamped values only
local function sanitiseTune(t)
    if type(t) ~= 'table' then return nil end
    local fuel = Config.Fuels[t.fueltype] and t.fueltype or '95'
    local launch = tonumber(t.launch) or 0
    if launch ~= 0 then launch = clampStep(launch, Config.Launch) end
    return {
        boost     = clampStep(t.boost,  Config.Limits.boost),
        timing    = clampStep(t.timing, Config.Limits.timing),
        fuel      = clampStep(t.fuel,   Config.Limits.fuel),
        fueltype  = fuel,
        pops      = Config.Pops[t.pops] and t.pops or 'off',
        launch    = launch,
        antilag   = t.antilag == true,
        popRpm    = popSetting(t.popRpm,    'rpm'),
        popTime   = popSetting(t.popTime,   'time'),
        popAmount = popSetting(t.popAmount, 'amount'),
        popVolume = popSetting(t.popVolume, 'volume'),
        popBass   = popSetting(t.popBass,   'bass'),
        popCrack  = popSetting(t.popCrack,  'crack'),
        popPitch  = popSetting(t.popPitch,  'pitch'),
        popTail   = popSetting(t.popTail,   'tail'),
        popEcho   = popSetting(t.popEcho,   'echo'),
        flames      = t.flames ~= false,
        flameSize   = popSetting(t.flameSize,   'flameSize'),
        flameLength = popSetting(t.flameLength, 'flameLength'),
    }
end

-- The driver's vehicle from a client-sent net id (only if they are actually driving it)
local function driverVehicle(src, netId, plate)
    netId = tonumber(netId)
    if not netId or netId == 0 then return nil end
    local veh = NetworkGetEntityFromNetworkId(netId)
    if veh == 0 or not DoesEntityExist(veh) then return nil end
    if GetPedInVehicleSeat(veh, -1) ~= GetPlayerPed(src) then return nil end
    if plate and cleanPlate(GetVehicleNumberPlateText(veh)) ~= plate then return nil end
    return veh
end

-- Store the tune on the car itself so it follows the car everywhere
local function stamp(veh, tune)
    if veh then Entity(veh).state:set(STATE_KEY, tune, true) end
end

local function tryOpen(src)
    local ok, why = Bridge.canUse(src)
    if ok then
        TriggerClientEvent('redline_ecu:open', src)
    else
        Bridge.notify(src, why, 'error')
    end
end

RegisterNetEvent('redline_ecu:requestOpen', function() tryOpen(source) end)

RegisterNetEvent('redline_ecu:get', function(plate, netId)
    local src = source
    plate = cleanPlate(plate)
    if not plate then return end
    local entry = tunes[plate]
    local tune = entry and entry.tune or nil
    if tune then stamp(driverVehicle(src, netId, plate), tune) end
    TriggerClientEvent('redline_ecu:data', src, plate, tune)
end)

local function flashResult(src, ok, msg)
    TriggerClientEvent('redline_ecu:flashResult', src, ok, msg)
end

RegisterNetEvent('redline_ecu:flash', function(plate, tune, netId)
    local src = source
    local ok, why = Bridge.canUse(src)
    if not ok then flashResult(src, false, why) return end
    plate = cleanPlate(plate)
    tune = sanitiseTune(tune)
    if not plate or not tune then flashResult(src, false, 'Flash failed') return end

    local now = os.time()
    if lastFlash[src] and now - lastFlash[src] < 3 then flashResult(src, false, 'Wait a moment before flashing again') return end
    lastFlash[src] = now

    if not Bridge.charge(src, Config.FlashPrice) then
        flashResult(src, false, ('Not enough money in the bank ($%d)'):format(Config.FlashPrice))
        return
    end

    tunes[plate] = { tune = tune }
    save()
    stamp(driverVehicle(src, netId, plate), tune)
    TriggerClientEvent('redline_ecu:data', src, plate, tune)
    flashResult(src, true, Config.FlashPrice > 0 and ('Map flashed ($%d)'):format(Config.FlashPrice) or 'Map flashed successfully')
end)

RegisterNetEvent('redline_ecu:reset', function(plate, netId)
    local src = source
    if not allowed(src) then return end
    plate = cleanPlate(plate)
    if not plate then return end
    tunes[plate] = nil
    save()
    local veh = driverVehicle(src, netId, plate)
    if veh then Entity(veh).state:set(STATE_KEY, nil, true) end
    TriggerClientEvent('redline_ecu:data', src, plate, nil)
end)

-- Pops & bangs sound relay: the driver reports a burst, everyone nearby plays it
-- with that car's saved sound settings
local lastPop = {}
RegisterNetEvent('redline_ecu:pops', function(netId, intensity, count)
    local src = source
    local now = GetGameTimer()
    if lastPop[src] and now - lastPop[src] < 250 then return end
    lastPop[src] = now
    local veh = driverVehicle(src, netId)
    if not veh then return end
    intensity = math.min(1.0, math.max(0.1, tonumber(intensity) or 0.5))
    count = math.min(8, math.max(1, math.floor(tonumber(count) or 1)))
    local t = Entity(veh).state[STATE_KEY]
    if type(t) ~= 'table' then
        local entry = tunes[cleanPlate(GetVehicleNumberPlateText(veh)) or '']
        t = entry and entry.tune or {}
    end
    local sound = {
        volume = popSetting(t.popVolume, 'volume'), bass = popSetting(t.popBass, 'bass'), crack = popSetting(t.popCrack, 'crack'),
        pitch = popSetting(t.popPitch, 'pitch'), tail = popSetting(t.popTail, 'tail'), echo = popSetting(t.popEcho, 'echo'),
    }
    TriggerClientEvent('redline_ecu:pops', -1, tonumber(netId), intensity, count, sound)
end)

AddEventHandler('playerDropped', function()
    lastFlash[source] = nil
    lastPop[source] = nil
end)

load()
-- Old saves may contain fault codes from earlier versions; drop them
for plate, entry in pairs(tunes) do
    if type(entry) ~= 'table' or type(entry.tune) ~= 'table' then tunes[plate] = nil else entry.codes = nil end
end
print(('[redline_ecu] loaded %d tuned vehicle(s)'):format((function() local n = 0 for _ in pairs(tunes) do n = n + 1 end return n end)()))

CreateThread(function()
    Wait(0) -- let frameworks that start in the same tick finish first
    Bridge.init(tryOpen)
end)

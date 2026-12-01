-- Redline ECU: client simulation + laptop UI

local curVeh, curPlate = 0, nil
local tune = nil              -- active tune for current vehicle (nil = stock)
local knockRetard = 0.0
local turboDamaged = false
local powerMult = 1.0
local uiOpen = false
local log = {}
local live = { rpm = 0, speed = 0, boost = 0, afr = 14.7, lambda = 1.0, timing = 0, knock = 0, temp = 0, health = 1000, throttle = 0, power = 100 }

local MAX_LOG = Config.LogSeconds * 4
local STATE_KEY = 'redlineTune'

local function clamp(v, a, b) if v < a then return a elseif v > b then return b end return v end

local function stockTune()
    local P = Config.PopTune
    return { boost = 0.0, timing = 0, fuel = 0, fueltype = '95', pops = 'off', launch = 0, antilag = false,
             popRpm = P.rpm.default, popTime = P.time.default, popAmount = P.amount.default,
             popVolume = P.volume.default, popBass = P.bass.default, popCrack = P.crack.default,
             popPitch = P.pitch.default, popTail = P.tail.default, popEcho = P.echo.default,
             flames = true, flameSize = P.flameSize.default, flameLength = P.flameLength.default }
end

-- A pop setting from the tune, or its default for older saves
local function popSetting(t, key, field)
    return tonumber(t[field]) or Config.PopTune[key].default
end

-- Launch / anti-lag / pops state
local exhaustBones = {}
local launchArmed = false
local launchBoostUntil, antiLagUntil, crackleUntil = 0, 0, 0
local smokeWarned, blown = false, false

local function plateOf(veh)
    local p = (GetVehicleNumberPlateText(veh) or ''):gsub('^%s+', ''):gsub('%s+$', '')
    return p
end

local function notify(msg)
    local fw = Config.Framework
    local plain = msg:gsub('~%a~', '')
    if (fw == 'auto' or fw == 'qb') and GetResourceState('qb-core') == 'started' then
        TriggerEvent('QBCore:Notify', plain, msg:find('~r~') and 'error' or 'primary')
        return
    elseif (fw == 'auto' or fw == 'esx') and GetResourceState('es_extended') == 'started' then
        TriggerEvent('esx:showNotification', msg)
        return
    end
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(msg)
    EndTextCommandThefeedPostTicker(false, true)
end

-- Engine damage: a bad map makes the engine smoke, then blow
local function hurt(veh, amount, reason)
    local health = GetVehicleEngineHealth(veh)
    if health <= 0.0 then return end
    health = math.max(0.0, health - amount)
    if health <= Config.Damage.blownAt then
        health = 0.0
        if not blown then
            blown = true
            SetVehicleEngineOn(veh, false, true, true)
            notify(('~r~ENGINE BLOWN!~s~ %s. Repair the car to drive again.'):format(reason))
        end
    elseif health < Config.Damage.smokeAt and not smokeWarned then
        smokeWarned = true
        notify(('~o~Engine is smoking!~s~ %s.'):format(reason))
    end
    SetVehicleEngineHealth(veh, health)
end

-- Required fuel enrichment for the current boost and fuel type
local function lambdaFor(t, boostNow)
    local fuel = Config.Fuels[t.fueltype] or Config.Fuels['95']
    local required = boostNow * 12.0 + fuel.extraFuel
    return clamp(1.0 + (required - t.fuel) / 100.0 * 0.8, 0.65, 1.35)
end

-- Main simulation, 4 times a second while driving
local function simulate(veh)
    local t = tune or stockTune()
    local fuel = Config.Fuels[t.fueltype] or Config.Fuels['95']
    local D = Config.Damage

    local rpm = GetVehicleCurrentRpm(veh)
    local throttle = clamp(GetVehicleThrottleOffset(veh), 0.0, 1.0)
    local temp = GetVehicleEngineTemperature(veh)
    local health = GetVehicleEngineHealth(veh)
    local load = throttle > 0.7 and rpm > 0.55

    -- Boost builds with rpm (spool) and throttle
    local spool = clamp((rpm - 0.35) / 0.35, 0.0, 1.0)
    local target = Config.StockBoost + t.boost
    if turboDamaged then target = math.min(target, 0.3) end
    local now = GetGameTimer()
    local antiLag = t.antilag and not turboDamaged and (now < antiLagUntil or launchArmed)
    if antiLag then
        -- Anti-lag keeps the turbo spooled off-throttle, at the cost of heat and turbo wear
        spool = 1.0
        SetVehicleEngineTemperature(veh, math.min(125.0, temp + Config.AntiLagHeat))
        if math.random() < Config.AntiLagWear then
            turboDamaged = true
            hurt(veh, Config.TurboDamage, 'Anti-lag cooked the turbo')
            notify('~r~Turbo failure!~s~ Boost is limited until the car is repaired.')
        end
    end
    local boost = target * (antiLag and math.max(throttle, 0.8) or throttle) * spool

    -- Air/fuel: under load we run the map's mixture, otherwise ~stoich
    local lambda = load and lambdaFor(t, boost) or (1.0 + (math.random() - 0.5) * 0.02)

    -- Knock model
    local safe = fuel.safeTiming - (boost > 1.2 and 2 or 0)
    local knocked = false
    if load then
        local risk = 0.0
        local over = t.timing - knockRetard - safe
        if over > 0 then risk = risk + over * 0.04 end
        if lambda > 0.85 then risk = risk + (lambda - 0.85) * 0.6 * (0.5 + boost) end
        if temp > 105.0 then risk = risk + 0.05 end
        if math.random() < risk then
            knocked = true
            knockRetard = math.min(10.0, knockRetard + 2.0)
            if lambda > 0.95 or knockRetard >= 8.0 then
                hurt(veh, D.knock, 'Heavy detonation, too much timing')
            end
        end

        -- Running lean on boost melts pistons
        if lambda > 0.95 and boost > 0.6 then
            hurt(veh, D.lean * (lambda - 0.9) * 10.0, 'Running lean on boost, add fuel')
        end

        -- Overboost
        if boost > Config.SafeBoost then
            hurt(veh, D.overboost * (boost - Config.SafeBoost), 'Too much boost')
            if not turboDamaged and math.random() < (boost - Config.SafeBoost) * 0.02 then
                turboDamaged = true
                hurt(veh, Config.TurboDamage, 'Turbo over-spun')
                notify('~r~Turbo failure!~s~ Boost is limited until the car is repaired.')
            end
        end
    end
    if not knocked then knockRetard = math.max(0.0, knockRetard - 0.5) end
    if temp > 115.0 then hurt(veh, D.overheat, 'Engine overheating') end

    -- A repaired engine gets everything back
    health = GetVehicleEngineHealth(veh)
    if health >= 990.0 then turboDamaged, smokeWarned, blown = false, false, false end

    -- Power
    local timingEff = t.timing - knockRetard
    local mult = 1.0 + t.boost * Config.PowerPerBar + timingEff * Config.PowerPerDegree + fuel.bonus
    if turboDamaged then mult = mult - t.boost * Config.PowerPerBar - 0.15 end
    if lambda < 0.78 then mult = mult - (0.78 - lambda) end
    if health < Config.Damage.smokeAt then mult = mult * 0.8 end
    if now < launchBoostUntil then mult = mult + Config.LaunchBoost end
    powerMult = clamp(mult, 0.5, 2.0)

    live.rpm = math.floor(800 + rpm * (Config.DisplayRedline - 800))
    live.speed = math.floor(GetEntitySpeed(veh) * 2.236936)
    live.boost = boost
    live.lambda = lambda
    live.afr = lambda * fuel.stoich
    live.timing = 12 + timingEff + rpm * 14   -- base advance rises with rpm
    live.knock = knockRetard
    live.temp = temp
    live.health = health
    live.throttle = throttle
    live.power = math.floor(powerMult * 100 + 0.5)
    live.launch = launchArmed
    live.antilag = antiLag
    live.turbo = not turboDamaged

    log[#log + 1] = { rpm = live.rpm, boost = boost, afr = live.afr, timing = live.timing, knock = knockRetard, throttle = throttle }
    if #log > MAX_LOG then table.remove(log, 1) end
end

-- The tune lives on the car itself (state bag), with the plate database as backup
local function tuneFromVehicle(veh)
    if not NetworkGetEntityIsNetworked(veh) then return nil end
    local t = Entity(veh).state[STATE_KEY]
    if type(t) == 'table' then return t end
    return nil
end

local function requestTune(veh)
    local netId = NetworkGetEntityIsNetworked(veh) and VehToNet(veh) or 0
    TriggerServerEvent('redline_ecu:get', curPlate, netId)
end

-- Detect entering/leaving vehicles
CreateThread(function()
    while true do
        local ped = PlayerPedId()
        local veh = GetVehiclePedIsIn(ped, false)
        if veh ~= 0 and GetPedInVehicleSeat(veh, -1) ~= ped then veh = 0 end
        if veh ~= curVeh then
            curVeh = veh
            tune, knockRetard, turboDamaged, powerMult, log = nil, 0.0, false, 1.0, {}
            launchArmed, launchBoostUntil, antiLagUntil, crackleUntil = false, 0, 0, 0
            curPlate = nil
            exhaustBones = {}
            if veh ~= 0 then
                curPlate = plateOf(veh)
                local h = GetVehicleEngineHealth(veh)
                smokeWarned, blown = h < Config.Damage.smokeAt, h <= 0.0
                for i = 1, 16 do
                    local bone = GetEntityBoneIndexByName(veh, i == 1 and 'exhaust' or ('exhaust_' .. i))
                    if bone ~= -1 then exhaustBones[#exhaustBones + 1] = bone end
                end
                tune = tuneFromVehicle(veh)   -- instant, no waiting on the server
                requestTune(veh)              -- and confirm from the database
            end
        elseif veh ~= 0 and not tune then
            -- Pick up a tune that arrived on the car after we got in
            tune = tuneFromVehicle(veh)
        end
        Wait(500)
    end
end)

-- Simulation tick
CreateThread(function()
    while true do
        if curVeh ~= 0 and DoesEntityExist(curVeh) and GetIsVehicleEngineRunning(curVeh) then
            simulate(curVeh)
            if uiOpen then SendNUIMessage({ action = 'live', live = live }) end
            Wait(250)
        else
            if uiOpen and curVeh ~= 0 then
                live.health = GetVehicleEngineHealth(curVeh)
                SendNUIMessage({ action = 'live', live = live })
            end
            Wait(500)
        end
    end
end)

-- Blown engine: it will not stay running until repaired
CreateThread(function()
    while true do
        if curVeh ~= 0 and blown and GetVehicleEngineHealth(curVeh) <= 0.0 then
            SetVehicleEngineOn(curVeh, false, true, true)
            Wait(100)
        else
            Wait(500)
        end
    end
end)

-- Apply power every frame only while driving a tuned car
CreateThread(function()
    while true do
        if curVeh ~= 0 and tune and powerMult ~= 1.0 then
            SetVehicleCheatPowerIncrease(curVeh, powerMult)
            Wait(0)
        else
            Wait(500)
        end
    end
end)

-- ===================== Pops, bangs, launch control, anti-lag =====================

-- Keep the flame effect loaded at all times so no flame is ever skipped
CreateThread(function()
    while true do
        if not HasNamedPtfxAssetLoaded('core') then RequestNamedPtfxAsset('core') end
        Wait(1000)
    end
end)

local function flameShot(veh, scale)
    if #exhaustBones > 0 then
        for _, bone in ipairs(exhaustBones) do
            UseParticleFxAssetNextCall('core')
            StartNetworkedParticleFxNonLoopedOnEntityBone('veh_backfire', veh, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, bone, scale, false, false, false)
        end
    else
        -- No exhaust bone on this model: fire from under the rear bumper
        local min, max = GetModelDimensions(GetEntityModel(veh))
        UseParticleFxAssetNextCall('core')
        StartNetworkedParticleFxNonLoopedOnEntity('veh_backfire', veh, 0.35, min.y - 0.05, min.z + 0.25, 0.0, 0.0, -90.0, scale, false, false, false)
    end
end

-- One flame using the car's flame settings: size scales it, length chains extra flames
local function flame(veh, scale)
    local t = tune
    if not t or t.flames == false then return end
    if not HasNamedPtfxAssetLoaded('core') then RequestNamedPtfxAsset('core') return end
    local size = scale * (tonumber(t.flameSize) or Config.PopTune.flameSize.default) / 100
    local extra = math.floor((tonumber(t.flameLength) or Config.PopTune.flameLength.default) / 20 + 0.5)
    flameShot(veh, size)
    if extra > 0 then
        CreateThread(function()
            for i = 1, extra do
                Wait(30)
                if not DoesEntityExist(veh) then return end
                flameShot(veh, size * (1.0 - i * 0.08))
            end
        end)
    end
end

-- GTA's own exhaust pops: on for mild/aggressive, off for 'off'
local nativePopsVeh, nativePopsState = 0, nil
local function applyNativePops(veh, t)
    if not t or not t.pops then nativePopsVeh, nativePopsState = veh, nil return end -- stock car: leave GTA default
    local want = t.pops ~= 'off'
    if veh ~= nativePopsVeh or want ~= nativePopsState then
        if veh ~= 0 and DoesEntityExist(veh) then EnableVehicleExhaustPops(veh, want) end
        nativePopsVeh, nativePopsState = veh, want
    end
end

CreateThread(function()
    local lastThr, nextPop, popCount, popVol, lastSend = 0.0, 0, 0, 0.0, 0
    local fullSince, nextBurstAllowed = 0, 0
    while true do
        local t = tune
        local veh = curVeh
        if veh ~= 0 then applyNativePops(veh, t) end
        if veh ~= 0 and t and ((Config.Pops[t.pops] and Config.Pops[t.pops].extra) or (t.launch or 0) > 0 or t.antilag) and GetIsVehicleEngineRunning(veh) then
            local now = GetGameTimer()
            local rpm = GetVehicleCurrentRpm(veh)
            local thr = clamp(GetVehicleThrottleOffset(veh), 0.0, 1.0)
            local speed = GetEntitySpeed(veh)
            local popsCfg = Config.Pops[t.pops]
            if popsCfg and not popsCfg.extra then popsCfg = nil end

            -- Track how long full throttle has been held
            if thr > 0.9 then
                if fullSince == 0 then fullSince = now end
            elseif thr > 0.15 then
                fullSince = 0
            end

            -- Hard lift-off: full throttle held, high rpm, then off the pedal
            if lastThr > 0.15 and thr <= 0.15 then
                local held = fullSince > 0 and now - fullSince >= Config.PopsMinHold
                local displayRpm = 800 + rpm * (Config.DisplayRedline - 800)
                if held and displayRpm >= popSetting(t, 'rpm', 'popRpm') then
                    if popsCfg and now >= nextBurstAllowed then
                        local len = popSetting(t, 'time', 'popTime')
                        crackleUntil = now + len
                        nextBurstAllowed = now + len + Config.PopsCooldown
                    end
                end
                if held and rpm > 0.55 and t.antilag then antiLagUntil = now + Config.AntiLagHold end
                fullSince = 0
            end
            lastThr = thr

            -- Launch control: handbrake + throttle at a standstill holds the launch rpm
            local launch = t.launch or 0
            if launch > 0 and speed < 1.0 and IsControlPressed(0, 76) and thr > 0.5 then
                launchArmed = true
                local target = (launch - 800) / (Config.DisplayRedline - 800)
                SetVehicleCurrentRpm(veh, clamp(target + (math.random() - 0.5) * 0.04, 0.2, 1.0))
                if now > nextPop then
                    flame(veh, 0.5 + math.random() * 0.4)
                    popCount, popVol = popCount + 1, math.max(popVol, 0.7)
                    nextPop = now + math.random(110, 260)
                end
            elseif launchArmed then
                if not IsControlPressed(0, 76) and thr > 0.5 then
                    launchBoostUntil = now + Config.LaunchBoostTime
                end
                launchArmed = false
            end

            -- Overrun crackle
            if popsCfg and now < crackleUntil and thr < 0.15 and rpm > 0.35 and now > nextPop then
                local first = popCount == 0 and now - lastSend > 400
                if first or math.random() * 100 < popSetting(t, 'amount', 'popAmount') then
                    flame(veh, popsCfg.flame * (0.9 + math.random() * 0.7))
                    popCount, popVol = popCount + 1, math.max(popVol, 0.6 + math.random() * 0.4)
                end
                nextPop = now + math.random(60, 220)
            end

            -- Send pops to the server (it relays the sound to nearby players, including us)
            if popCount > 0 and now - lastSend > 260 then
                TriggerServerEvent('redline_ecu:pops', VehToNet(veh), popVol, popCount)
                popCount, popVol, lastSend = 0, 0.0, now
            end
            Wait(0)
        else
            launchArmed = false
            lastThr = 0.0
            Wait(500)
        end
    end
end)

-- sound = { volume, bass, crack } (0-100) from the car's saved tune
RegisterNetEvent('redline_ecu:pops', function(netId, intensity, count, sound)
    if not NetworkDoesNetworkIdExist(netId) then return end
    local veh = NetToVeh(netId)
    if veh == 0 or not DoesEntityExist(veh) then return end
    local dist = #(GetEntityCoords(PlayerPedId()) - GetEntityCoords(veh))
    if dist > Config.PopsHearDistance then return end
    sound = type(sound) == 'table' and sound or {}
    local vol = intensity * popSetting(sound, 'volume', 'volume') / 100 * (1.0 - dist / Config.PopsHearDistance) ^ 1.5
    if vol > 0.02 then
        SendNUIMessage({ action = 'pops', volume = vol, count = count, sound = {
            bass = popSetting(sound, 'bass', 'bass'), crack = popSetting(sound, 'crack', 'crack'),
            pitch = popSetting(sound, 'pitch', 'pitch'), tail = popSetting(sound, 'tail', 'tail'), echo = popSetting(sound, 'echo', 'echo'),
        } })
    end
end)

RegisterNetEvent('redline_ecu:data', function(plate, t)
    if plate ~= curPlate then return end
    tune = t
    if uiOpen then
        SendNUIMessage({ action = 'tune', tune = tune or stockTune(), stock = tune == nil })
    end
end)

RegisterNetEvent('redline_ecu:notify', function(msg) notify(msg) end)

local function openUi()
    if curVeh == 0 then
        notify('Sit in the driver seat to connect the ECU laptop.')
        return
    end
    uiOpen = true
    SetNuiFocus(true, true)
    live.health = GetVehicleEngineHealth(curVeh)
    SendNUIMessage({
        action = 'open',
        plate = curPlate,
        tune = tune or stockTune(),
        stock = tune == nil,
        limits = Config.Limits,
        launchLimits = Config.Launch,
        popTune = Config.PopTune,
        displayRedline = Config.DisplayRedline,
        fuels = Config.Fuels,
        safeBoost = Config.SafeBoost,
        stockBoost = Config.StockBoost,
        powerPerBar = Config.PowerPerBar,
        powerPerDegree = Config.PowerPerDegree,
        smokeAt = Config.Damage.smokeAt,
        live = live,
    })
end

RegisterNetEvent('redline_ecu:open', openUi)

local function requestOpen()
    if uiOpen then return end
    if curVeh == 0 then
        notify('Sit in the driver seat to connect the ECU laptop.')
        return
    end
    TriggerServerEvent('redline_ecu:requestOpen')
end

RegisterCommand(Config.Command, requestOpen, false)

-- ox_inventory item: client = { export = 'redline_ecu.useLaptop' }
exports('useLaptop', function() requestOpen() end)

RegisterNetEvent('redline_ecu:flashResult', function(ok, msg)
    if uiOpen then
        SendNUIMessage({ action = 'flashResult', ok = ok, msg = msg })
    else
        notify(msg)
    end
end)

local function closeUi()
    uiOpen = false
    SetNuiFocus(false, false)
end

RegisterNUICallback('close', function(_, cb) closeUi() cb('ok') end)

RegisterNUICallback('flash', function(data, cb)
    if curVeh == 0 or not curPlate then cb({ ok = false, msg = 'No vehicle connected' }) return end
    if GetEntitySpeed(curVeh) > 0.5 then cb({ ok = false, msg = 'Stop the car before flashing' }) return end
    local netId = NetworkGetEntityIsNetworked(curVeh) and VehToNet(curVeh) or 0
    TriggerServerEvent('redline_ecu:flash', curPlate, data.tune, netId)
    knockRetard = 0.0
    cb({ ok = true })
end)

RegisterNUICallback('reset', function(_, cb)
    if curVeh == 0 or not curPlate then cb({ ok = false }) return end
    if GetEntitySpeed(curVeh) > 0.5 then cb({ ok = false, msg = 'Stop the car before flashing' }) return end
    local netId = NetworkGetEntityIsNetworked(curVeh) and VehToNet(curVeh) or 0
    TriggerServerEvent('redline_ecu:reset', curPlate, netId)
    cb({ ok = true })
end)

RegisterNUICallback('getLog', function(_, cb)
    cb({ log = log })
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and uiOpen then SetNuiFocus(false, false) end
end)

-- =============================================================================
-- gem_accesscontrol :: Low-Resmon Client Door Engine & Handle Anchoring
-- =============================================================================
-- Supports swing doors, double doors, sliding doors, and roller doors!
-- Locks doors physically CLOSED via GTA's native DoorSystem and pins a crisp
-- `gem_interaction` circle directly onto the door handle.
-- =============================================================================

local doorsById  = {}
local liveDoors  = {} -- [doorId] = { hash, pairHash, obj, pairObj, gemId, lastLocked }
local authState  = { job = nil, charId = nil, isAdmin = false, hasLockpick = false }
local dimCache   = {}

local function notify(msg, kind)
    if GetResourceState('ewe-ui') == 'started' then
        local clean = tostring(msg):gsub('~[a-zA-Z]~', '')
        local ok = pcall(function()
            exports['ewe-ui']:Notify({
                title    = 'Access Control',
                message  = clean,
                type     = kind or 'info',
                duration = 3200,
            })
        end)
        if ok then return end
    end
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(msg)
    EndTextCommandThefeedPostTicker(false, true)
end

RegisterNetEvent('gem_accesscontrol:notify', function(msg, kind)
    notify(msg, kind)
end)

local function loadAnimDict(dict, timeoutMs)
    RequestAnimDict(dict)
    local cap = GetGameTimer() + (timeoutMs or 1800)
    while not HasAnimDictLoaded(dict) and GetGameTimer() < cap do
        Wait(10)
    end
    return HasAnimDictLoaded(dict)
end

local function isAuthorized(door)
    if not door then return false end
    -- Shop staff doors are ALWAYS locked break-in doors during gameplay (never casually unlocked with E)
    if door.category == 'shop_staff' then return false end
    if authState.isAdmin then return true end
    if authState.job then
        for i = 1, #(door.allowedJobs or {}) do
            if tostring(door.allowedJobs[i]):lower() == authState.job then
                return true
            end
        end
    end
    if authState.charId then
        for i = 1, #(door.allowedChars or {}) do
            if tostring(door.allowedChars[i]) == authState.charId then
                return true
            end
        end
    end
    return false
end

local function getModelDims(mdl)
    local c = dimCache[mdl]
    if c then return c[1], c[2] end
    local mn, mx = GetModelDimensions(mdl)
    dimCache[mdl] = { mn, mx }
    return mn, mx
end

-- Compute crisp handle offset on a door object (right on the latch side!)
local function computeHandleOffset(door)
    if door.handleX and door.handleY and door.handleZ then
        return vector3(door.handleX, door.handleY, door.handleZ)
    end
    local mn, mx = getModelDims(door.modelHash)
    if door.doorType == 'roller' or door.doorType == 'sliding' then
        return vector3((mn.x + mx.x) * 0.5, 0.0, mn.z + 1.15)
    end
    -- Most GTA doors pivot on one edge near X=0; pick the wider side for the latch/handle!
    local handleX = (math.abs(mx.x) >= math.abs(mn.x)) and (mx.x * 0.84) or (mn.x * 0.84)
    local handleZ = (mn.z + mx.z) * 0.44
    return vector3(handleX, 0.0, handleZ)
end

local function doorHashFor(id, suffix)
    return joaat('gem_ac_' .. id .. (suffix or ''))
end

local closingWatchers = {} -- [hash] = token

local function applySingleDoorNative(hash, modelHash, x, y, z, locked, dType, obj, forcedOpen, openDir)
    if not IsDoorRegisteredWithSystem(hash) then
        AddDoorToSystem(hash, modelHash, x, y, z, false, false, false)
    end

    -- Cancel any prior close-watcher for this door hash
    closingWatchers[hash] = (closingWatchers[hash] or 0) + 1
    local myToken = closingWatchers[hash]

    -- ALWAYS unfreeze first so DoorSystem can physically pull an open door shut before locking!
    if obj and obj ~= 0 and DoesEntityExist(obj) then
        FreezeEntityPosition(obj, false)
    end

    if dType == 'roller' or dType == 'sliding' then
        DoorSystemSetAutomaticRate(hash, 1.0, false, false)
        DoorSystemSetOpenRatio(hash, locked and 0.0 or 1.0, false, true)
        DoorSystemSetDoorState(hash, locked and 4 or 0, false, true)
    else
        if locked then
            DoorSystemSetHoldOpen(hash, false)
            DoorSystemSetAutomaticRate(hash, 2.0, false, false)
            -- State 4 (DOORSTATE_FORCE_CLOSED) forces an open swing door shut AND keeps it locked
            -- (unlike state 1 which freezes the door open at its current swing angle!).
            DoorSystemSetDoorState(hash, 4, false, true)
            DoorSystemSetOpenRatio(hash, 0.0, false, true)

            -- If the door is currently open, let physics pull it shut before settling to ratio 0.0
            local curRatio = math.abs(DoorSystemGetOpenRatio(hash) or 0.0)
            if curRatio > 0.03 then
                CreateThread(function()
                    local deadline = GetGameTimer() + 3000
                    while closingWatchers[hash] == myToken and GetGameTimer() < deadline do
                        Wait(60)
                        DoorSystemSetOpenRatio(hash, 0.0, false, true)
                        DoorSystemSetDoorState(hash, 4, false, true)
                        if math.abs(DoorSystemGetOpenRatio(hash) or 0.0) <= 0.02 then
                            break
                        end
                    end
                    if closingWatchers[hash] == myToken then
                        DoorSystemSetOpenRatio(hash, 0.0, false, true)
                        DoorSystemSetDoorState(hash, 4, false, true)
                    end
                end)
            end
        elseif forcedOpen then
            -- Kicked open: flies wide open and stays propped open until store resets!
            local ratio = (tonumber(openDir) == -1.0) and -0.95 or 0.95
            DoorSystemSetDoorState(hash, 0, false, true)
            DoorSystemSetHoldOpen(hash, true)
            DoorSystemSetOpenRatio(hash, ratio, false, true)
        else
            DoorSystemSetHoldOpen(hash, false)
            DoorSystemSetDoorState(hash, 0, false, true) -- Unlocked & free-swinging
        end
    end
end

local function applyDoorState(door, rt)
    applySingleDoorNative(rt.hash, door.modelHash, door.x, door.y, door.z, door.locked, door.doorType, rt.obj, door.forcedOpen, door.openDir)
    if door.doorType == 'double' and door.pairModelHash and door.pairX and door.pairY and door.pairZ then
        applySingleDoorNative(rt.pairHash, door.pairModelHash, door.pairX, door.pairY, door.pairZ, door.locked, 'swing', rt.pairObj, door.forcedOpen, door.openDir)
    end
    rt.lastLocked     = door.locked
    rt.lastForcedOpen = (door.forcedOpen == true)
end

-- =============================================================================
-- ACTION ANIMATIONS & AUDIO
-- =============================================================================
local function playForceDoorSequence(doorId, doorPos)
    local ped = PlayerPedId()
    local rt = liveDoors[doorId]
    local openDir = 1.0
    if rt and rt.obj and rt.obj ~= 0 and DoesEntityExist(rt.obj) then
        local pPos = GetEntityCoords(ped)
        local rel = GetOffsetFromEntityGivenWorldCoords(rt.obj, pPos.x, pPos.y, pPos.z)
        openDir = (rel.y >= 0.0) and -1.0 or 1.0
    end

    TaskTurnPedToFaceCoord(ped, doorPos.x, doorPos.y, doorPos.z, 400)
    Wait(220)
    if loadAnimDict('melee@unarmed@streamed_core', 1200) then
        TaskPlayAnim(ped, 'melee@unarmed@streamed_core', 'kick_close_a', 8.0, -4.0, 900, 48, 0.0, false, false, false)
    elseif loadAnimDict('melee@unarmed@streamed_variations', 1200) then
        TaskPlayAnim(ped, 'melee@unarmed@streamed_variations', 'plyr_takedown_front_elbow', 6.0, -4.0, 750, 16, 0.0, false, false, false)
    end
    Wait(320)
    TriggerServerEvent('gem_accesscontrol:forceDoor', doorId, openDir)
end

local function playLockpickDoorSequence(doorId, doorPos)
    local ped = PlayerPedId()
    TriggerServerEvent('gem_accesscontrol:lockpickStarted', doorId)
    TriggerEvent('gem_accesscontrol:clientLockpickStarted', doorId, doorPos)
    TaskTurnPedToFaceCoord(ped, doorPos.x, doorPos.y, doorPos.z, 450)
    Wait(250)
    if loadAnimDict('anim@amb@clubhouse@tutorial@bkr_tut_ig3@', 1200) then
        TaskPlayAnim(ped, 'anim@amb@clubhouse@tutorial@bkr_tut_ig3@', 'machinic_loop_mechandplayer', 4.0, -4.0, -1, 1, 0.0, false, false, false)
    end

    local passed = true
    if GetResourceState('ewe-ui') == 'started' then
        local ok, res = pcall(function()
            return exports['ewe-ui']:SkillCheck({
                label      = 'Lockpick Door',
                key        = 'E',
                duration   = 4500,
                difficulty = 'medium',
            })
        end)
        if ok then passed = (res == true) end
    else
        Wait(1800)
    end

    ClearPedTasks(ped)
    if passed then
        TriggerServerEvent('gem_accesscontrol:lockpickDoor', doorId)
    else
        notify('Lockpick slipped!', 'error')
        PlaySoundFromCoord(-1, 'Drill_Pin_Break', doorPos.x, doorPos.y, doorPos.z, 'DLC_HEIST_FLEECA_SOUNDSET', false, 10.0, false)
    end
end

-- =============================================================================
-- GEM_INTERACTION REGISTRATION (ATTACHED DIRECTLY TO DOOR HANDLE!)
-- =============================================================================
local function removeLiveDoor(doorId)
    local rt = liveDoors[doorId]
    if not rt then return end
    if rt.gemId and GetResourceState('gem_interaction') == 'started' then
        pcall(function() exports.gem_interaction:Remove(rt.gemId) end)
    end
    liveDoors[doorId] = nil
end

local function registerDoorInteraction(doorId, rt)
    if GetResourceState('gem_interaction') ~= 'started' then return end
    if rt.gemId then
        pcall(function() exports.gem_interaction:Remove(rt.gemId) end)
        rt.gemId = nil
    end

    local door = doorsById[doorId]
    if not door then return end
    local handleOffset = computeHandleOffset(door)

    local opts = {
        id           = 'gem_door_' .. doorId,
        offset       = handleOffset,
        viewDist     = Config.ViewDist,
        interactDist = Config.InteractDist,
        priority     = 3,
        canInteract  = function()
            local d = doorsById[doorId]
            if not d then return false end
            -- 'unlocked' mode: NO GI prompt — acts like a regular free-swinging GTA door!
            if d.mode == 'unlocked' then return false end
            if isAuthorized(d) then return true end
            if d.locked and d.allowBreakIn then return true end
            return d.locked
        end,
        label        = function()
            local d = doorsById[doorId]
            if not d then return 'Door' end
            if isAuthorized(d) then
                if d.mode == 'locked' then
                    return d.tempUnlock and 'Unlocked (Auto-Lock)' or 'Swipe Access Card'
                end
                if d.doorType == 'roller' or d.doorType == 'sliding' then
                    return d.locked and ('Open ' .. d.label) or ('Close ' .. d.label)
                end
                return d.locked and 'Unlock Door' or 'Lock Door'
            end
            if d.locked and d.allowBreakIn then
                if authState.hasLockpick == true then
                    return 'Lockpick Door'
                end
                return 'Break Down Door'
            end
            return 'Locked'
        end,
        hintOnly     = (not isAuthorized(door)) and not (door.locked and door.allowBreakIn),
        warning      = function()
            local d = doorsById[doorId]
            return d ~= nil and (not isAuthorized(d)) and d.locked and d.allowBreakIn and authState.hasLockpick ~= true
        end,
        holdTime     = 0,
        onSelect     = function(ctx)
            local d = doorsById[doorId]
            if not d then return end
            if isAuthorized(d) then
                TriggerServerEvent('gem_accesscontrol:toggleLock', doorId)
            elseif d.locked and d.allowBreakIn then
                if authState.hasLockpick == true then
                    CreateThread(function()
                        playLockpickDoorSequence(doorId, ctx.coords)
                    end)
                else
                    CreateThread(function()
                        playForceDoorSequence(doorId, ctx.coords)
                    end)
                end
            end
        end,
        secondary    = {
            key         = 'G',
            keyCode     = 47,
            label       = 'Break Down Door',
            warning     = true,
            canInteract = function()
                local d = doorsById[doorId]
                if not d or isAuthorized(d) then return false end
                return d.locked and d.allowBreakIn and authState.hasLockpick == true
            end,
            onSelect    = function(ctx)
                CreateThread(function()
                    playForceDoorSequence(doorId, ctx.coords)
                end)
            end,
        },
    }

    -- Always set holdTime when acting as Force Door (non-authorized breakable door)
    -- so tapping works cleanly for authorized keyholders while forcing takes deliberate effort
    local ok, id = pcall(function()
        if rt.obj and rt.obj ~= 0 and DoesEntityExist(rt.obj) then
            return exports.gem_interaction:AddEntity(rt.obj, opts)
        else
            opts.coords = vector3(door.x + handleOffset.x, door.y + handleOffset.y, door.z + handleOffset.z)
            return exports.gem_interaction:AddPoint(opts)
        end
    end)
    if ok then
        rt.gemId = id
    end
end

-- Note: gem_interaction expects hintOnly as a boolean; resolve dynamically via Update when auth/door changes
local function refreshLiveDoorPrompt(doorId)
    local rt = liveDoors[doorId]
    local door = doorsById[doorId]
    if not rt or not door or not rt.gemId then return end
    if GetResourceState('gem_interaction') ~= 'started' then return end
    local auth = isAuthorized(door)
    local isHint = (not auth) and not (door.locked and door.allowBreakIn)
    pcall(function()
        exports.gem_interaction:Update(rt.gemId, {
            hintOnly = isHint,
            holdTime = 0,
        })
    end)
end

-- =============================================================================
-- LOW-RESMON BACKGROUND SCANNER (600 ms — 0.00 ms IDLE!)
-- =============================================================================
CreateThread(function()
    while true do
        local pPos = GetEntityCoords(PlayerPedId())

        -- 1. Stream configured/SQL doors within Config.StreamDist
        for doorId, door in pairs(doorsById) do
            local dPos = vector3(door.x, door.y, door.z)
            local dist = #(pPos - dPos)

            if dist <= Config.StreamDist then
                local rt = liveDoors[doorId]
                if not rt then
                    rt = {
                        hash       = doorHashFor(doorId),
                        pairHash   = doorHashFor(doorId, '_pair'),
                        obj        = 0,
                        pairObj    = 0,
                        gemId      = nil,
                        lastLocked = nil,
                    }
                    liveDoors[doorId] = rt
                end

                local matchR = door.matchRadius or 2.2
                if not rt.obj or rt.obj == 0 or not DoesEntityExist(rt.obj) then
                    local found = GetClosestObjectOfType(door.x, door.y, door.z, matchR, door.modelHash, false, false, false)
                    if found ~= 0 and DoesEntityExist(found) then
                        rt.obj = found
                        registerDoorInteraction(doorId, rt)
                        refreshLiveDoorPrompt(doorId)
                    elseif not rt.gemId then
                        registerDoorInteraction(doorId, rt)
                        refreshLiveDoorPrompt(doorId)
                    end
                end

                if door.doorType == 'double' and door.pairModelHash and door.pairX and door.pairY and door.pairZ then
                    if not rt.pairObj or rt.pairObj == 0 or not DoesEntityExist(rt.pairObj) then
                        local foundP = GetClosestObjectOfType(door.pairX, door.pairY, door.pairZ, 2.2, door.pairModelHash, false, false, false)
                        if foundP ~= 0 then rt.pairObj = foundP end
                    end
                end

                -- Re-apply closed/locked or forced-open state on first stream or state change
                if rt.lastLocked ~= door.locked or rt.lastForcedOpen ~= (door.forcedOpen == true) then
                    applyDoorState(door, rt)
                    refreshLiveDoorPrompt(doorId)
                elseif door.locked and door.doorType ~= 'roller' and door.doorType ~= 'sliding' and IsDoorRegisteredWithSystem(rt.hash) then
                    local curSt = DoorSystemGetDoorState(rt.hash)
                    if curSt ~= 4 and curSt ~= 1 then
                        applyDoorState(door, rt)
                    end
                elseif door.forcedOpen and not door.locked and door.doorType ~= 'roller' and door.doorType ~= 'sliding' and IsDoorRegisteredWithSystem(rt.hash) then
                    DoorSystemSetHoldOpen(rt.hash, true)
                    DoorSystemSetOpenRatio(rt.hash, (tonumber(door.openDir) == -1.0) and -0.95 or 0.95, false, true)
                end
            elseif dist > (Config.StreamDist + 4.0) and liveDoors[doorId] then
                removeLiveDoor(doorId)
            end
        end

        -- 2. Auto-discover any unregistered 24/7 shop staff doors nearby
        if next(Config.AutoLockShopStaffModels or {}) then
            for modelHash, meta in pairs(Config.AutoLockShopStaffModels) do
                local obj = GetClosestObjectOfType(pPos.x, pPos.y, pPos.z, Config.StreamDist, modelHash, false, false, false)
                if obj ~= 0 and DoesEntityExist(obj) then
                    local op = GetEntityCoords(obj)
                    local alreadyKnown = false
                    for _, d in pairs(doorsById) do
                        if d.modelHash == modelHash and #(vector3(d.x, d.y, d.z) - op) < 3.5 then
                            alreadyKnown = true
                            break
                        end
                    end
                    if not alreadyKnown then
                        local autoId = ('auto_staff_%d_%d'):format(math.floor(op.x), math.floor(op.y))
                        TriggerServerEvent('gem_accesscontrol:ensureAutoDoor', {
                            id            = autoId,
                            label         = meta.label or 'Staff Area Door',
                            category      = meta.category or 'shop_staff',
                            doorType      = meta.doorType or 'swing',
                            modelHash     = modelHash,
                            x             = op.x,
                            y             = op.y,
                            z             = op.z,
                            heading       = GetEntityHeading(obj),
                            locked        = meta.defaultLocked ~= false,
                            defaultLocked = meta.defaultLocked ~= false,
                            allowBreakIn  = meta.allowBreakIn == true,
                            allowedJobs   = { 'police' },
                            allowedChars  = {},
                        })
                    end
                end
            end
        end

        Wait(Config.ScanIntervalMs or 600)
    end
end)

-- =============================================================================
-- NETWORK SYNC & AUDIO FX
-- =============================================================================
RegisterNetEvent('gem_accesscontrol:syncAll', function(allDoors)
    for id in pairs(liveDoors) do
        removeLiveDoor(id)
    end
    doorsById = allDoors or {}
end)

RegisterNetEvent('gem_accesscontrol:syncDoor', function(doorId, door)
    if not doorId or not door then return end
    doorsById[doorId] = door
    local rt = liveDoors[doorId]
    if rt then
        applyDoorState(door, rt)
        refreshLiveDoorPrompt(doorId)
    end
end)

RegisterNetEvent('gem_accesscontrol:removeDoor', function(doorId)
    removeLiveDoor(doorId)
    doorsById[doorId] = nil
end)

RegisterNetEvent('gem_accesscontrol:authState', function(state)
    authState = state or authState
    for doorId in pairs(liveDoors) do
        refreshLiveDoorPrompt(doorId)
    end
end)

RegisterNetEvent('gem_accesscontrol:doorFx', function(doorId, kind, coords)
    if not coords then return end
    local p = vector3(coords.x, coords.y, coords.z)
    if #(GetEntityCoords(PlayerPedId()) - p) > 25.0 then return end
    if kind == 'force' then
        PlaySoundFromCoord(-1, 'DOOR_BREAK', p.x, p.y, p.z, 'DLC_HEIST_BIOLAB_PREP_HACKING_SOUNDS', false, 20.0, false)
        PlaySoundFromCoord(-1, 'Hit_Out', p.x, p.y, p.z, 'GTAO_FM_Events_Soundset', false, 18.0, false)
    elseif kind == 'lockpick' then
        PlaySoundFromCoord(-1, 'PIN_BUTTON', p.x, p.y, p.z, 'ATM_SOUNDS', false, 10.0, false)
    elseif kind == 'card' then
        PlaySoundFromCoord(-1, 'Keycard_Success', p.x, p.y, p.z, 'DLC_HEISTS_GENERAL_FRONTEND_SOUNDS', false, 12.0, false)
        PlaySoundFromCoord(-1, 'PIN_BUTTON', p.x, p.y, p.z, 'ATM_SOUNDS', false, 8.0, false)
    elseif kind == 'lock' or kind == 'unlock' then
        PlaySoundFromCoord(-1, 'CLICK_BACK', p.x, p.y, p.z, 'WEB_NAVIGATION_SOUNDS_PHONE', false, 8.0, false)
    end
end)

AddEventHandler('onClientResourceStart', function(res)
    if res ~= 'gem_interaction' then return end
    Wait(300)
    for doorId, rt in pairs(liveDoors) do
        rt.gemId = nil
        registerDoorInteraction(doorId, rt)
        refreshLiveDoorPrompt(doorId)
    end
end)

CreateThread(function()
    Wait(500)
    TriggerServerEvent('gem_accesscontrol:requestSync')
end)

-- Shared access for devmenu.lua
GemAccessControl = {
    GetDoors     = function() return doorsById end,
    GetAuthState = function() return authState end,
    Notify       = notify,
}

-- Client Exports
exports('IsDoorLocked', function(doorId)
    local d = doorsById[tostring(doorId)]
    return d ~= nil and d.locked == true
end)

exports('GetAllDoors', function()
    return doorsById
end)

-- Read-only snapshot for depot_devtools debug overlay
exports('GetDebugState', function()
    local pPos = GetEntityCoords(PlayerPedId())
    local total, live = 0, 0
    for _ in pairs(doorsById) do total = total + 1 end
    local nearest, nearestDist = nil, 99999.0
    for id, rt in pairs(liveDoors) do
        live = live + 1
        local d = doorsById[id]
        if d then
            local pos = vector3(d.x, d.y, d.z)
            if rt.obj and rt.obj ~= 0 and DoesEntityExist(rt.obj) then
                pos = GetEntityCoords(rt.obj)
            end
            local dist = #(pPos - pos)
            if dist < nearestDist then
                nearestDist = dist
                nearest = {
                    id       = id,
                    label    = d.label,
                    locked   = d.locked == true,
                    doorType = d.doorType,
                    dist     = dist,
                }
            end
        end
    end
    return {
        totalDoors     = total,
        liveDoorsCount = live,
        auth           = authState,
        nearest        = nearest,
    }
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for id in pairs(liveDoors) do
        removeLiveDoor(id)
    end
end)

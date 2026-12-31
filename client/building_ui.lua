-- =============================================================================
-- gem_accesscontrol :: Building Security Panel Prop & NUI Controller
-- =============================================================================
-- Streams wall-mounted alarm/security panels for every configured building
-- (MRPD Lobby + future player-owned properties) at 0.00 ms idle when away,
-- and drives the ewe-inventory-styled Building Management NUI.
-- =============================================================================

local buildings      = {}
local spawnedPanels  = {} -- [buildingId] = { obj, giId }
local activeBuilding = nil
local uiOpen         = false

for bId, bDef in pairs(Config.Buildings or {}) do
    buildings[tostring(bId)] = bDef
end

local function loadModel(hash)
    if not hash or not IsModelInCdimage(hash) then return false end
    RequestModel(hash)
    local deadline = GetGameTimer() + 4000
    while not HasModelLoaded(hash) and GetGameTimer() < deadline do
        Wait(15)
    end
    return HasModelLoaded(hash)
end

local function despawnPanel(bId)
    local rt = spawnedPanels[bId]
    if not rt then return end
    if rt.giId and GetResourceState('gem_interaction') == 'started' then
        pcall(function() exports.gem_interaction:Remove(rt.giId) end)
    end
    if rt.obj and rt.obj ~= 0 and DoesEntityExist(rt.obj) then
        DeleteEntity(rt.obj)
    end
    spawnedPanels[bId] = nil
end

local function openBuildingPanel(buildingId)
    local bId = tostring(buildingId or 'mrpd')
    if not buildings[bId] then
        if GemAccessControl and GemAccessControl.Notify then
            GemAccessControl.Notify('No security panel configured for this building.', 'error')
        end
        return false
    end
    TriggerServerEvent('gem_accesscontrol:buildingOpen', bId)
    return true
end

local function closeBuildingPanel(silent)
    if not uiOpen then return end
    local closingId = activeBuilding
    uiOpen = false
    activeBuilding = nil
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'close' })
    TriggerServerEvent('gem_accesscontrol:buildingClose', closingId)
    if not silent then
        PlaySoundFrontend(-1, 'BACK', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
    end
end

local function registerPanelPrompt(bId, bDef, obj)
    if GetResourceState('gem_interaction') ~= 'started' then return nil end
    local p = bDef.panel
    if not p then return nil end
    local opts = {
        id           = 'gem_bld_panel_' .. bId,
        label        = p.label or ('Security Panel (' .. (bDef.name or bId) .. ')'),
        viewDist     = p.viewDist or 4.2,
        interactDist = p.interactDist or 1.9,
        priority     = 4,
        canInteract  = function() return not uiOpen end,
        onSelect     = function() openBuildingPanel(bId) end,
    }
    local ok, gid = pcall(function()
        if obj and obj ~= 0 and DoesEntityExist(obj) then
            return exports.gem_interaction:AddEntity(obj, opts)
        else
            opts.coords = p.coords
            return exports.gem_interaction:AddPoint(opts)
        end
    end)
    return ok and gid or nil
end

local function spawnPanel(bId, bDef)
    local p = bDef.panel
    if not p or not p.coords then return end
    local mdl = p.model
    if not loadModel(mdl) then
        mdl = p.fallback
        if not loadModel(mdl) then mdl = nil end
    end

    local obj = 0
    if mdl then
        obj = CreateObjectNoOffset(mdl, p.coords.x, p.coords.y, p.coords.z, false, false, false)
        if obj ~= 0 and DoesEntityExist(obj) then
            SetEntityHeading(obj, p.heading or 0.0)
            FreezeEntityPosition(obj, true)
            SetEntityInvincible(obj, true)
            SetEntityLodDist(obj, 60)
        end
        SetModelAsNoLongerNeeded(mdl)
    end

    local giId = registerPanelPrompt(bId, bDef, obj)
    spawnedPanels[bId] = { obj = obj, giId = giId }
end

-- Low-resmon panel prop streamer (1.0s cadence -> 0.00 ms idle away from buildings)
CreateThread(function()
    while true do
        local pPos = GetEntityCoords(PlayerPedId())
        for bId, bDef in pairs(buildings) do
            local p = bDef.panel
            if p and p.coords then
                local dist = #(pPos - p.coords)
                local spawnD = p.spawnDist or 45.0
                local despawnD = p.despawnDist or 60.0
                if not spawnedPanels[bId] and dist <= spawnD then
                    spawnPanel(bId, bDef)
                elseif spawnedPanels[bId] and dist > despawnD then
                    despawnPanel(bId)
                elseif spawnedPanels[bId] and spawnedPanels[bId].obj ~= 0 and not DoesEntityExist(spawnedPanels[bId].obj) then
                    despawnPanel(bId)
                    spawnPanel(bId, bDef)
                end
            end
        end
        Wait(1000)
    end
end)

AddEventHandler('onClientResourceStart', function(res)
    if res ~= 'gem_interaction' then return end
    Wait(400)
    for bId, rt in pairs(spawnedPanels) do
        local bDef = buildings[bId]
        if bDef then
            rt.giId = registerPanelPrompt(bId, bDef, rt.obj)
        end
    end
end)

-- =============================================================================
-- NETWORK EVENTS & NUI CALLBACKS
-- =============================================================================
RegisterNetEvent('gem_accesscontrol:syncBuildingDef', function(def)
    if type(def) ~= 'table' or not def.id then return end
    local id = tostring(def.id)
    despawnPanel(id)
    buildings[id] = def
end)

RegisterNetEvent('gem_accesscontrol:buildingPayload', function(payload)
    if type(payload) ~= 'table' then return end
    activeBuilding = payload.id
    uiOpen = true
    SetNuiFocus(true, true)
    PlaySoundFrontend(-1, 'SELECT', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
    SendNUIMessage({
        action   = 'open',
        building = payload,
    })
end)

RegisterNetEvent('gem_accesscontrol:buildingDelta', function(buildingId, pointId, patch)
    if not uiOpen or activeBuilding ~= buildingId then return end
    SendNUIMessage({
        action  = 'delta',
        pointId = pointId,
        patch   = patch,
    })
end)

RegisterNUICallback('close', function(_, cb)
    closeBuildingPanel(false)
    cb({ ok = true })
end)

RegisterNUICallback('toggleDoor', function(data, cb)
    if not uiOpen or not activeBuilding or type(data) ~= 'table' then
        cb({ ok = false })
        return
    end
    PlaySoundFrontend(-1, 'CLICK_BACK', 'WEB_NAVIGATION_SOUNDS_PHONE', true)
    TriggerServerEvent('gem_accesscontrol:buildingSetDoor', {
        buildingId = activeBuilding,
        pointId    = data.pointId,
        action     = data.action or 'toggle',
        locked     = data.locked,
    })
    cb({ ok = true })
end)

RegisterNUICallback('setMode', function(data, cb)
    if not uiOpen or not activeBuilding or type(data) ~= 'table' then
        cb({ ok = false })
        return
    end
    PlaySoundFrontend(-1, 'NAV_LEFT_RIGHT', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
    TriggerServerEvent('gem_accesscontrol:buildingSetDoor', {
        buildingId = activeBuilding,
        pointId    = data.pointId,
        action     = 'setMode',
        mode       = data.mode,
    })
    cb({ ok = true })
end)

RegisterNUICallback('bulkAction', function(data, cb)
    if not uiOpen or not activeBuilding or type(data) ~= 'table' then
        cb({ ok = false })
        return
    end
    PlaySoundFrontend(-1, 'SELECT', 'HUD_FRONTEND_DEFAULT_SOUNDSET', true)
    TriggerServerEvent('gem_accesscontrol:buildingBulkAction', {
        buildingId = activeBuilding,
        bulk       = data.bulk,
        zone       = data.zone or 'all',
    })
    cb({ ok = true })
end)

-- Convenience command for testing / quick access (permission gate ready in server)
RegisterCommand('building', function(_, args)
    local id = (args and args[1] and args[1] ~= '') and args[1] or 'mrpd'
    openBuildingPanel(id)
end, false)

exports('OpenBuildingPanel', openBuildingPanel)
exports('CloseBuildingPanel', function() closeBuildingPanel(true) end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if uiOpen then
        SetNuiFocus(false, false)
    end
    for bId in pairs(spawnedPanels) do
        despawnPanel(bId)
    end
end)

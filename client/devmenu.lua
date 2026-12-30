-- =============================================================================
-- gem_accesscontrol :: /accesscontrol Dev Menu (Built With ewe-ui)
-- =============================================================================
-- Allows admins/devs to quickly point at any door (swing, double, sliding, or
-- roller door) in any enterable building and save it to SQL `gem_doors`.
-- =============================================================================

local inspectorOn = false

local function parseCsvList(str)
    local out = {}
    if not str or str == '' then return out end
    for part in string.gmatch(str, '[^,]+') do
        local trimmed = part:gsub('^%s*(.-)%s*$', '%1')
        if trimmed ~= '' then out[#out + 1] = trimmed end
    end
    return out
end

local function raycastAimedObject(maxDist)
    local camPos = GetGameplayCamCoord()
    local camRot = GetGameplayCamRot(2)
    local rx, rz = math.rad(camRot.x), math.rad(camRot.z)
    local dir = vector3(-math.sin(rz) * math.cos(rx), math.cos(rz) * math.cos(rx), math.sin(rx))
    local dest = camPos + dir * (maxDist or 6.5)

    local handle = StartShapeTestRay(camPos.x, camPos.y, camPos.z, dest.x, dest.y, dest.z, 16, PlayerPedId(), 0)
    local _, hit, hitCoords, _, ent = GetShapeTestResult(handle)
    if hit == 1 and ent ~= 0 and DoesEntityExist(ent) and IsEntityAnObject(ent) then
        return ent, hitCoords
    end
    return 0, nil
end

local function findClosestObject(maxDist, excludeEnt)
    local pPos = GetEntityCoords(PlayerPedId())
    local objs = GetGamePool('CObject')
    local best, bestD = 0, maxDist or 4.5
    for i = 1, #objs do
        local o = objs[i]
        if o ~= excludeEnt and DoesEntityExist(o) then
            local d = #(GetEntityCoords(o) - pPos)
            if d < bestD then
                best, bestD = o, d
            end
        end
    end
    return best
end

local function openAddDoorDialog(pairMode)
    local obj = raycastAimedObject(7.0)
    if obj == 0 then obj = findClosestObject(4.5, 0) end
    if obj == 0 then
        GemAccessControl.Notify('Aim at or stand next to a door object first.', 'warning')
        return
    end

    local pairObj = 0
    if pairMode then
        pairObj = findClosestObject(4.5, obj)
        if pairObj == 0 then
            GemAccessControl.Notify('Could not find a second nearby door for the pair.', 'warning')
            return
        end
    end

    local pos = GetEntityCoords(obj)
    local hdg = GetEntityHeading(obj)
    local mdl = GetEntityModel(obj)

    local input = exports['ewe-ui']:InputDialog({
        title = pairMode and 'Add Double Door Pair' or 'Add Door to Access Control',
        fields = {
            { label = 'Door Label', type = 'text', required = true },
            {
                label = 'Category',
                type = 'select',
                required = true,
                options = {
                    { label = 'Shop Staff Area', value = 'shop_staff' },
                    { label = 'Business / Office', value = 'business' },
                    { label = 'Roller / Garage Door', value = 'roller' },
                    { label = 'Police / Restricted', value = 'police' },
                    { label = 'Private Residence', value = 'private' },
                },
            },
            {
                label = 'Door Type',
                type = 'select',
                required = true,
                options = pairMode and {
                    { label = 'Double Swing Doors', value = 'double' },
                } or {
                    { label = 'Swing Door', value = 'swing' },
                    { label = 'Roller Door', value = 'roller' },
                    { label = 'Sliding Door', value = 'sliding' },
                },
            },
            { label = 'Allowed Jobs (comma-separated, e.g. police, gopostal)', type = 'text' },
            { label = 'Locked by Default', type = 'checkbox', checked = true },
            { label = 'Allow Force Open / Lockpick', type = 'checkbox', checked = false },
        },
    })
    if not input then return end

    local label = tostring(input[1] or 'Door')
    local id = label:lower():gsub('[^a-z0-9]+', '_'):gsub('^_+', ''):gsub('_+$', '')
    if id == '' then id = 'door' end
    id = ('%s_%d_%d'):format(id:sub(1, 32), math.floor(pos.x), math.floor(pos.y))

    local def = {
        id            = id,
        label         = label,
        category      = input[2] or 'business',
        doorType      = pairMode and 'double' or (input[3] or 'swing'),
        modelHash     = mdl,
        x             = pos.x,
        y             = pos.y,
        z             = pos.z,
        heading       = hdg,
        allowedJobs   = parseCsvList(input[4]),
        allowedChars  = {},
        defaultLocked = input[5] == true,
        locked        = input[5] == true,
        allowBreakIn  = input[6] == true,
    }

    if pairMode and pairObj ~= 0 then
        local pp = GetEntityCoords(pairObj)
        def.pairModelHash = GetEntityModel(pairObj)
        def.pairX = pp.x
        def.pairY = pp.y
        def.pairZ = pp.z
    end

    TriggerServerEvent('gem_accesscontrol:saveDoor', def)
end

local function openDoorEditor(door)
    exports['ewe-ui']:ContextMenu({
        title    = door.label,
        subtitle = ('%s • %s'):format(door.doorType:upper(), door.locked and 'LOCKED' or 'UNLOCKED'),
        icon     = door.locked and 'lock' or 'lock-open',
        items    = {
            {
                id          = 'toggle_lock',
                label       = door.locked and 'Unlock Door' or 'Lock Door',
                icon        = door.locked and 'lock-open' or 'lock',
                onSelect    = function()
                    TriggerServerEvent('gem_accesscontrol:toggleLock', door.id)
                end,
            },
            {
                id          = 'edit_jobs',
                label       = 'Edit Allowed Jobs',
                description = table.concat(door.allowedJobs or {}, ', '),
                icon        = 'users',
                onSelect    = function()
                    local res = exports['ewe-ui']:InputDialog({
                        title  = 'Allowed Jobs — ' .. door.label,
                        fields = {
                            { label = 'Jobs (comma-separated)', type = 'text', required = false },
                        },
                    })
                    if res then
                        local updated = {}
                        for k, v in pairs(door) do updated[k] = v end
                        updated.allowedJobs = parseCsvList(res[1])
                        TriggerServerEvent('gem_accesscontrol:saveDoor', updated)
                    end
                end,
            },
            {
                id       = 'toggle_breakin',
                label    = 'Allow Force Open / Lockpick',
                toggle   = door.allowBreakIn == true,
                onChange = function(enabled)
                    local updated = {}
                    for k, v in pairs(door) do updated[k] = v end
                    updated.allowBreakIn = enabled
                    TriggerServerEvent('gem_accesscontrol:saveDoor', updated)
                end,
            },
            {
                id       = 'delete_door',
                label    = 'Delete Door (SQL)',
                icon     = 'trash-2',
                onSelect = function()
                    local confirm = exports['ewe-ui']:AlertDialog({
                        title   = 'Delete Door?',
                        message = ('Remove "%s" (%s) from SQL?'):format(door.label, door.id),
                        confirm = 'Delete',
                        cancel  = 'Cancel',
                    })
                    if confirm then
                        TriggerServerEvent('gem_accesscontrol:deleteDoor', door.id)
                    end
                end,
            },
        },
    })
end

local function buildDoorListItems(maxDist)
    local pPos = GetEntityCoords(PlayerPedId())
    local items = {}
    for _, door in pairs(GemAccessControl.GetDoors()) do
        local d = #(pPos - vector3(door.x, door.y, door.z))
        if not maxDist or d <= maxDist then
            local ref = door
            items[#items + 1] = {
                id          = 'door_' .. door.id,
                label       = door.label,
                description = ('%s • %.1fm'):format(door.category, d),
                value       = door.locked and 'LOCKED' or 'OPEN',
                icon        = door.locked and 'lock' or 'lock-open',
                arrow       = true,
                onSelect    = function()
                    openDoorEditor(ref)
                end,
            }
        end
    end
    table.sort(items, function(a, b) return a.label < b.label end)
    if #items == 0 then
        items[1] = { label = 'No doors found', disabled = true }
    end
    return items
end

RegisterCommand('accesscontrol', function()
    if GetResourceState('ewe-ui') ~= 'started' then
        GemAccessControl.Notify('ewe-ui is required for the /accesscontrol menu.', 'error')
        return
    end
    if not GemAccessControl.GetAuthState().isAdmin then
        GemAccessControl.Notify('Admin / owner permission required for /accesscontrol.', 'error')
        return
    end

    exports['ewe-ui']:ContextMenu({
        title    = 'Access Control',
        subtitle = 'SQL Door & Roller Lock Manager',
        icon     = 'lock',
        items    = {
            {
                id          = 'add_single',
                label       = 'Add Aimed / Nearest Door',
                description = 'Swing, sliding, or roller door',
                icon        = 'plus',
                onSelect    = function()
                    CreateThread(function() openAddDoorDialog(false) end)
                end,
            },
            {
                id          = 'add_double',
                label       = 'Add Double Door Pair',
                description = 'Locks two adjacent doors together',
                icon        = 'copy',
                onSelect    = function()
                    CreateThread(function() openAddDoorDialog(true) end)
                end,
            },
            {
                label = 'Nearby Doors (25m)',
                icon  = 'map-pin',
                items = buildDoorListItems(25.0),
            },
            {
                label = 'All Saved Doors (SQL)',
                icon  = 'database',
                items = buildDoorListItems(nil),
            },
            {
                id       = 'inspector',
                label    = 'Aim Door Inspector',
                toggle   = inspectorOn,
                onChange = function(on)
                    inspectorOn = on
                end,
            },
        },
    })
end, false)

-- Optional lightweight crosshair door inspector (0.00 ms when OFF)
CreateThread(function()
    while true do
        if not inspectorOn then
            Wait(400)
        else
            local obj, hit = raycastAimedObject(8.0)
            if obj ~= 0 and hit then
                local op = GetEntityCoords(obj)
                local mdl = GetEntityModel(obj)
                local ok, sx, sy = World3dToScreen2d(op.x, op.y, op.z + 0.15)
                if ok then
                    SetTextFont(4); SetTextScale(0.30, 0.30); SetTextCentre(true)
                    SetTextColour(140, 220, 255, 255); SetTextOutline()
                    BeginTextCommandDisplayText('STRING')
                    AddTextComponentSubstringPlayerName(('MODEL: %d | (%.2f, %.2f, %.2f)'):format(mdl, op.x, op.y, op.z))
                    EndTextCommandDisplayText(sx, sy)
                end
            end
            Wait(0)
        end
    end
end)

-- =============================================================================
-- gem_accesscontrol :: Server SQL Door Persistence, Auth & Lockpick Sync
-- =============================================================================
-- Supports oxmysql (table `gem_doors`) with automatic JSON fallback
-- (`data/gem_doors.json`) if oxmysql is not running yet.
--
-- Fires server events for other resources (e.g. gem_robbery):
--   • gem_accesscontrol:doorForced(src, doorId, coords)
--   • gem_accesscontrol:doorLockpicked(src, doorId, coords)
--   • gem_accesscontrol:doorLockChanged(doorId, locked, src)
-- =============================================================================

local doorsById         = {}
local useOxMySQL        = false
local JSON_PATH         = 'data/gem_doors.json'
local relockTokens      = {} -- [doorId] = token for 'locked' (auto-relock card access) mode
local runtimeBuildings  = {} -- [buildingId] = building def (Config.Buildings + RegisterBuilding)
local openPanelViewers  = {} -- [buildingId] = { [src] = true }

local function normalizeMode(m)
    local s = tostring(m or Config.DefaultDoorMode or 'manual'):lower()
    if s ~= 'locked' and s ~= 'manual' and s ~= 'unlocked' then
        return Config.DefaultDoorMode or 'manual'
    end
    return s
end

local function copyArray(t)
    local out = {}
    if type(t) == 'table' then
        for i = 1, #t do
            local v = tostring(t[i] or ''):gsub('^%s*(.-)%s*$', '%1')
            if v ~= '' then out[#out + 1] = v end
        end
    end
    return out
end

local function normalizeDoor(def)
    if type(def) ~= 'table' or not def.id or not def.modelHash or not def.x or not def.y or not def.z then
        return nil
    end
    local dType = tostring(def.doorType or def.door_type or 'swing'):lower()
    if dType ~= 'swing' and dType ~= 'double' and dType ~= 'roller' and dType ~= 'sliding' then
        dType = 'swing'
    end
    local mode = normalizeMode(def.mode)
    local isLocked = (def.locked ~= nil) and (def.locked == true or tonumber(def.locked) == 1) or true
    if mode == 'unlocked' then isLocked = false end
    return {
        id            = tostring(def.id),
        label         = tostring(def.label or def.id),
        category      = tostring(def.category or 'business'),
        doorType      = dType,
        modelHash     = math.floor(tonumber(def.modelHash or def.model_hash) or 0),
        x             = tonumber(def.x) or 0.0,
        y             = tonumber(def.y) or 0.0,
        z             = tonumber(def.z) or 0.0,
        heading       = tonumber(def.heading) or 0.0,
        pairModelHash = def.pairModelHash or def.pair_model_hash,
        pairX         = def.pairX or def.pair_x,
        pairY         = def.pairY or def.pair_y,
        pairZ         = def.pairZ or def.pair_z,
        handleX       = def.handleX or def.handle_x,
        handleY       = def.handleY or def.handle_y,
        handleZ       = def.handleZ or def.handle_z,
        locked        = isLocked,
        mode          = mode,
        tempUnlock    = false,
        forcedOpen    = (def.forcedOpen == true),
        openDir       = tonumber(def.openDir) or 1.0,
        defaultLocked = (def.defaultLocked ~= nil or def.default_locked ~= nil)
            and ((def.defaultLocked == true) or (tonumber(def.default_locked) == 1))
            or true,
        allowBreakIn  = (def.allowBreakIn == true) or (tonumber(def.allow_break_in) == 1),
        allowedJobs   = copyArray(def.allowedJobs),
        allowedChars  = copyArray(def.allowedChars),
        matchRadius   = tonumber(def.matchRadius) or 2.2,
    }
end

-- =============================================================================
-- EWE IDENTITY, JOB & INVENTORY HELPERS
-- =============================================================================
local function getPlayerCharInfo(src)
    local jobName, charId = nil, nil
    if GetResourceState('ewe-core') == 'started' then
        local ok, char = pcall(function()
            return exports['ewe-core']:GetCharacter(src)
        end)
        if ok and type(char) == 'table' then
            charId = char.id and tostring(char.id) or nil
            if type(char.job) == 'table' then
                local j = char.job.name or char.job.Name
                if j then jobName = tostring(j):lower() end
            end
        end
    end
    return jobName, charId
end

local function isDevAdmin(src)
    if src == 0 then return true end
    if IsPlayerAceAllowed(src, 'ewe.owner') or IsPlayerAceAllowed(src, 'command.accesscontrol') then
        return true
    end
    if GetResourceState('ewe-core') == 'started' then
        local ok, allowed = pcall(function()
            return exports['ewe-core']:HasPermission(src, 'ManageRoles')
        end)
        if ok and allowed == true then return true end
    end
    return false
end

local function isAuthorizedForDoor(src, door)
    if not door then return false end
    -- Shop staff doors are ALWAYS locked break-in doors during gameplay (admins still manage via /accesscontrol)
    if door.category == 'shop_staff' then return false end
    if isDevAdmin(src) then return true end
    local jobName, charId = getPlayerCharInfo(src)
    if jobName then
        for i = 1, #(door.allowedJobs or {}) do
            if tostring(door.allowedJobs[i]):lower() == jobName then
                return true
            end
        end
    end
    if charId then
        for i = 1, #(door.allowedChars or {}) do
            if tostring(door.allowedChars[i]) == charId then
                return true
            end
        end
    end
    return false
end

local function playerHasLockpick(src)
    if GetResourceState('ewe-inventory') == 'started' then
        local ok, has = pcall(function()
            return exports['ewe-inventory']:HasItem(src, Config.LockpickItem, 1, nil, 'carried')
        end)
        return ok and has == true
    end
    return Config.AllowLockpickWithoutInventory == true
end

local function sendPlayerAuthState(src)
    local jobName, charId = getPlayerCharInfo(src)
    TriggerClientEvent('gem_accesscontrol:authState', src, {
        job         = jobName,
        charId      = charId,
        isAdmin     = isDevAdmin(src),
        hasLockpick = playerHasLockpick(src),
    })
end

-- =============================================================================
-- PERSISTENCE LAYER (oxmysql + JSON FALLBACK)
-- =============================================================================
local function saveJsonFallback()
    if useOxMySQL then return end
    local ok, encoded = pcall(json.encode, doorsById)
    if ok and encoded then
        SaveResourceFile(GetCurrentResourceName(), JSON_PATH, encoded, -1)
    end
end

local function persistDoor(door)
    if useOxMySQL then
        exports.oxmysql:execute([[
            INSERT INTO gem_doors (
                id, label, category, door_type, model_hash,
                x, y, z, heading,
                pair_model_hash, pair_x, pair_y, pair_z,
                handle_x, handle_y, handle_z,
                locked, default_locked, mode, allow_break_in,
                allowed_jobs, allowed_chars
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON DUPLICATE KEY UPDATE
                label           = VALUES(label),
                category        = VALUES(category),
                door_type       = VALUES(door_type),
                model_hash      = VALUES(model_hash),
                x               = VALUES(x),
                y               = VALUES(y),
                z               = VALUES(z),
                heading         = VALUES(heading),
                pair_model_hash = VALUES(pair_model_hash),
                pair_x          = VALUES(pair_x),
                pair_y          = VALUES(pair_y),
                pair_z          = VALUES(pair_z),
                handle_x        = VALUES(handle_x),
                handle_y        = VALUES(handle_y),
                handle_z        = VALUES(handle_z),
                locked          = VALUES(locked),
                default_locked  = VALUES(default_locked),
                mode            = VALUES(mode),
                allow_break_in  = VALUES(allow_break_in),
                allowed_jobs    = VALUES(allowed_jobs),
                allowed_chars   = VALUES(allowed_chars)
        ]], {
            door.id, door.label, door.category, door.doorType, door.modelHash,
            door.x, door.y, door.z, door.heading,
            door.pairModelHash, door.pairX, door.pairY, door.pairZ,
            door.handleX, door.handleY, door.handleZ,
            door.locked and 1 or 0, door.defaultLocked and 1 or 0, normalizeMode(door.mode), door.allowBreakIn and 1 or 0,
            json.encode(door.allowedJobs or {}),
            json.encode(door.allowedChars or {}),
        })
    else
        saveJsonFallback()
    end
end

local function removeDoorFromStorage(doorId)
    if useOxMySQL then
        exports.oxmysql:execute('DELETE FROM gem_doors WHERE id = ?', { doorId })
    else
        saveJsonFallback()
    end
end

local function seedDefaultDoors()
    local seeded = 0
    for _, def in ipairs(Config.DefaultDoors or {}) do
        local norm = normalizeDoor(def)
        if norm and not doorsById[norm.id] then
            doorsById[norm.id] = norm
            persistDoor(norm)
            seeded = seeded + 1
        end
    end
    if seeded > 0 then
        print(('^2[gem_accesscontrol]^7 Seeded %d default door(s).'):format(seeded))
    end
end

local function loadAllDoors()
    doorsById = {}
    useOxMySQL = (GetResourceState('oxmysql') == 'started')

    if useOxMySQL then
        exports.oxmysql:execute([[
            CREATE TABLE IF NOT EXISTS `gem_doors` (
                `id` VARCHAR(64) NOT NULL PRIMARY KEY,
                `label` VARCHAR(80) NOT NULL,
                `category` VARCHAR(32) NOT NULL DEFAULT 'business',
                `door_type` VARCHAR(24) NOT NULL DEFAULT 'swing',
                `model_hash` BIGINT NOT NULL,
                `x` DOUBLE NOT NULL,
                `y` DOUBLE NOT NULL,
                `z` DOUBLE NOT NULL,
                `heading` DOUBLE NOT NULL DEFAULT 0,
                `pair_model_hash` BIGINT NULL,
                `pair_x` DOUBLE NULL,
                `pair_y` DOUBLE NULL,
                `pair_z` DOUBLE NULL,
                `handle_x` DOUBLE NULL,
                `handle_y` DOUBLE NULL,
                `handle_z` DOUBLE NULL,
                `locked` TINYINT(1) NOT NULL DEFAULT 1,
                `default_locked` TINYINT(1) NOT NULL DEFAULT 1,
                `mode` VARCHAR(16) NOT NULL DEFAULT 'manual',
                `allow_break_in` TINYINT(1) NOT NULL DEFAULT 0,
                `allowed_jobs` LONGTEXT NOT NULL,
                `allowed_chars` LONGTEXT NOT NULL,
                `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
        ]], {}, function()
            -- Auto-migrate existing tables cleanly if `mode` column does not exist yet
            exports.oxmysql:query("SHOW COLUMNS FROM `gem_doors` LIKE 'mode'", {}, function(cols)
                local function finishQuery()
                    exports.oxmysql:query('SELECT * FROM gem_doors', {}, function(rows)
                        local count = 0
                        if type(rows) == 'table' then
                            for _, r in ipairs(rows) do
                                local okJ, jobs = pcall(json.decode, r.allowed_jobs or '[]')
                                local okC, chars = pcall(json.decode, r.allowed_chars or '[]')
                                local dMode = normalizeMode(r.mode)
                                -- Manual mode remembers its last locked state; 'locked' starts locked; 'unlocked' starts unlocked
                                local startLocked = (dMode == 'manual') and (tonumber(r.locked) == 1)
                                    or ((dMode == 'locked') and true or false)
                                if r.category == 'shop_staff' then
                                    startLocked = (tonumber(r.default_locked) == 1)
                                end
                                local norm = normalizeDoor({
                                    id              = r.id,
                                    label           = r.label,
                                    category        = r.category,
                                    door_type       = r.door_type,
                                    model_hash      = r.model_hash,
                                    x               = r.x,
                                    y               = r.y,
                                    z               = r.z,
                                    heading         = r.heading,
                                    pair_model_hash = r.pair_model_hash,
                                    pair_x          = r.pair_x,
                                    pair_y          = r.pair_y,
                                    pair_z          = r.pair_z,
                                    handle_x        = r.handle_x,
                                    handle_y        = r.handle_y,
                                    handle_z        = r.handle_z,
                                    locked          = startLocked,
                                    default_locked  = r.default_locked,
                                    mode            = dMode,
                                    allow_break_in  = r.allow_break_in,
                                    allowedJobs     = (okJ and type(jobs) == 'table') and jobs or {},
                                    allowedChars    = (okC and type(chars) == 'table') and chars or {},
                                })
                                if norm then
                                    doorsById[norm.id] = norm
                                    count = count + 1
                                end
                            end
                        end
                        seedDefaultDoors()
                        print(('^2[gem_accesscontrol]^7 SQL connected (oxmysql) — loaded %d door(s).'):format(count))
                        TriggerClientEvent('gem_accesscontrol:syncAll', -1, doorsById)
                    end)
                end

                if type(cols) == 'table' and #cols == 0 then
                    exports.oxmysql:execute("ALTER TABLE `gem_doors` ADD COLUMN `mode` VARCHAR(16) NOT NULL DEFAULT 'manual' AFTER `default_locked`", {}, function()
                        print('^2[gem_accesscontrol]^7 Migrated gem_doors table: added `mode` column.')
                        finishQuery()
                    end)
                else
                    finishQuery()
                end
            end)
        end)
    else
        local raw = LoadResourceFile(GetCurrentResourceName(), JSON_PATH)
        if raw and raw ~= '' then
            local ok, decoded = pcall(json.decode, raw)
            if ok and type(decoded) == 'table' then
                for id, def in pairs(decoded) do
                    local norm = normalizeDoor(def)
                    if norm then
                        norm.locked = norm.defaultLocked
                        doorsById[id] = norm
                    end
                end
            end
        end
        seedDefaultDoors()
        local count = 0
        for _ in pairs(doorsById) do count = count + 1 end
        print(('^3[gem_accesscontrol]^7 oxmysql not detected — using JSON fallback (%d door(s)).'):format(count))
    end
end

CreateThread(function()
    Wait(300)
    loadAllDoors()
end)

-- =============================================================================
-- PUBLIC SERVER EXPORTS
-- =============================================================================
local function notifyBuildingViewers(pointId, statePatch)
    for bId, viewers in pairs(openPanelViewers) do
        local bld = runtimeBuildings[bId]
        if bld and next(viewers) ~= nil then
            for i = 1, #(bld.accessPoints or {}) do
                if bld.accessPoints[i].id == pointId then
                    for src in pairs(viewers) do
                        TriggerClientEvent('gem_accesscontrol:buildingDelta', src, bId, pointId, statePatch)
                    end
                    break
                end
            end
        end
    end
end

local function SetDoorLocked(doorId, locked, persistChange)
    local door = doorsById[tostring(doorId)]
    if not door then return false end
    local nextState = (locked == true)
    -- Cancel any pending auto-relock timer when explicitly changed
    relockTokens[door.id] = (relockTokens[door.id] or 0) + 1
    door.tempUnlock = false
    if door.locked == nextState and not (nextState and door.forcedOpen) then
        notifyBuildingViewers(door.id, { locked = door.locked, mode = door.mode, tempUnlock = false })
        return true
    end
    door.locked = nextState
    if nextState then
        door.forcedOpen = false
    end
    if persistChange then
        persistDoor(door)
    end
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, door.id, door)
    TriggerEvent('gem_accesscontrol:doorLockChanged', door.id, door.locked, 0)
    notifyBuildingViewers(door.id, { locked = door.locked, mode = door.mode, tempUnlock = false })
    return true
end

local function SetDoorMode(doorId, mode)
    local door = doorsById[tostring(doorId)]
    if not door then return false end
    local nextMode = normalizeMode(mode)
    relockTokens[door.id] = (relockTokens[door.id] or 0) + 1
    door.tempUnlock = false
    door.mode = nextMode
    if nextMode == 'locked' then
        door.locked = true
        door.forcedOpen = false
    elseif nextMode == 'unlocked' then
        door.locked = false
        door.forcedOpen = false
    end
    persistDoor(door)
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, door.id, door)
    TriggerEvent('gem_accesscontrol:doorLockChanged', door.id, door.locked, 0)
    notifyBuildingViewers(door.id, { locked = door.locked, mode = door.mode, tempUnlock = false })
    return true
end

local function RegisterBuilding(def)
    if type(def) ~= 'table' or not def.id then return false end
    runtimeBuildings[tostring(def.id)] = def
    TriggerClientEvent('gem_accesscontrol:syncBuildingDef', -1, def)
    return true
end

local function SetBuildingOwner(buildingId, charId, enabled)
    local bld = runtimeBuildings[tostring(buildingId)]
    if not bld or not charId then return false end
    bld.allowedChars = bld.allowedChars or {}
    local cid = tostring(charId)
    for i = #bld.allowedChars, 1, -1 do
        if tostring(bld.allowedChars[i]) == cid then
            table.remove(bld.allowedChars, i)
        end
    end
    if enabled ~= false then
        bld.allowedChars[#bld.allowedChars + 1] = cid
    end
    return true
end

for bId, bDef in pairs(Config.Buildings or {}) do
    runtimeBuildings[tostring(bId)] = bDef
end

local function RegisterDoor(def)
    local norm = normalizeDoor(def)
    if not norm then return false end
    doorsById[norm.id] = norm
    persistDoor(norm)
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, norm.id, norm)
    notifyBuildingViewers(norm.id, { locked = norm.locked, mode = norm.mode, tempUnlock = false })
    return true
end

local function DeleteDoor(doorId)
    local id = tostring(doorId)
    if not doorsById[id] then return false end
    doorsById[id] = nil
    removeDoorFromStorage(id)
    TriggerClientEvent('gem_accesscontrol:removeDoor', -1, id)
    return true
end

exports('GetDoor',          function(doorId) return doorsById[tostring(doorId)] end)
exports('IsDoorLocked',     function(doorId) local d = doorsById[tostring(doorId)]; return d ~= nil and d.locked == true end)
exports('SetDoorLocked',    SetDoorLocked)
exports('SetDoorMode',      SetDoorMode)
exports('RegisterDoor',     RegisterDoor)
exports('DeleteDoor',       DeleteDoor)
exports('RegisterBuilding', RegisterBuilding)
exports('GetBuilding',      function(bId) return runtimeBuildings[tostring(bId)] end)
exports('SetBuildingOwner', SetBuildingOwner)

-- =============================================================================
-- NETWORK EVENTS
-- =============================================================================
RegisterNetEvent('gem_accesscontrol:requestSync', function()
    local src = source
    TriggerClientEvent('gem_accesscontrol:syncAll', src, doorsById)
    sendPlayerAuthState(src)
end)

RegisterNetEvent('gem_accesscontrol:refreshAuth', function()
    sendPlayerAuthState(source)
end)

AddEventHandler('ewe:player:ready', function(src)
    SetTimeout(300, function() sendPlayerAuthState(src) end)
end)

AddEventHandler('ewe-inventory:loaded', function(src)
    SetTimeout(300, function() sendPlayerAuthState(src) end)
end)

-- Also allow registering auto-discovered shop staff doors from clients on first visit
RegisterNetEvent('gem_accesscontrol:ensureAutoDoor', function(def)
    if type(def) ~= 'table' or not def.id or doorsById[def.id] then return end
    if not tostring(def.id):match('^auto_staff_') then return end
    local norm = normalizeDoor(def)
    if not norm then return end
    if not Config.AutoLockShopStaffModels[norm.modelHash] then return end
    doorsById[norm.id] = norm
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, norm.id, norm)
end)

RegisterNetEvent('gem_accesscontrol:toggleLock', function(doorId)
    local src = source
    local door = doorsById[tostring(doorId)]
    if not door then return end
    if door.mode == 'unlocked' then return end
    if not isAuthorizedForDoor(src, door) then return end

    if door.mode == 'locked' then
        -- Auto-Lock / Card Access mode: unlock briefly for passage, then swing shut & re-lock!
        relockTokens[door.id] = (relockTokens[door.id] or 0) + 1
        local myToken = relockTokens[door.id]
        door.locked     = false
        door.tempUnlock = true
        door.forcedOpen = false
        TriggerClientEvent('gem_accesscontrol:syncDoor', -1, door.id, door)
        TriggerClientEvent('gem_accesscontrol:doorFx', -1, door.id, 'card', { x = door.x, y = door.y, z = door.z })
        TriggerEvent('gem_accesscontrol:doorLockChanged', door.id, false, src)
        notifyBuildingViewers(door.id, { locked = false, mode = door.mode, tempUnlock = true })

        local delay = tonumber(Config.AutoRelockMs) or 4500
        SetTimeout(delay, function()
            local cur = doorsById[door.id]
            if not cur or relockTokens[door.id] ~= myToken or cur.mode ~= 'locked' then return end
            cur.locked     = true
            cur.tempUnlock = false
            cur.forcedOpen = false
            TriggerClientEvent('gem_accesscontrol:syncDoor', -1, cur.id, cur)
            TriggerClientEvent('gem_accesscontrol:doorFx', -1, cur.id, 'lock', { x = cur.x, y = cur.y, z = cur.z })
            TriggerEvent('gem_accesscontrol:doorLockChanged', cur.id, true, 0)
            notifyBuildingViewers(cur.id, { locked = true, mode = cur.mode, tempUnlock = false })
        end)
        return
    end

    -- Manual mode: toggle and persist the player's last chosen state!
    relockTokens[door.id] = (relockTokens[door.id] or 0) + 1
    door.tempUnlock = false
    door.locked     = not door.locked
    if door.locked then door.forcedOpen = false end
    persistDoor(door)
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, door.id, door)
    TriggerClientEvent('gem_accesscontrol:doorFx', -1, door.id, door.locked and 'lock' or 'unlock', { x = door.x, y = door.y, z = door.z })
    TriggerEvent('gem_accesscontrol:doorLockChanged', door.id, door.locked, src)
    notifyBuildingViewers(door.id, { locked = door.locked, mode = door.mode, tempUnlock = false })
end)

RegisterNetEvent('gem_accesscontrol:forceDoor', function(doorId, openDir)
    local src = source
    local door = doorsById[tostring(doorId)]
    if not door or not door.locked or not door.allowBreakIn then return end
    door.locked     = false
    door.forcedOpen = true
    door.openDir    = (tonumber(openDir) == -1.0) and -1.0 or 1.0
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, door.id, door)
    TriggerClientEvent('gem_accesscontrol:doorFx', -1, door.id, 'force', { x = door.x, y = door.y, z = door.z })
    TriggerEvent('gem_accesscontrol:doorForced', src, door.id, { x = door.x, y = door.y, z = door.z })
end)

RegisterNetEvent('gem_accesscontrol:lockpickStarted', function(doorId)
    local src = source
    local door = doorsById[tostring(doorId)]
    if not door or not door.locked or not door.allowBreakIn then return end
    TriggerEvent('gem_accesscontrol:doorLockpickAttempt', src, door.id, { x = door.x, y = door.y, z = door.z })
end)

RegisterNetEvent('gem_accesscontrol:lockpickDoor', function(doorId)
    local src = source
    local door = doorsById[tostring(doorId)]
    if not door or not door.locked or not door.allowBreakIn then return end
    if not playerHasLockpick(src) then
        TriggerClientEvent('gem_accesscontrol:notify', src, 'You need a lockpick in your inventory.', 'error')
        return
    end
    door.locked = false
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, door.id, door)
    TriggerClientEvent('gem_accesscontrol:doorFx', -1, door.id, 'lockpick', { x = door.x, y = door.y, z = door.z })
    TriggerEvent('gem_accesscontrol:doorLockpicked', src, door.id, { x = door.x, y = door.y, z = door.z })
end)

RegisterNetEvent('gem_accesscontrol:saveDoor', function(def)
    local src = source
    if not isDevAdmin(src) then
        TriggerClientEvent('gem_accesscontrol:notify', src, 'Access denied.', 'error')
        return
    end
    local norm = normalizeDoor(def)
    if not norm then
        TriggerClientEvent('gem_accesscontrol:notify', src, 'Invalid door data.', 'error')
        return
    end
    doorsById[norm.id] = norm
    persistDoor(norm)
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, norm.id, norm)
    TriggerClientEvent('gem_accesscontrol:notify', src, ('Saved door: %s'):format(norm.label), 'success')
end)

RegisterNetEvent('gem_accesscontrol:deleteDoor', function(doorId)
    local src = source
    if not isDevAdmin(src) then
        TriggerClientEvent('gem_accesscontrol:notify', src, 'Access denied.', 'error')
        return
    end
    if DeleteDoor(doorId) then
        TriggerClientEvent('gem_accesscontrol:notify', src, 'Door deleted from SQL.', 'success')
    end
end)

-- =============================================================================
-- BUILDING SECURITY MANAGEMENT NUI BACKEND (MRPD + EXTENSIBLE PROPERTIES)
-- =============================================================================
local function canManageBuilding(src, bld)
    if not bld then return false end
    -- Permission gate ready for future job/property ownership checks; currently open if permissionGated == false
    if bld.permissionGated ~= true then return true end
    if isDevAdmin(src) then return true end
    local jobName, charId = getPlayerCharInfo(src)
    if jobName then
        for i = 1, #(bld.allowedJobs or {}) do
            if tostring(bld.allowedJobs[i]):lower() == jobName then
                return true
            end
        end
    end
    if charId then
        for i = 1, #(bld.allowedChars or {}) do
            if tostring(bld.allowedChars[i]) == charId then
                return true
            end
        end
    end
    return false
end

local function fetchLinkedGates(gateResource)
    if not gateResource or GetResourceState(gateResource) ~= 'started' then return {} end
    local ok, states = pcall(function()
        return exports[gateResource]:GetGateStates()
    end)
    return (ok and type(states) == 'table') and states or {}
end

local function buildBuildingPayload(bld)
    local gateCaches = {}
    local pointsOut = {}

    for i = 1, #(bld.accessPoints or {}) do
        local ap = bld.accessPoints[i]
        local entry = {
            id          = ap.id,
            kind        = ap.kind or 'door',
            label       = ap.label or ap.id,
            zone        = ap.zone or 'station',
            x           = ap.x,
            y           = ap.y,
            orientation = ap.orientation or 'h',
            double      = (ap.double == true),
            airlock     = (ap.airlock == true),
            span        = ap.span,
            locked      = true,
            mode        = 'locked',
            tempUnlock  = false,
            online      = false,
        }

        if ap.kind == 'gate' and ap.gateId then
            local res = ap.gateResource or 'gem_mrpd_station'
            if not gateCaches[res] then
                gateCaches[res] = fetchLinkedGates(res)
            end
            local gs = gateCaches[res][ap.gateId]
            if gs then
                entry.locked = not (gs.open == true)
                entry.mode   = normalizeMode(gs.mode or 'locked')
                entry.online = true
            end
        else
            local d = doorsById[ap.id]
            if d then
                entry.locked     = (d.locked == true)
                entry.mode       = normalizeMode(d.mode)
                entry.tempUnlock = (d.tempUnlock == true)
                entry.doorType   = d.doorType
                entry.online     = true
            end
        end

        pointsOut[#pointsOut + 1] = entry
    end

    return {
        id              = bld.id,
        name            = bld.name,
        subtitle        = bld.subtitle or '',
        ownerType       = bld.ownerType or 'job',
        permissionGated = (bld.permissionGated == true),
        zones           = bld.zones or {},
        floorplan       = bld.floorplan or {},
        accessPoints    = pointsOut,
    }
end

local function findBuildingAccessPoint(bld, pointId)
    for i = 1, #(bld.accessPoints or {}) do
        if bld.accessPoints[i].id == pointId then
            return bld.accessPoints[i]
        end
    end
    return nil
end

local function applyBuildingPointChange(bld, ap, action, lockedVal, modeVal)
    if ap.kind == 'gate' and ap.gateId then
        local res = ap.gateResource or 'gem_mrpd_station'
        if GetResourceState(res) ~= 'started' then return false end
        local states = fetchLinkedGates(res)
        local cur = states[ap.gateId] or { open = false, mode = 'locked' }
        if action == 'setMode' then
            local nextMode = normalizeMode(modeVal)
            pcall(function() exports[res]:SetGateMode(ap.gateId, nextMode) end)
            return true
        elseif action == 'toggle' then
            local nextOpen = not (cur.open == true)
            pcall(function() exports[res]:SetGateOpen(ap.gateId, nextOpen) end)
            return true
        elseif action == 'setLocked' then
            local nextOpen = not (lockedVal == true)
            pcall(function() exports[res]:SetGateOpen(ap.gateId, nextOpen) end)
            return true
        end
        return false
    end

    local d = doorsById[ap.id]
    if not d then return false end
    if action == 'setMode' then
        return SetDoorMode(ap.id, modeVal)
    elseif action == 'toggle' then
        -- Toggling lock state from the panel on an 'unlocked' door switches it to 'manual' so it actually locks!
        if d.mode == 'unlocked' and not d.locked then
            d.mode = 'manual'
        end
        return SetDoorLocked(ap.id, not d.locked, true)
    elseif action == 'setLocked' then
        if lockedVal == true and d.mode == 'unlocked' then
            d.mode = 'manual'
        end
        return SetDoorLocked(ap.id, lockedVal == true, true)
    end
    return false
end

RegisterNetEvent('gem_accesscontrol:buildingOpen', function(buildingId)
    local src = source
    local bld = runtimeBuildings[tostring(buildingId or 'mrpd')]
    if not bld then
        TriggerClientEvent('gem_accesscontrol:notify', src, 'Security system not found.', 'error')
        return
    end
    if not canManageBuilding(src, bld) then
        TriggerClientEvent('gem_accesscontrol:notify', src, 'Access denied to this security panel.', 'error')
        return
    end
    openPanelViewers[bld.id] = openPanelViewers[bld.id] or {}
    openPanelViewers[bld.id][src] = true
    TriggerClientEvent('gem_accesscontrol:buildingPayload', src, buildBuildingPayload(bld))
end)

RegisterNetEvent('gem_accesscontrol:buildingClose', function(buildingId)
    local src = source
    if buildingId and openPanelViewers[buildingId] then
        openPanelViewers[buildingId][src] = nil
    else
        for _, viewers in pairs(openPanelViewers) do
            viewers[src] = nil
        end
    end
end)

RegisterNetEvent('gem_accesscontrol:buildingSetDoor', function(req)
    local src = source
    if type(req) ~= 'table' then return end
    local bld = runtimeBuildings[tostring(req.buildingId or '')]
    if not bld or not canManageBuilding(src, bld) then return end
    local ap = findBuildingAccessPoint(bld, tostring(req.pointId or ''))
    if not ap then return end
    applyBuildingPointChange(bld, ap, tostring(req.action or 'toggle'), req.locked, req.mode)
end)

RegisterNetEvent('gem_accesscontrol:buildingBulkAction', function(req)
    local src = source
    if type(req) ~= 'table' then return end
    local bld = runtimeBuildings[tostring(req.buildingId or '')]
    if not bld or not canManageBuilding(src, bld) then return end
    local bulk = tostring(req.bulk or '')
    local zoneFilter = req.zone and tostring(req.zone) or 'all'

    for i = 1, #(bld.accessPoints or {}) do
        local ap = bld.accessPoints[i]
        if zoneFilter == 'all' or ap.zone == zoneFilter then
            if bulk == 'lockdown' then
                applyBuildingPointChange(bld, ap, 'setMode', true, 'locked')
                applyBuildingPointChange(bld, ap, 'setLocked', true, nil)
            elseif bulk == 'manual_lock' then
                applyBuildingPointChange(bld, ap, 'setMode', true, 'manual')
                applyBuildingPointChange(bld, ap, 'setLocked', true, nil)
            elseif bulk == 'unlock_all' then
                applyBuildingPointChange(bld, ap, 'setMode', false, 'unlocked')
            elseif bulk == 'manual_open' then
                applyBuildingPointChange(bld, ap, 'setMode', false, 'manual')
                applyBuildingPointChange(bld, ap, 'setLocked', false, nil)
            end
        end
    end
end)

AddEventHandler('gem_accesscontrol:gateStateChanged', function(gateId, isOpen, mode)
    local pointId = 'mrpd_gate_' .. tostring(gateId)
    notifyBuildingViewers(pointId, {
        locked     = not (isOpen == true),
        mode       = normalizeMode(mode or 'locked'),
        tempUnlock = false,
    })
end)

AddEventHandler('playerDropped', function()
    local src = source
    for _, viewers in pairs(openPanelViewers) do
        viewers[src] = nil
    end
end)

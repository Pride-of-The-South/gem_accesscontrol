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

local doorsById  = {}
local useOxMySQL = false
local JSON_PATH  = 'data/gem_doors.json'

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
        locked        = (def.locked ~= nil) and (def.locked == true or tonumber(def.locked) == 1) or true,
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
                locked, default_locked, allow_break_in,
                allowed_jobs, allowed_chars
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                allow_break_in  = VALUES(allow_break_in),
                allowed_jobs    = VALUES(allowed_jobs),
                allowed_chars   = VALUES(allowed_chars)
        ]], {
            door.id, door.label, door.category, door.doorType, door.modelHash,
            door.x, door.y, door.z, door.heading,
            door.pairModelHash, door.pairX, door.pairY, door.pairZ,
            door.handleX, door.handleY, door.handleZ,
            door.locked and 1 or 0, door.defaultLocked and 1 or 0, door.allowBreakIn and 1 or 0,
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
                `allow_break_in` TINYINT(1) NOT NULL DEFAULT 0,
                `allowed_jobs` LONGTEXT NOT NULL,
                `allowed_chars` LONGTEXT NOT NULL,
                `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
        ]], {}, function()
            exports.oxmysql:query('SELECT * FROM gem_doors', {}, function(rows)
                local count = 0
                if type(rows) == 'table' then
                    for _, r in ipairs(rows) do
                        local okJ, jobs = pcall(json.decode, r.allowed_jobs or '[]')
                        local okC, chars = pcall(json.decode, r.allowed_chars or '[]')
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
                            locked          = r.default_locked, -- reset to defaultLocked on server boot
                            default_locked  = r.default_locked,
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
local function SetDoorLocked(doorId, locked)
    local door = doorsById[tostring(doorId)]
    if not door then return false end
    local nextState = (locked == true)
    if door.locked == nextState and not (nextState and door.forcedOpen) then return true end
    door.locked = nextState
    if nextState then
        door.forcedOpen = false
    end
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, door.id, door)
    TriggerEvent('gem_accesscontrol:doorLockChanged', door.id, door.locked, 0)
    return true
end

local function RegisterDoor(def)
    local norm = normalizeDoor(def)
    if not norm then return false end
    doorsById[norm.id] = norm
    persistDoor(norm)
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, norm.id, norm)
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

exports('GetDoor',       function(doorId) return doorsById[tostring(doorId)] end)
exports('IsDoorLocked',  function(doorId) local d = doorsById[tostring(doorId)]; return d ~= nil and d.locked == true end)
exports('SetDoorLocked', SetDoorLocked)
exports('RegisterDoor',  RegisterDoor)
exports('DeleteDoor',    DeleteDoor)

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
    if not isAuthorizedForDoor(src, door) then return end
    door.locked = not door.locked
    TriggerClientEvent('gem_accesscontrol:syncDoor', -1, door.id, door)
    TriggerClientEvent('gem_accesscontrol:doorFx', -1, door.id, door.locked and 'lock' or 'unlock', { x = door.x, y = door.y, z = door.z })
    TriggerEvent('gem_accesscontrol:doorLockChanged', door.id, door.locked, src)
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

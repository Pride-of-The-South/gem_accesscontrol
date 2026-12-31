Config = {}

-- =============================================================================
-- LOCKPICK / BREAK-IN SETTINGS (INTEGRATES WITH ewe-inventory)
-- =============================================================================
Config.LockpickItem                  = 'lockpick' -- Item ID checked in ewe-inventory ('carried' scope)
Config.AllowLockpickWithoutInventory = false      -- If ewe-inventory IS running, strictly require the item
Config.ConsumeLockpickOnFail         = false      -- Optional: remove lockpick if SkillCheck fails
Config.ForceDoorHoldMs               = 1500
Config.LockpickHoldMs                = 3000

-- =============================================================================
-- DOOR SECURITY MODES & AUTO-RELOCK TIMING
-- =============================================================================
-- Modes supported per door / gate:
--   • 'locked'   : Locked at all times; authorized keycard opens & auto-locks behind user
--   • 'manual'   : Remembers its last locked/unlocked state as changed by players
--   • 'unlocked' : Always unlocked with NO GI prompt (functions like a regular door)
Config.DefaultDoorMode = 'manual'
Config.AutoRelockMs    = 4500 -- ms before a 'locked' (card access) door swings shut & re-locks

-- =============================================================================
-- INTERACTION & LOW-RESMON STREAMING DISTANCES
-- =============================================================================
Config.ViewDist       = 4.5  -- Distance at which white 'O' appears on door handle
Config.InteractDist   = 2.0  -- Distance at which 'O' morphs into [E] prompt
Config.StreamDist     = 18.0 -- Distance at which doors register with GTA DoorSystem & gem_interaction
Config.ScanIntervalMs = 600  -- Low-resmon background scan cadence (0.00 ms idle!)

-- =============================================================================
-- AUTO-LOCKED SHOP STAFF DOORS (ALL VANILLA 24/7 STORES ACROSS THE MAP)
-- =============================================================================
-- Any matching door not already explicitly stored in SQL is automatically closed,
-- locked, and breakable/lockpickable so shop back rooms stay secured everywhere.
Config.AutoLockShopStaffModels = {
    [`v_ilev_247_offdorr`] = {
        label         = 'Staff Area Door',
        category      = 'shop_staff',
        doorType      = 'swing',
        allowBreakIn  = true,
        defaultLocked = true,
    },
}

-- =============================================================================
-- PRE-SEEDED DEFAULT DOORS (ALL 9 VANILLA 24/7 STAFF DOORS)
-- =============================================================================
local function make247StaffDoor(id, label, x, y, z, heading)
    return {
        id            = id,
        label         = label,
        category      = 'shop_staff',
        doorType      = 'swing',
        modelHash     = `v_ilev_247_offdorr`,
        x             = x,
        y             = y,
        z             = z,
        heading       = heading,
        locked        = true,
        defaultLocked = true,
        allowBreakIn  = true,
        allowedJobs   = { 'police' },
        allowedChars  = {},
        -- Client matches nearest physical `v_ilev_247_offdorr` within 3.5m of (x,y,z)
        matchRadius   = 3.5,
    }
end

Config.DefaultDoors = {
    make247StaffDoor('strawberry_247_staff', 'Strawberry 24/7 Staff Door',   27.60,   -1341.20,  29.50, 180.0),
    make247StaffDoor('vinewood_247_staff',   'Vinewood 24/7 Staff Door',    377.01,     331.48, 103.57, 166.0),
    make247StaffDoor('tataviam_247_staff',   'Tataviam 24/7 Staff Door',   2551.32,     384.11, 108.62, 268.5),
    make247StaffDoor('banham_247_staff',     'Banham 24/7 Staff Door',    -3045.66,     585.70,   7.91, 287.8),
    make247StaffDoor('chumash_247_staff',    'Chumash 24/7 Staff Door',   -3248.13,    1003.56,  12.83, 265.5),
    make247StaffDoor('harmony_247_staff',    'Harmony 24/7 Staff Door',     546.84,    2665.03,  42.16,   8.5),
    make247StaffDoor('senora_247_staff',     'Senora Fwy 24/7 Staff Door', 2674.20,    3285.10,  55.24, 241.5),
    make247StaffDoor('sandy_247_staff',      'Sandy Shores 24/7 Staff Door', 1959.77,  3746.74,  32.34, 210.5),
    make247StaffDoor('chiliad_247_staff',    'Mt Chiliad 24/7 Staff Door', 1733.22,    6419.18,  35.04, 154.6),
}

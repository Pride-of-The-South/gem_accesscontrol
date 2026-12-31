-- =============================================================================
-- gem_accesscontrol :: Building Security & Floorplan Registry
-- =============================================================================
-- Data-driven building definitions for the Building Management NUI.
-- Starts with Mission Row Police Department (MRPD) and is structured so future
-- MLOs or player-owned properties (after purchasing a security system) can be
-- added either here or dynamically at runtime via `RegisterBuilding(def)`.
-- =============================================================================

Config.Buildings = Config.Buildings or {}

Config.Buildings.mrpd = {
    id              = 'mrpd',
    name            = 'Mission Row PD',
    subtitle        = 'Station & Secure Car Park Security System',
    ownerType       = 'job',       -- 'job' | 'property' (for future player-owned safehouses)
    permissionGated = false,       -- Permission gate ready; open to everyone until roles are wired
    allowedJobs     = { 'police', 'lspd', 'bcso', 'sasp' },
    allowedChars    = {},

    -- Temporary Lobby Alarm Panel (mounted flush on East wall of MRPD Lobby beside Test Lab)
    panel = {
        label        = 'Open Building Security Panel',
        model        = `v_res_tre_alarmbox`,
        fallback     = `prop_ld_keypad_01b`,
        coords       = vector3(428.14, -1105.60, 30.35),
        heading      = 270.0, -- Local -Y front face points West (-X) cleanly into the Lobby
        viewDist     = 4.2,
        interactDist = 1.9,
        spawnDist    = 45.0,
        despawnDist  = 60.0,
    },

    -- Zones for quick filter tabs in the Building Security UI
    zones = {
        { id = 'all',     label = 'All Access' },
        { id = 'station', label = 'Station & Ops' },
        { id = 'custody', label = 'Custody & Cells' },
        { id = 'goods',   label = 'Goods & Dock' },
        { id = 'armoury', label = 'Armoury' },
        { id = 'garage',  label = 'Car Park & Gates' },
    },

    -- Exact millimeter-accurate CAD bounds derived from mrpd_station.ytyp & mrpd_station_ext.ytyp
    -- World X runs West -> East (left -> right); World Y runs South -> North (bottom -> top)
    floorplan = {
        bounds = { minX = 413.5, maxX = 491.5, minY = -1122.0, maxY = -1066.5 },
        northLabel = 'N',

        -- Architectural room polygons / rectangles (exact world X/Y extents)
        rooms = {
            -- Exterior Secure Compound & Loading Yard (drawn first as base layer)
            { id = 'ext_carpark', label = 'SECURE CAR PARK', sub = 'Patrol Compound', x0 = 455.34, y0 = -1114.81, x1 = 489.45, y1 = -1078.17, kind = 'exterior', zone = 'garage' },
            { id = 'ext_load',    label = 'LOADING YARD',    sub = 'North Service Bay', x0 = 441.60, y0 = -1077.56, x1 = 458.10, y1 = -1068.20, kind = 'exterior', zone = 'goods' },
            { id = 'hut_north',   label = 'N. GUARD HUT',    x0 = 468.91, y0 = -1077.90, x1 = 475.20, y1 = -1073.03, kind = 'guard', zone = 'garage' },
            { id = 'hut_south',   label = 'S. GUARD HUT',    x0 = 468.91, y0 = -1120.22, x1 = 475.20, y1 = -1115.05, kind = 'guard', zone = 'garage' },

            -- Station Interior Shell Rooms
            { id = 'lobby',       label = 'FRONT LOBBY',     sub = 'Public Reception', x0 = 415.94, y0 = -1113.85, x1 = 428.28, y1 = -1094.43, kind = 'public', zone = 'station' },
            { id = 'ops',         label = 'OPERATIONS FLOOR', x0 = 428.28, y0 = -1102.10, x1 = 449.88, y1 = -1085.60, kind = 'ops', zone = 'station' },
            { id = 'dispatch',    label = 'DISPATCH',        x0 = 434.20, y0 = -1097.40, x1 = 438.70, y1 = -1093.60, kind = 'subroom', zone = 'station' },
            { id = 'intel',       label = 'INTEL',           x0 = 432.60, y0 = -1093.20, x1 = 438.70, y1 = -1089.20, kind = 'subroom', zone = 'station' },
            { id = 'office',      label = 'OFFICE',          x0 = 428.28, y0 = -1093.20, x1 = 432.60, y1 = -1089.20, kind = 'subroom', zone = 'station' },
            { id = 'lunch',       label = 'LUNCH / BREAK',   x0 = 438.78, y0 = -1093.55, x1 = 445.60, y1 = -1085.67, kind = 'staff', zone = 'station' },
            { id = 'muster',      label = 'MUSTER',          x0 = 445.60, y0 = -1093.63, x1 = 449.80, y1 = -1085.67, kind = 'staff', zone = 'station' },
            { id = 'lockers',     label = 'LOCKERS',         x0 = 443.85, y0 = -1099.28, x1 = 449.80, y1 = -1093.63, kind = 'staff', zone = 'station' },

            -- Goods & Loading Wing (North)
            { id = 'goods',       label = 'GOODS STORE',     x0 = 415.94, y0 = -1085.52, x1 = 429.28, y1 = -1079.30, kind = 'goods', zone = 'goods' },
            { id = 'airlock',     label = 'AIRLOCK',         x0 = 429.28, y0 = -1085.52, x1 = 434.68, y1 = -1081.98, kind = 'secure', zone = 'goods' },
            { id = 'clerk',       label = 'CLERK',           x0 = 429.35, y0 = -1082.00, x1 = 434.68, y1 = -1077.30, kind = 'goods', zone = 'goods' },
            { id = 'warehouse',   label = 'RECEIVING BAY',   x0 = 434.68, y0 = -1085.60, x1 = 449.88, y1 = -1077.30, kind = 'goods', zone = 'goods' },
            { id = 'dock',        label = 'LOADING DOCK',    x0 = 449.88, y0 = -1089.60, x1 = 455.05, y1 = -1077.58, kind = 'goods', zone = 'goods' },

            -- East Secure Wing (Armoury & Car Park Link)
            { id = 'armoury',     label = 'ARMOURY',         x0 = 449.95, y0 = -1096.66, x1 = 455.05, y1 = -1089.75, kind = 'armoury', zone = 'armoury' },
            { id = 'link',        label = 'CAR PARK LINK',   x0 = 449.88, y0 = -1104.90, x1 = 455.22, y1 = -1096.66, kind = 'staff', zone = 'garage' },

            -- South Custody, Interviews & Cells Wing
            { id = 'int1',        label = 'INT 1',           x0 = 428.35, y0 = -1107.53, x1 = 432.63, y1 = -1102.10, kind = 'custody', zone = 'custody' },
            { id = 'int2',        label = 'INT 2',           x0 = 432.78, y0 = -1107.53, x1 = 437.13, y1 = -1102.10, kind = 'custody', zone = 'custody' },
            { id = 'proc',        label = 'PROCESSING',      x0 = 437.28, y0 = -1107.60, x1 = 449.80, y1 = -1102.10, kind = 'custody', zone = 'custody' },
            { id = 'custody',     label = 'CUSTODY CORRIDOR', x0 = 428.35, y0 = -1109.80, x1 = 449.80, y1 = -1107.60, kind = 'corridor', zone = 'custody' },
            { id = 'evidence',    label = 'EVIDENCE',        x0 = 428.35, y0 = -1115.90, x1 = 433.13, y1 = -1109.80, kind = 'secure', zone = 'custody' },
            { id = 'cell1',       label = 'CELL 1',          x0 = 433.28, y0 = -1113.90, x1 = 438.73, y1 = -1109.80, kind = 'cell', zone = 'custody' },
            { id = 'cell2',       label = 'CELL 2',          x0 = 438.88, y0 = -1113.90, x1 = 444.28, y1 = -1109.80, kind = 'cell', zone = 'custody' },
            { id = 'cell3',       label = 'CELL 3',          x0 = 444.43, y0 = -1113.90, x1 = 449.80, y1 = -1109.80, kind = 'cell', zone = 'custody' },
        },

        -- Decorative architectural cues (parking bay stripes & drive lanes in Car Park)
        parkingBays = {
            -- East row of patrol cruiser bays inside compound
            { x0 = 483.8, y0 = -1085.5, x1 = 488.8, y1 = -1082.5 },
            { x0 = 483.8, y0 = -1089.2, x1 = 488.8, y1 = -1086.2 },
            { x0 = 483.8, y0 = -1092.9, x1 = 488.8, y1 = -1089.9 },
            { x0 = 483.8, y0 = -1096.6, x1 = 488.8, y1 = -1093.6 },
            { x0 = 483.8, y0 = -1100.3, x1 = 488.8, y1 = -1097.3 },
            { x0 = 483.8, y0 = -1104.0, x1 = 488.8, y1 = -1101.0 },
            { x0 = 483.8, y0 = -1107.7, x1 = 488.8, y1 = -1104.7 },
            { x0 = 483.8, y0 = -1111.4, x1 = 488.8, y1 = -1108.4 },
            -- West row beside station exterior wall
            { x0 = 456.4, y0 = -1088.5, x1 = 461.0, y1 = -1085.5 },
            { x0 = 456.4, y0 = -1092.2, x1 = 461.0, y1 = -1089.2 },
            { x0 = 456.4, y0 = -1095.9, x1 = 461.0, y1 = -1092.9 },
            { x0 = 456.4, y0 = -1099.6, x1 = 461.0, y1 = -1096.6 },
        },

        -- Marker showing where the Alarm Panel itself is installed (Lobby East wall)
        panelMarker = { x = 428.22, y = -1105.60, label = 'SECURITY PANEL' },
    },

    -- All controllable access points mapped onto the floor plan (21 doors + 4 car park gates)
    accessPoints = {
        -- Station & Operations
        { id = 'mrpd_station_lobby',            kind = 'door', label = 'Lobby Security Door',    zone = 'station', x = 428.275, y = -1101.350, orientation = 'v' },
        { id = 'mrpd_station_front_desk',       kind = 'door', label = 'Front Desk Door',        zone = 'station', x = 428.275, y = -1097.200, orientation = 'v' },
        { id = 'mrpd_station_dispatch',         kind = 'door', label = 'Dispatch Room',          zone = 'station', x = 438.700, y = -1095.600, orientation = 'v' },
        { id = 'mrpd_station_intel',            kind = 'door', label = 'Intel Office',           zone = 'station', x = 434.600, y = -1089.200, orientation = 'h' },
        { id = 'mrpd_station_car_park_corridor',kind = 'door', label = 'Car Park Corridor',      zone = 'station', x = 449.875, y = -1101.350, orientation = 'v' },

        -- Custody & Holding Cells
        { id = 'mrpd_station_processing',       kind = 'door', label = 'Processing Entry',       zone = 'custody', x = 442.900, y = -1102.100, orientation = 'h' },
        { id = 'mrpd_station_custody',          kind = 'door', label = 'Custody Block Door',     zone = 'custody', x = 442.900, y = -1107.600, orientation = 'h' },
        { id = 'mrpd_station_evidence',         kind = 'door', label = 'Evidence Locker',        zone = 'custody', x = 430.100, y = -1109.800, orientation = 'h' },
        { id = 'mrpd_station_cell_1',           kind = 'door', label = 'Holding Cell 1',         zone = 'custody', x = 435.350, y = -1109.800, orientation = 'h' },
        { id = 'mrpd_station_cell_2',           kind = 'door', label = 'Holding Cell 2',         zone = 'custody', x = 440.920, y = -1109.800, orientation = 'h' },
        { id = 'mrpd_station_cell_3',           kind = 'door', label = 'Holding Cell 3',         zone = 'custody', x = 446.460, y = -1109.800, orientation = 'h' },

        -- Armoury
        { id = 'mrpd_station_armoury',          kind = 'door', label = 'Armoury Vault Door',     zone = 'armoury', x = 454.880, y = -1096.300, orientation = 'h' },

        -- Goods, Airlock & Loading Dock
        { id = 'mrpd_station_staff_entrance',   kind = 'door', label = 'Goods Street Entrance',  zone = 'goods',   x = 417.180, y = -1083.805, orientation = 'v', double = true },
        { id = 'mrpd_station_goods_store',      kind = 'door', label = 'Goods Store (Airlock)',  zone = 'goods',   x = 429.275, y = -1083.800, orientation = 'v', double = true, airlock = true },
        { id = 'mrpd_station_goods_airlock',    kind = 'door', label = 'Goods Airlock Inner',    zone = 'goods',   x = 434.675, y = -1083.800, orientation = 'v', double = true, airlock = true },
        { id = 'mrpd_station_goods_to_station', kind = 'door', label = 'Goods to Station',       zone = 'goods',   x = 437.200, y = -1085.595, orientation = 'h' },
        { id = 'mrpd_station_loading_dock',     kind = 'door', label = 'Loading Dock Doors',     zone = 'goods',   x = 449.875, y = -1083.900, orientation = 'v', double = true },

        -- Car Park Perimeter, Guard Huts & Vehicle Gates
        { id = 'mrpd_station_car_park',         kind = 'door', label = 'Car Park Exit Door',     zone = 'garage',  x = 455.190, y = -1104.420, orientation = 'v' },
        { id = 'mrpd_station_north_guard_hut',  kind = 'door', label = 'North Guard Hut',        zone = 'garage',  x = 471.405, y = -1077.730, orientation = 'h' },
        { id = 'mrpd_station_south_guard_hut',  kind = 'door', label = 'South Guard Hut',        zone = 'garage',  x = 471.405, y = -1115.250, orientation = 'h' },
        { id = 'mrpd_station_alley_gate',       kind = 'door', label = 'South Alley Gate',       zone = 'garage',  x = 450.860, y = -1115.650, orientation = 'h' },

        -- Automated Car Park Vehicle Gates (linked to gem_mrpd_station)
        { id = 'mrpd_gate_nw', gateId = 'nw', gateResource = 'gem_mrpd_station', kind = 'gate', label = 'NW Vehicle Gate', zone = 'garage', x = 464.795, y = -1078.300, orientation = 'h', span = 6.3 },
        { id = 'mrpd_gate_ne', gateId = 'ne', gateResource = 'gem_mrpd_station', kind = 'gate', label = 'NE Vehicle Gate', zone = 'garage', x = 479.315, y = -1078.300, orientation = 'h', span = 6.3 },
        { id = 'mrpd_gate_sw', gateId = 'sw', gateResource = 'gem_mrpd_station', kind = 'gate', label = 'SW Vehicle Gate', zone = 'garage', x = 464.795, y = -1114.550, orientation = 'h', span = 6.3 },
        { id = 'mrpd_gate_se', gateId = 'se', gateResource = 'gem_mrpd_station', kind = 'gate', label = 'SE Vehicle Gate', zone = 'garage', x = 479.315, y = -1114.550, orientation = 'h', span = 6.3 },
    },
}

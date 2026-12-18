-- Completionist settings. Key names are UE4SS Key names (F1, F2, HOME, ...).
-- Defaults avoid F3-F10 (All-in-One Compass) and Insert (Seeker's Sight).
return {
    MenuKey = "F1",              -- open / close the Completionist screen
    FlyKey = "F2",               -- free-fly (noclip) on / off
    RevealKey = "HOME",          -- reveal missing items around you (circles through walls)

    PauseMenuButton = true,      -- add a button to the game's pause menu
    PauseMenuButtonAfterChallenges = true, -- false = append it at the end of the list
    ButtonLabel = "Completionist",

    -- Teleport
    TeleportHeight = 120,        -- arrive this many units above the item, then drop down
    WallFrontDistance = 150,     -- hidden walls: arrive this far in front of the side that opens
    AutoLand = true,             -- hover until the item's area has loaded and there is floor below, then land
    GameLoadsAreas = true,       -- load the item's surroundings like the game's fast travel to the nearest save point
    SameAreaMeters = 40,         -- closer than this (and already loaded): don't touch the game's level loading
    GameLoadWaitSeconds = 8,     -- how long the game gets to show the item's area before we load just the item's level
                                 -- (in tests it showed every area within 3-4 s; you land as soon as it is there)
    ForceLoadAfterSeconds = 2,   -- ...and how long without the game's level loading (Dekanima, or it failed)
    LandTimeoutSeconds = 20,
    ProtectSeconds = 6,          -- no damage while you hover or free-fly, and this long after you land
                                 -- (enemies spawn as the area loads around you); 0 = off
    FirstTeleportTip = true,     -- on the first teleport of a session: how to get out if you land in a closed room

    -- Free-fly (GMod-style noclip: no momentum, move where you look)
    -- WASD + mouse, Space up, Left Alt down (Ctrl is the game's dash), Left Shift fast
    FlySpeed = 2500,             -- units per second (100 units = 1 m)
    FlyFastMultiplier = 3,       -- while holding Left Shift

    -- Reveal (the items' own icons over missing collectibles in the loaded area)
    RevealAtStart = false,
    RevealRadiusMeters = 80,
    RevealMax = 40,              -- most icons on screen at once
    RevealIconMin = 34,          -- icon size far away / up close (HUD units, 1080p reference)
    RevealIconMax = 72,

    -- Tracked item marker
    MarkerIconSize = 56,         -- HUD units


    -- Fallback for reading progress when the live read fails: path to World0.sav.
    -- install.ps1 writes the detected path to local_config.lua.
    SaveFile = "",
}

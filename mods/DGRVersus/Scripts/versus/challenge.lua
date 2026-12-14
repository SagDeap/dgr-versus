-- Challenge: start and leave the game's endless mode ("Challenge" in code) from the mod.
-- Loading this file has no side effects; it returns the module table.
--
-- Starting does what the title screen's WB_Title_C:StartChallengeNewGame does after its unlock check, minus the
-- door movie and its AsyncSaveData call: StartChallengeFromTitle, then the main game map with
-- GetChallengeStartMapOptions. So it also works while endless mode is still locked (ending 10 not reached).
-- StartChallengeFromTitle writes ChallengeData.sav and GameData.sav natively, so StartNew refuses to run
-- unless DGRNet is blocking saves.
-- Leaving opens the Boot map; the boot logos are skipped once they have played this session.

local Challenge = {}

local BOOT_MAP = "/Game/Bacchus/Maps/Boot"
local MAIN_GAME_MAP = "/Game/Bacchus/Maps/Sandbox/MainGame/LV_Sandbox_MainGame"

local function Valid(o) return o ~= nil and o:IsValid() end

local function Progress()
    local p = FindFirstOf("BCS_PlayerProgressSubsystem")
    return Valid(p) and p or nil
end

local function OpenLevel(map, options)
    local pc = FindFirstOf("PlayerController")
    if not Valid(pc) then return false end
    StaticFindObject("/Script/Engine.Default__GameplayStatics"):OpenLevel(pc, FName(map), true, options)
    return true
end

local function Title()
    local t = FindFirstOf("WB_Title_C")
    return Valid(t) and t or nil
end

function Challenge.AtTitle()
    local t = Title()
    return t ~= nil and t:IsInViewport()
end

function Challenge.InMainGame()
    return Valid(FindFirstOf("BP_GameMode_MainGame_C"))
end

function Challenge.InMode()
    local p = Progress()
    return p ~= nil and p:IsInChallengeMode()
end

function Challenge.StartNew()
    if not (DGRNet and DGRNet.SavesBlocked()) then
        error("Challenge.StartNew: block saves first (DGRNet.BlockSaves(true)), it writes save files")
    end
    -- BlockSaves only sets a flag: without both of DGRNet's save layers the run would still be written to disk
    if not DGRNet.SaveGuardReady() then
        print("[DGRVersus] DGRNet's save guard did not install (see its errors above); no run is started\n")
        return false
    end
    local p = Progress()
    if not Challenge.AtTitle() or p == nil then return false end
    p:StartChallengeFromTitle()
    return OpenLevel(MAIN_GAME_MAP, p:GetChallengeStartMapOptions():ToString())
end

function Challenge.ToTitle()
    return OpenLevel(BOOT_MAP, "")
end

return Challenge

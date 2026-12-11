-- Challenge: start and leave the game's endless mode ("Challenge" in code) from the mod.
-- Loading this file has no side effects; it returns the module table.
--
-- Starting goes through the title screen's own BP function WB_Title_C:StartChallengeNewGame, the
-- same thing the endless-mode button does (it calls StartChallengeFromTitle + AsyncSaveData).
-- Leaving opens the Boot map; the boot logos are skipped once they have played this session.

local Challenge = {}

local BOOT_MAP = "/Game/Bacchus/Maps/Boot"

local function Valid(o) return o ~= nil and o:IsValid() end

local function Progress()
    local p = FindFirstOf("BCS_PlayerProgressSubsystem")
    return Valid(p) and p or nil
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
    if not Challenge.AtTitle() then return false end
    Title():StartChallengeNewGame()
    return true
end

function Challenge.ToTitle()
    local pc = FindFirstOf("PlayerController")
    if not Valid(pc) then return false end
    StaticFindObject("/Script/Engine.Default__GameplayStatics"):OpenLevel(pc, FName(BOOT_MAP), true, "")
    return true
end

return Challenge

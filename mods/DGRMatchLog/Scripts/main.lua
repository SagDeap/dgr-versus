-- DGRMatchLog: records how a match unfolds (state abilities, glass picks, alcohol) to logs\match.log.
-- Polls the match state for changes and also tries reflection hooks on the key UFunctions.

if DGR_MATCHLOG_LOADED then return end
DGR_MATCHLOG_LOADED = true

-- this project's folder: tools/deploy_mods.ps1 writes it into Scripts\project_path.lua next to this file
local LOG_PATH = require("project_path") .. [[logs\match.log]]

local function Log(msg)
    local line = string.format("%s %s", os.date("%H:%M:%S"), msg)
    print("[DGRMatchLog] " .. line .. "\n")
    local f = io.open(LOG_PATH, "ab")
    if f then f:write(line .. "\n"); f:close() end
end

local function Valid(o) return o ~= nil and o:IsValid() end
local function Name(o) return Valid(o) and o:GetFName():ToString() or "-" end
local function ClassName(o) return Valid(o) and o:GetClass():GetFName():ToString() or "-" end

local function Who(drinker, sub)
    if not Valid(drinker) then return "-" end
    if Valid(sub.Player) and drinker:GetAddress() == sub.Player:GetAddress() then return "P" end
    if Valid(sub.Bartender) and drinker:GetAddress() == sub.Bartender:GetAddress() then return "B" end
    return Name(drinker)
end

local function DrinkerLine(tag, d)
    if not Valid(d) then return tag .. "=?" end
    local s = d.DrinkerStatus
    if not Valid(s) then return tag .. "=?" end
    return string.format("%s alc=%d/%d%s", tag, s.AlcoholCurrent, s.AlcoholMax, s.bBusted and " BUSTED" or "")
end

local function Snapshot()
    local sub = FindFirstOf("BCS_MainGameSubsystem")
    if not Valid(sub) then return nil end
    local parts = {
        string.format("phase=%d turn=%d deck=%d hand=%d", sub.CurrentPhase, sub.CurrentTurn, #sub.DrinkDeck, #sub.PlayerDrinkHand),
        DrinkerLine("P", sub.Player),
        DrinkerLine("B", sub.Bartender),
    }
    local gph = sub.GlassPlacementHandler
    if Valid(gph) then
        local glasses = {}
        gph.GlassesOnBoard:ForEach(function(_, elem)
            local g = elem:get()
            if Valid(g) then
                local drink = g.DrinkData
                local dn = Valid(drink) and string.format("%s(%d)", drink.DrinkName:ToString(), drink.Alcohol) or "?"
                local known = (g.bIsKnownToPlayer and "p" or "") .. (g.bIsKnownToBartender and "b" or "")
                glasses[#glasses + 1] = string.format("%s[sel=%s known=%s]", dn, Who(g.SelectedBy, sub), known)
            end
        end)
        parts[#parts + 1] = "glasses: " .. table.concat(glasses, " ")
    end
    return table.concat(parts, " | ")
end

-- Game-thread loop only: this state also runs hook callbacks, and Lua must never run on two threads at once.
local last = nil
LoopInGameThreadWithDelay(250, function()
    local ok, snap = pcall(Snapshot)
    if not ok then snap = "snapshot error: " .. tostring(snap) end
    if snap and snap ~= last then
        last = snap
        Log("STATE " .. snap)
    end
    return false
end)

NotifyOnNewObject("/Script/Bacchus.BCS_MainGameStateAbility", function(obj)
    Log("ABILITY new " .. ClassName(obj))
end)

local hooks = {
    "/Script/Bacchus.BCS_Glass:Select",
    "/Script/Bacchus.BCS_BartenderSelectGlassAlgorithmDataAsset:SelectGlass",
    "/Script/Bacchus.BCS_MainGameStateAbility:TransitionToNextState",
    "/Script/Bacchus.BCS_DrinkerStatusComponent:Drink",
    "/Script/Bacchus.BCS_MainGameSubsystem:Start",
}
for _, fn in ipairs(hooks) do
    local ok, err = pcall(RegisterHook, fn, function(ctx)
        local self = ctx:get()
        Log(string.format("CALL %s on %s", fn:match("[^.]+$"), Name(self)))
    end)
    Log((ok and "hook ok   " or "hook FAIL ") .. fn .. (ok and "" or (" : " .. tostring(err))))
end

Log("match logger started")

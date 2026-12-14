-- Goddess: a person picks the goddess's glass (in PvP: the guest) instead of her AI, through the AI's own pick.
-- Loading this file has no side effects; it returns the module table. Game thread only.
--
--   Install()          watch the goddess's glass picks (again: no-op); works from the title screen or in a bout
--   Uninstall()
--   QueueGlass(slot)   her next pick is glass 1/2/3 = left/center/right from the player's seat (the pick she is
--                      about to make, if her turn has begun and she has not picked yet)
--   LastResult()       how her last queued pick went: "queued" (not yet), "steered" (she took the queued glass),
--                      "taken" (it was not free, so her AI chose), "missed" (she took another one);
--                      "ai" until something is queued
--
-- How (docs/findings/phase0.md, "Steering the goddess's glass"): her turn's ability GA_Fam_SelectGlass waits 0.5 s, then
-- adds every glass on the board without a SelectedBy to its Target Glasses, takes Array_Random of them and calls its
-- Select(Glass). When the ability activates, the other free glasses get a stand-in owner (the player), so the queued
-- glass is her only candidate; right after her Select the stand-ins are cleared. She picks it herself, on her own
-- timing, with her own hand and the glass's own look. Array_Random is never hooked: a UE4SS hook breaks its output.
-- In PvP her turn is held while a person decides, and the ability has activated by then: a glass queued while it
-- is active and has not picked gets its stand-ins at once (the 0.5 s wait does not run while the game is paused).

local Goddess = {}

local FAM = "/Game/Bacchus/Gameplay/Character/Fam/Ability/GA_Fam_SelectGlass.GA_Fam_SelectGlass_C"
local SLOTS = { "GetGlassLeft", "GetGlassCenter", "GetGlassRight" }

local state = { installed = false, hooks = {}, notify = false, queued = nil, target = nil, standIns = {}, last = "ai",
    ability = nil } -- ability: her running GA_Fam_SelectGlass until it picks

local function Valid(o) return o ~= nil and o:IsValid() end

local function Same(a, b) return Valid(a) and Valid(b) and a:GetAddress() == b:GetAddress() end

local function Main()
    local m = FindFirstOf("BCS_MainGameSubsystem")
    return Valid(m) and m or nil
end

local function ClearStandIns()
    for _, s in ipairs(state.standIns) do
        if Valid(s.glass) then s.glass.SelectedBy = s.owner end
    end
    state.standIns = {}
end

-- Leave the glass in that slot as her only free one.
local function Steer(slot)
    local m = Main()
    if m == nil or not Valid(m.GlassPlacementHandler) or not Valid(m.Player) then
        state.last = "taken"
        return
    end
    local handler = m.GlassPlacementHandler
    local target = handler[SLOTS[slot]](handler)
    if not Valid(target) or Valid(target.SelectedBy) then
        state.last = "taken"
        return
    end
    ClearStandIns()
    handler.GlassesOnBoard:ForEach(function(_, e)
        local glass = e:get()
        if Valid(glass) and not Same(glass, target) and not Valid(glass.SelectedBy) then
            -- the null owner read here is written back as is
            state.standIns[#state.standIns + 1] = { glass = glass, owner = glass.SelectedBy }
            glass.SelectedBy = m.Player
        end
    end)
    state.target = target
end

-- Her ability started: steer it to the queued glass, if one is queued yet.
local function OnActivate(ability)
    if not state.installed then return end
    state.ability = ability:get()
    if state.queued == nil then return end
    local slot = state.queued
    state.queued = nil
    Steer(slot)
end

-- Her Select(Glass) has run (Blueprint hooks fire after the body).
local function OnSelect()
    if not state.installed then return end
    state.ability = nil
    if state.target == nil then return end
    ClearStandIns()
    local m = Main()
    state.last = (m ~= nil and Valid(state.target) and Same(state.target.SelectedBy, m.Bartender)) and "steered" or "missed"
    state.target = nil
end

local function Hook()
    if #state.hooks > 0 then return true end
    for _, h in ipairs({ { FAM .. ":K2_ActivateAbility", OnActivate }, { FAM .. ":Select", OnSelect } }) do
        local ok, pre, post = pcall(RegisterHook, h[1], h[2])
        if not ok then
            for _, done in ipairs(state.hooks) do pcall(UnregisterHook, done[1], done[2], done[3]) end
            state.hooks = {}
            return false
        end
        state.hooks[#state.hooks + 1] = { h[1], pre, post }
    end
    return true
end

function Goddess.Install()
    if state.installed then return end
    state.installed = true
    -- the ability's Blueprint class loads with the bout; until then, hook it when its first instance appears
    if not Hook() and not state.notify then
        state.notify = true -- NotifyOnNewObject cannot be removed; it only hooks while installed
        NotifyOnNewObject(FAM, function()
            if state.installed then Hook() end
        end)
    end
end

function Goddess.Uninstall()
    ClearStandIns()
    for _, h in ipairs(state.hooks) do pcall(UnregisterHook, h[1], h[2], h[3]) end
    state.hooks, state.installed, state.queued, state.target, state.last, state.ability = {}, false, nil, nil, "ai", nil
end

function Goddess.QueueGlass(slot)
    state.last = "queued"
    if state.installed and Valid(state.ability) and state.ability.bIsActive and state.target == nil then
        Steer(slot)
    else
        state.queued = slot
    end
end

function Goddess.LastResult()
    return state.last
end

return Goddess

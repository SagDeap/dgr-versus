-- Record: what the human does, as action strings (the host sends them to the guest, which repeats them with Replay).
-- Loading this file has no side effects; it returns the module table. Game thread only.
--
--   Install()     start recording (hooks the functions the human's clicks end in)
--   Uninstall()   stop and forget
--   Take()        the actions since the last Take, in order:
--                 "drinks play" | "drinks reroll" | "trick <SkillItemID>" | "target <slot>" | "cancel" |
--                 "skip" | "glass <slot>" | "rule accept" | "rule change" | "discard <SkillItemID>" |
--                 "undiscard <SkillItemID>" | "confirm"
--
-- Each action is recorded where the game acts on it, not where a button is pressed: a press the game ignores (too
-- early, during an animation) must not reach the guest, or its replay would wait forever for a second chance. So:
-- the bottle state's Accept / Reroll, the rule state's Accept and PayFamRuleChangeCost, the trick state's
-- OnSelected_Card (it runs only for a trick the game accepts), OnTrickUseCanceled (the trick taken back with
-- "Назад") and its end ("skip": no more tricks this turn, also when the hand had none to offer), BCS_Glass:Select by the player (a trick's target in SelectTrickCard, the turn's
-- glass in SelectGlassPlayer; the slot is read in the pre-callback, before the glass leaves the board; a trick's
-- glass takes a click about 130 ms before its "Назад" shows, so any glass the player selects after a trick and before
-- its target, "cancel" or "skip" is that trick's target) and the
-- hand's discard toggle and accepted confirm. Blueprint classes load on first use, so a hook that cannot be set yet
-- is set when the class's first object appears. Calls made by Actions count too.

local Actions = require("versus.actions")

local Record = {}

local STATES = "/Game/Bacchus/Gameplay/MainGame/State/"
local BOTTLE_STATE = STATES .. "GA_MainGameState_PlayDrinkToBoard.GA_MainGameState_PlayDrinkToBoard_C"
local RULE_STATE = STATES .. "GA_MainGameState_SuggestChangeRules.GA_MainGameState_SuggestChangeRules_C"
local TRICK_STATE = STATES .. "GA_MainGameState_SelectTrickCard.GA_MainGameState_SelectTrickCard_C"
local GLASS_GETTERS = { "GetGlassLeft", "GetGlassCenter", "GetGlassRight" }

local installed = false
local hooks = {}       -- path -> { pre id, post id }
local waiting = {}     -- class path -> true once NotifyOnNewObject watches it (cannot be undone in UE4SS)
local actions = {}
local targetDue = false -- a trick was played and has not had its target, been taken back or ended yet

local function Valid(o) return o ~= nil and o:IsValid() end

local function Add(action) actions[#actions + 1] = action end

local function Main()
    local m = FindFirstOf("BCS_MainGameSubsystem")
    return Valid(m) and m or nil
end

local function Slot(glass)
    local m = Main()
    if m == nil or not Valid(m.GlassPlacementHandler) then return nil end
    for slot, getter in ipairs(GLASS_GETTERS) do
        local g = m.GlassPlacementHandler[getter](m.GlassPlacementHandler)
        if Valid(g) and g:GetAddress() == glass:GetAddress() then return slot end
    end
    return nil
end

local function OnGlassSelect(self, selector)
    if not installed then return end
    local m = Main()
    local who = selector:get()
    if m == nil or not Valid(who) or not Valid(m.Player) or who:GetAddress() ~= m.Player:GetAddress() then return end
    local state = Actions.State()
    local slot = Slot(self:get())
    if slot == nil then return end
    if state == "SelectTrickCard" and (targetDue or Actions.TrickTargetPending()) then
        targetDue = false
        Add("target " .. slot)
    elseif state == "SelectGlassPlayer" then
        Add("glass " .. slot)
    end
end

-- The discard toggle is native: a lone callback runs before it, and the post-callback's parameters can no longer
-- be read. So the pre-callback notes the card's item and whether it was marked, the post-callback records a change.
local toggling = nil

local function BeforeDiscardToggle(self, card)
    local hand, item = self:get(), card:get().SkillData
    toggling = nil
    if Valid(item) and Valid(hand.DiscardSelection) then
        toggling = { hand = hand, item = item, marked = hand.DiscardSelection:IsSelected(item) }
    end
end

local function AfterDiscardToggle()
    local t = toggling
    toggling = nil
    if t == nil or not Valid(t.item) or not Valid(t.hand.DiscardSelection) then return end
    local marked = t.hand.DiscardSelection:IsSelected(t.item)
    if marked ~= t.marked then Add((marked and "discard " or "undiscard ") .. t.item.SkillItemID) end
end

-- path -> { class to wait for or nil, pre-callback or nil, post-callback }
local HOOKS = {
    [BOTTLE_STATE .. ":Accept"] = { BOTTLE_STATE, nil, function() Add("drinks play") end },
    [BOTTLE_STATE .. ":Reroll"] = { BOTTLE_STATE, nil, function() Add("drinks reroll") end },
    [RULE_STATE .. ":Accept"] = { RULE_STATE, nil, function() Add("rule accept") end },
    ["/Script/Bacchus.BCS_MainGameSubsystem:PayFamRuleChangeCost"] = { nil, nil, function() Add("rule change") end },
    [TRICK_STATE .. ":OnSelected_Card"] = { TRICK_STATE, nil, function(_, item)
        targetDue = true
        Add("trick " .. item:get().SkillItemID)
    end },
    [TRICK_STATE .. ":OnTrickUseCanceled"] = { TRICK_STATE, nil, function()
        targetDue = false
        Add("cancel")
    end },
    [TRICK_STATE .. ":K2_OnEndAbility"] = { TRICK_STATE, nil, function()
        targetDue = false
        Add("skip")
    end },
    ["/Script/Bacchus.BCS_Glass:Select"] = { nil, OnGlassSelect, function() end },
    ["/Script/Bacchus.BCS_HandCardsWidget:HandleDiscardCardSelected"] = { nil, BeforeDiscardToggle, AfterDiscardToggle },
    -- only a confirm the game takes: with too few cards marked it does nothing
    ["/Script/Bacchus.BCS_HandCardsWidget:ConfirmDiscard"] = { nil, function(self)
        local hand = self:get()
        if Valid(hand.DiscardSelection) and hand.DiscardSelection:CanConfirm() then Add("confirm") end
    end, function() end },
}

local function Hook(path)
    if hooks[path] then return true end
    local spec = HOOKS[path]
    local guarded = function(f)
        return function(...) if installed then f(...) end end
    end
    local ok, pre, post
    if spec[2] then
        ok, pre, post = pcall(RegisterHook, path, guarded(spec[2]), guarded(spec[3]))
    else
        ok, pre, post = pcall(RegisterHook, path, guarded(spec[3]))
    end
    if ok then hooks[path] = { pre, post } end
    return ok
end

function Record.Install()
    if installed then return end
    installed = true
    for path, spec in pairs(HOOKS) do
        if not Hook(path) and spec[1] and not waiting[spec[1]] then
            waiting[spec[1]] = true
            NotifyOnNewObject(spec[1], function()
                if not installed then return end
                for p, s in pairs(HOOKS) do
                    if s[1] == spec[1] then Hook(p) end
                end
            end)
        end
    end
end

function Record.Uninstall()
    installed = false
    for path, ids in pairs(hooks) do pcall(UnregisterHook, path, ids[1], ids[2]) end
    hooks, actions, targetDue = {}, {}, false
end

function Record.Take()
    local taken = actions
    actions = {}
    return taken
end

return Record

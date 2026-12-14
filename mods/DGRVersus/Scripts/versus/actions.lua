-- Actions: plays the human's side of a bout from code, through the functions the game's own input ends up in
-- (found by tracing a person's bout, see docs/findings/phase0.md, "Действия человека").
-- Loading this file has no side effects; it returns the module table. Game thread only.
--
--   State()               short name of the active GA_MainGameState_* ("SelectGlassPlayer", ...) or "none"
--   PlayDrinks()          PlayDrinkToBoard: play the drawn bottles (right hand, "Играть")
--   RerollDrinks()        PlayDrinkToBoard: swap them for coins (left hand, "Замена")
--   PlayTrick(id)         SelectTrickCard: press the hand card whose SkillItemID is id
--   SkipTrick()           SelectTrickCard: no (more) tricks this turn (right hand)
--   DiscardTrick(id)      DrawCard with a full hand: mark a hand card with that SkillItemID for discarding
--   UndiscardTrick(id)    DrawCard with a full hand: unmark a marked card with that SkillItemID
--   ConfirmDiscard()      DrawCard with a full hand: discard the marked cards once enough are marked
--   SelectGlass(slot)     pick glass 1/2/3 = left/center/right from the player's seat; also a trick's glass target
--   TrickTargetPending()  SelectTrickCard: a played trick waits for SelectGlass to give it its glass
--   CancelTrick()         SelectTrickCard: take that trick back instead ("Назад")
--   RuleAccept()          SuggestChangeRules: accept the goddess's rule (right hand)
--   RuleChange()          SuggestChangeRules: pay to refuse it (left hand)
--   Advance()             not a decision: fast-forwards dialogue scripts, confirms tutorials, skips trick movies
--   UsableTricks()        SkillItemIDs of hand cards the game lets the player use now
--   RuleOffered()         the goddess is offering a rule and waits for RuleAccept / RuleChange
--   DrinksOffered()       the drawn bottles wait for PlayDrinks / RerollDrinks
--   GlassPickable()       SelectGlassPlayer waits for SelectGlass (a tutorial script may still be talking first)
--   AutoStep(hold)        one step of the simplest policy (play, no tricks, first free glass, accept rules,
--                         discard the newest cards); only Advance() while the function `hold` returns true
--
-- Every action returns false when the game is not waiting for it, so callers can poll.

local Actions = {}

local CHOICE = "WB_Choise_C"
local CHOICE_RIGHT = "BndEvt__WB_Choise_NavButtonRight_K2Node_ComponentBoundEvent_6_OnPressedEvent__DelegateSignature"
local CHOICE_LEFT = "BndEvt__WB_Choise_NavButtonLeft_K2Node_ComponentBoundEvent_7_OnPressedEvent__DelegateSignature"
local HAND = "WB_MainGame_BeforeStart_V2_C"
local GLASS_GETTERS = { "GetGlassLeft", "GetGlassCenter", "GetGlassRight" }
local RETRY_SECONDS = 5
local TRICK_CANCEL = "WB_Common_TrickCancelButton_C"

local pressed = {} -- widget or state name -> os.time() of our last press, so polling callers press once

local function Valid(o) return o ~= nil and o:IsValid() end

local function Main()
    local m = FindFirstOf("BCS_MainGameSubsystem")
    return Valid(m) and m or nil
end

-- Object names end in a number from a counter that counts down, so the newest object has the smallest one.
local function Age(o)
    return tonumber(o:GetFName():ToString():match("_(%d+)$")) or 0
end

local function ActiveState()
    local newest
    for _, a in ipairs(FindAllOf("BCS_MainGameStateAbility") or {}) do
        if Valid(a) and a.bIsActive and (newest == nil or Age(a) < Age(newest)) then newest = a end
    end
    return newest
end

local function Shown(class)
    for _, w in ipairs(FindAllOf(class) or {}) do
        if Valid(w) and w:IsInViewport() then return w end
    end
    return nil
end

-- Presses at most once per key (a widget or a state instance), again only if the game ignored it for a while.
local function Once(key, press)
    local last = pressed[key]
    if last and os.time() - last < RETRY_SECONDS then return false end
    pressed[key] = os.time()
    press()
    return true
end

function Actions.State()
    local s = ActiveState()
    if s == nil then return "none" end
    local name = s:GetClass():GetFName():ToString():gsub("^GA_MainGameState_", ""):gsub("_C$", "")
    return name
end

local function PressChoice(state, fn)
    if Actions.State() ~= state then return false end
    local w = Shown(CHOICE)
    if w == nil then return false end
    return Once(w:GetFullName(), function() w[fn](w) end)
end

function Actions.PlayDrinks() return PressChoice("PlayDrinkToBoard", CHOICE_RIGHT) end
function Actions.RerollDrinks() return PressChoice("PlayDrinkToBoard", CHOICE_LEFT) end
function Actions.RuleAccept() return PressChoice("SuggestChangeRules", CHOICE_RIGHT) end
function Actions.RuleChange() return PressChoice("SuggestChangeRules", CHOICE_LEFT) end

local function Hand()
    if Actions.State() ~= "SelectTrickCard" then return nil end
    return Shown(HAND)
end

function Actions.SkipTrick()
    local hand = Hand()
    if hand == nil then return false end
    local skip = hand.WB_ChoiseHandItem_Right
    if not Valid(skip) then return false end
    -- CustomEvent is what the right hand's button press runs; calling the BndEvt without its argument does nothing
    return Once(ActiveState():GetFullName() .. "/skip", function() skip:CustomEvent() end)
end

-- The hand widget keeps a card layout per hand size, so many card widgets look visible; the one showing a hand
-- item is the one whose SkillData is that very item instance.
local function CardFor(item)
    local fallback
    for _, card in ipairs(FindAllOf("WB_MainGame_SkillCard_C") or {}) do
        if Valid(card) and Valid(card.SkillData) and card.SkillData:GetAddress() == item:GetAddress() then
            if card:IsVisible() then return card end
            fallback = fallback or card
        end
    end
    return fallback
end

local function HandItems()
    local items = {}
    local result = FindFirstOf("BCS_PlayerProgressSubsystem"):GetCurrentSkillItems()
    -- an array return value comes back as a Lua table of RemoteUnrealParam
    if type(result) == "table" then
        for _, param in ipairs(result) do items[#items + 1] = param:get() end
    end
    return items
end

-- The card's own CanSelect stays true for a trick the game refuses (EBCS_TrickUseDenyReason, e.g. RequiredAlcohol),
-- and then the press is silently ignored; the game's check is MainGameSubsystem:CanUseTrick.
local function Usable(item)
    local m = Main()
    if m == nil or not m:CanUseTrick(item, {}) then return nil end
    local card = CardFor(item)
    return card and card.CanSelect and card or nil
end

function Actions.PlayTrick(skillItemId)
    if Hand() == nil then return false end
    for _, item in ipairs(HandItems()) do
        if Valid(item) and item.SkillItemID == skillItemId then
            local card = Usable(item)
            if card then
                return Once(card:GetFullName(), function() card:Pressed() end)
            end
        end
    end
    return false
end

-- DrawCard with a full hand: the hand widget waits for cards to discard ("Превышен лимит руки").
local function DiscardHand()
    if Actions.State() ~= "DrawCard" then return nil end
    local hand = Shown(HAND)
    if hand == nil or not hand.bDiscardMode or not Valid(hand.DiscardSelection) then return nil end
    if hand.DiscardSelection:GetRequiredCount() <= 0 then return nil end
    return hand
end

-- What a click on a card does in discard mode: toggles it in the selection and redraws the hand. `marked` picks a
-- card with that SkillItemID that is (true) or is not (false) marked yet.
local function ToggleDiscard(skillItemId, marked)
    local hand = DiscardHand()
    if hand == nil then return false end
    local selection = hand.DiscardSelection
    local card
    selection.AvailableItems:ForEach(function(_, e)
        local item = e:get()
        if card == nil and Valid(item) and item.SkillItemID == skillItemId and selection:IsSelected(item) == marked then
            card = CardFor(item)
        end
    end)
    if card == nil then return false end
    hand:HandleDiscardCardSelected(card)
    return true
end

function Actions.DiscardTrick(skillItemId) return ToggleDiscard(skillItemId, false) end
function Actions.UndiscardTrick(skillItemId) return ToggleDiscard(skillItemId, true) end

function Actions.ConfirmDiscard()
    local hand = DiscardHand()
    if hand == nil or not hand.DiscardSelection:CanConfirm() then return false end
    return Once(ActiveState():GetFullName() .. "/discard", function() hand:ConfirmDiscard() end)
end

-- A Chobi script (the first turn's tutorial) can run while the glasses are already selectable: it talks, then its
-- WaitSelectGlass command waits for the pick. A pick made while it still talks is never seen by the script and the
-- turn hangs (handing the glass to the command later ends the script but not the turn), so picks wait for it.
local function ScriptTalking()
    local scripts = FindFirstOf("CBS_ScriptSubsystem")
    if not Valid(scripts) then return false end
    local talking = false
    scripts.RunningInstances:ForEach(function(_, e)
        local instance = e:get()
        if Valid(instance) then
            local command = instance.CurrentCommand
            if not (Valid(command) and command:GetClass():GetFName():ToString() == "BCS_ChobiCommand_WaitSelectGlass") then
                talking = true
            end
        end
    end)
    return talking
end

-- Glasses take a click (the turn's pick or a trick's target).
local function SelectionOpen()
    local selection = FindFirstOf("BCS_ActorSelectionSubsystem")
    return Valid(selection) and selection:IsSelectionEnabled() and not ScriptTalking()
end

function Actions.GlassPickable()
    return Actions.State() == "SelectGlassPlayer" and SelectionOpen()
end

-- A played trick waits for its glass: its "Назад" button shows. (Glasses can be selectable in SelectTrickCard before
-- any trick is pressed too, and a glass selected then is marked as the player's without counting for anything.)
function Actions.TrickTargetPending()
    local m = Main()
    if m == nil or Actions.State() ~= "SelectTrickCard" then return false end
    local cancel = m.TrickCancelButton
    return Valid(cancel) and cancel:IsVisible() and SelectionOpen()
end

function Actions.CancelTrick()
    if not Actions.TrickTargetPending() then return false end
    local cancel = Main().TrickCancelButton
    return Once(cancel:GetFullName(), function() cancel:HandleButtonClicked() end)
end

function Actions.SelectGlass(slot)
    local m = Main()
    local getter = GLASS_GETTERS[slot]
    if m == nil or getter == nil or not Valid(m.GlassPlacementHandler) then return false end
    if not SelectionOpen() then return false end
    if Actions.State() == "SelectTrickCard" and not Actions.TrickTargetPending() then return false end
    local glass = m.GlassPlacementHandler[getter](m.GlassPlacementHandler)
    if not Valid(glass) or Valid(glass.SelectedBy) then return false end
    -- Selection stays enabled while the pick animation plays, so one SelectGlassPlayer would take a second glass.
    -- (A rule that gives the player two glasses runs SelectGlassPlayer twice.)
    local state = ActiveState()
    if Actions.State() == "SelectGlassPlayer" then
        local key = state:GetFullName() .. "/glass"
        if pressed[key] then return false end
        pressed[key] = os.time()
    end
    -- The same call the game's click makes; the glass's OnSelected delegate then reaches the state's OnGlassSelected.
    glass:Select(m.Player)
    return true
end

function Actions.Advance()
    local done = 0
    local scripts = FindFirstOf("CBS_ScriptSubsystem")
    if Valid(scripts) then
        scripts.RunningInstances:ForEach(function(_, e)
            local instance = e:get()
            if not Valid(instance) then return end
            if not instance:IsFastForward() then
                instance:SetFastForward(true)
                done = done + 1
            end
            local command = instance.CurrentCommand
            if Valid(command) and command:GetClass():GetFName():ToString() == "BCS_ChobiCommand_ShowTutorial" then
                if Once(command:GetFullName(), function() command:HandleConfirmed() end) then done = done + 1 end
            end
        end)
    end
    for _, skip in ipairs(FindAllOf("BCS_SkipButton") or {}) do
        -- a played trick's "Назад" is a skip button too: clicking it would take the trick back
        if Valid(skip) and skip:IsVisible() and skip:GetClass():GetFName():ToString() ~= TRICK_CANCEL then
            if Once(skip:GetFullName(), function() skip:HandleButtonClicked() end) then done = done + 1 end
        end
    end
    return done
end

-- Hand items (SkillItemIDs) whose card can be pressed now, in hand order.
function Actions.UsableTricks()
    local ids = {}
    if Hand() == nil then return ids end
    for _, item in ipairs(HandItems()) do
        if Valid(item) and Usable(item) then ids[#ids + 1] = item.SkillItemID end
    end
    return ids
end

-- The goddess is offering a rule and waits for accept / change.
function Actions.RuleOffered()
    return Actions.State() == "SuggestChangeRules" and Shown(CHOICE) ~= nil
end

-- The drawn bottles wait for play / reroll.
function Actions.DrinksOffered()
    return Actions.State() == "PlayDrinkToBoard" and Shown(CHOICE) ~= nil
end

-- hold: optional function; while it returns true the step only Advance()s, so a caller can stop the policy at
-- a decision.
function Actions.AutoStep(hold)
    Actions.Advance()
    local s = Actions.State()
    if hold and hold() then return s end
    if s == "PlayDrinkToBoard" and Actions.PlayDrinks() then return "play drinks" end
    if s == "SelectTrickCard" and Actions.SkipTrick() then return "skip trick" end
    if s == "SelectGlassPlayer" then
        for slot = 1, #GLASS_GETTERS do
            if Actions.SelectGlass(slot) then return "glass " .. slot end
        end
    end
    if s == "SuggestChangeRules" and Actions.RuleAccept() then return "accept rule" end
    local hand = DiscardHand()
    if hand ~= nil then
        if Actions.ConfirmDiscard() then return "confirm discard" end
        local items = {}
        hand.DiscardSelection.AvailableItems:ForEach(function(_, e) items[#items + 1] = e:get() end)
        for i = #items, 1, -1 do
            if not hand.DiscardSelection:IsSelected(items[i]) and Actions.DiscardTrick(items[i].SkillItemID) then
                return "discard " .. items[i].SkillItemID
            end
        end
    end
    return s
end

return Actions

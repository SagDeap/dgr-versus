-- Shield: what the goddess's copy keeps from its player during a match (spec 3). Loading this file has no side
-- effects; it returns the module table. Game thread only.
--
--   Up()     a see-through button over the whole screen takes every click (her copy repeats the host's clicks by
--            itself, and she picks with J/K/L, which UE4SS reads), and the marks over the board's glasses ("?", or
--            the strength a human's trick revealed to him) are hidden. Call it often while it should be up: it puts
--            the button back after a level change and hides the marks of new glasses. -> true while the button is up
--   Down()   take the button off (the marks it hid stay hidden until their glasses go)
--   IsUp()   the button is in the viewport
--
-- How: a bare UserWidget built at runtime like the overlay's, its root a Button with a fully transparent background,
-- added over every other widget (the overlay's text shows through it). A Button handles the mouse press, so the
-- press reaches neither the widgets under it nor the game's viewport. Keys are not taken. The marks are each
-- glass's two planes above it (SM_DrinkPlane1 shows "?", SM_DrinkPlane0 what a trick revealed) and its trick flame
-- (PaperFlipbook_OpenToPlayer), hidden in game: the game switches their visibility, not that.

local Shield = {}

local Z_ORDER = 1001 -- over the overlay's text (1000), which shows through
local SLOTS = { "GetGlassLeft", "GetGlassCenter", "GetGlassRight" }
local MARKS = { "SM_DrinkPlane0", "SM_DrinkPlane1", "PaperFlipbook_OpenToPlayer" }

local widget = nil -- the UserWidget, while built

local function Valid(o) return o ~= nil and o:IsValid() end

local function Build()
    local pc = FindFirstOf("PlayerController")
    if not Valid(pc) then return nil end
    local gi = StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetGameInstance(pc)
    if not Valid(gi) then return nil end
    local w = StaticConstructObject(StaticFindObject("/Script/UMG.UserWidget"), gi)
    local tree = StaticConstructObject(StaticFindObject("/Script/UMG.WidgetTree"), w)
    w.WidgetTree = tree
    local button = StaticConstructObject(StaticFindObject("/Script/UMG.Button"), tree)
    button:SetBackgroundColor({ R = 0, G = 0, B = 0, A = 0 })
    tree.RootWidget = button
    w:SetOwningPlayer(pc)
    w:AddToViewport(Z_ORDER)
    return w
end

local function OnScreen()
    return Valid(widget) and widget:IsInViewport()
end

local function HideMarks()
    local m = FindFirstOf("BCS_MainGameSubsystem")
    if not Valid(m) or not Valid(m.GlassPlacementHandler) then return end
    for _, get in ipairs(SLOTS) do
        local glass = m.GlassPlacementHandler[get](m.GlassPlacementHandler)
        if Valid(glass) then
            for _, name in ipairs(MARKS) do
                local mark = glass[name]
                if Valid(mark) and not mark.bHiddenInGame then mark:SetHiddenInGame(true, false) end
            end
        end
    end
end

function Shield.Up()
    if not OnScreen() then widget = Build() end
    HideMarks()
    return OnScreen()
end

function Shield.Down()
    if Valid(widget) then widget:RemoveFromParent() end
    widget = nil
end

function Shield.IsUp()
    return OnScreen()
end

return Shield

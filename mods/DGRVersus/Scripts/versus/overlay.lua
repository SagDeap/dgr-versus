-- Overlay: a line of text in the top-left corner for the players. Loading this file has no side effects; it returns
-- the module table. Game thread only.
--
--   Show(text)   put this text on screen (English: the engine font may lack other scripts); true once it is there
--   Hide()       take it off
--   Tick()       put it back after a level change, which takes every widget off the viewport (call it often)
--   Text()       the text on screen, read back from the live TextBlock; nil unless the widget is in the viewport
--
-- How: a bare UserWidget built at runtime, its WidgetTree's root a TextBlock (StaticConstructObject with the
-- GameInstance as outer and no name, so a rebuilt widget never clashes with an old one), added to the viewport
-- above the game's UI. The viewport keeps it alive through garbage collection.

local Overlay = {}

local Z_ORDER = 1000
local FONT_SIZE = 26
local POSITION = { X = 24.0, Y = 16.0 }

local widget = nil -- the UserWidget, while built
local shown = nil  -- the text that should be on screen, nil when hidden

local function Valid(o) return o ~= nil and o:IsValid() end

local function Build()
    local pc = FindFirstOf("PlayerController")
    if not Valid(pc) then return nil end
    local gi = StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetGameInstance(pc)
    if not Valid(gi) then return nil end
    local w = StaticConstructObject(StaticFindObject("/Script/UMG.UserWidget"), gi)
    local tree = StaticConstructObject(StaticFindObject("/Script/UMG.WidgetTree"), w)
    w.WidgetTree = tree
    local text = StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"), tree)
    tree.RootWidget = text
    local font = text.Font
    font.Size = FONT_SIZE
    text:SetFont(font)
    text:SetShadowOffset({ X = 2.0, Y = 2.0 })
    text:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 1 })
    w:SetOwningPlayer(pc)
    w:AddToViewport(Z_ORDER)
    w:SetPositionInViewport(POSITION, true)
    return w
end

local function OnScreen()
    return Valid(widget) and widget:IsInViewport()
end

local function Put()
    if not OnScreen() then widget = Build() end
    if OnScreen() then widget.WidgetTree.RootWidget:SetText(FText(shown)) end
end

function Overlay.Show(text)
    shown = text
    Put()
    return Overlay.Text() == text
end

function Overlay.Hide()
    shown = nil
    if Valid(widget) then widget:RemoveFromParent() end
    widget = nil
end

function Overlay.Tick()
    if shown ~= nil and not OnScreen() then Put() end
end

function Overlay.Text()
    if not OnScreen() then return nil end
    return widget.WidgetTree.RootWidget:GetText():ToString()
end

return Overlay

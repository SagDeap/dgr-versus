-- DGRVersus: hotseat prototype. A second human picks the bartender's glass with J / K / L
-- (left / center / right). Without a pick the bartender's own AI decides, as usual.
--
-- How it works: right after the bartender's AI selects a glass, we deselect it and select P2's glass
-- instead, before the state machine moves on.
-- The hook sits on the glass's Blueprint override BP_Glass_C:Select, not on the native BCS_Glass:Select:
-- the native one runs in the middle of the BP override, whose remaining body then re-applied the
-- "selected" visuals to the AI's glass after our swap. UE4SS fires BP-function hook callbacks once the
-- BP body has finished, which is exactly the moment we need.

DGR_VS = DGR_VS or { pendingSlot = nil, swapping = false }
local VS = DGR_VS

local LOG_PATH = [[C:\Users\<user>\Documents\multi_fix\logs\match.log]]
local GLASS_CLASS = "/Game/Bacchus/Gameplay/Prop/Glass/BP_Glass.BP_Glass_C"
local SLOT_NAMES = { "left", "center", "right" }

local function Log(msg)
    local line = os.date("%H:%M:%S") .. " VS " .. msg
    print("[DGRVersus] " .. line .. "\n")
    local f = io.open(LOG_PATH, "ab")
    if f then f:write(line .. "\n"); f:close() end
end

local function Valid(o) return o ~= nil and o:IsValid() end
local function Same(a, b) return Valid(a) and Valid(b) and a:GetAddress() == b:GetAddress() end

local function GlassDesc(g)
    if not Valid(g) then return "nil" end
    local d = g.DrinkData
    return Valid(d) and string.format("%s(%d)", d.DrinkName:ToString(), d.Alcohol) or g:GetFName():ToString()
end

local function MainGame()
    local sub = FindFirstOf("BCS_MainGameSubsystem")
    return Valid(sub) and sub or nil
end

local function GlassInSlot(sub, slot)
    local gph = sub.GlassPlacementHandler
    if not Valid(gph) then return nil end
    if slot == 1 then return gph:GetGlassLeft() end
    if slot == 2 then return gph:GetGlassCenter() end
    return gph:GetGlassRight()
end

local function AfterGlassSelect(ctx, selectorParam)
    if VS.swapping then return end
    local sub = MainGame()
    if not sub then return end
    local aiGlass = ctx:get()
    local selector = selectorParam:get()
    if not Same(selector, sub.Bartender) then return end

    local slot = VS.pendingSlot
    if not slot then
        Log("bartender AI picks " .. GlassDesc(aiGlass))
        return
    end
    VS.pendingSlot = nil

    local target = GlassInSlot(sub, slot)
    if not Valid(target) then
        Log("P2 pick ignored: no glass in the " .. SLOT_NAMES[slot] .. " slot; AI keeps " .. GlassDesc(aiGlass))
    elseif Same(target, aiGlass) then
        Log("P2 and AI agree on " .. GlassDesc(aiGlass))
    elseif Valid(target.SelectedBy) then
        Log("P2 pick ignored: " .. GlassDesc(target) .. " is already taken; AI keeps " .. GlassDesc(aiGlass))
    else
        VS.swapping = true
        local ok, err = pcall(function()
            aiGlass:Deselect()
            target:Select(selector)
        end)
        VS.swapping = false
        if ok then
            Log(string.format("P2 overrides bartender: %s instead of AI's %s", GlassDesc(target), GlassDesc(aiGlass)))
            local function Visuals(when)
                Log(string.format("  visuals %s: AI glass IsSelected=%s, P2 glass IsSelected=%s",
                    when, tostring(aiGlass.IsSelected), tostring(target.IsSelected)))
            end
            Visuals("now")
            ExecuteInGameThreadWithDelay(300, function()
                if Valid(aiGlass) and Valid(target) then Visuals("+300ms") end
            end)
        else
            Log("swap failed: " .. tostring(err))
        end
    end
end

-- BP_Glass_C only exists once the main level has loaded, so hook it lazily.
local function TryHookGlassSelect()
    if VS.glassHooked then return end
    if pcall(RegisterHook, GLASS_CLASS .. ":Select", AfterGlassSelect) then
        VS.glassHooked = true
        Log("hooked BP_Glass_C:Select")
    end
end

TryHookGlassSelect()
if not VS.glassHooked then
    NotifyOnNewObject(GLASS_CLASS, function() TryHookGlassSelect() end)
end

for slot, key in ipairs({ Key.J, Key.K, Key.L }) do
    RegisterKeyBind(key, function()
        if VS.pendingSlot ~= slot then
            VS.pendingSlot = slot
            Log("P2 picked the " .. SLOT_NAMES[slot] .. " glass for the bartender")
        end
    end)
end

Log("versus prototype ready: J / K / L = bartender takes left / center / right glass")

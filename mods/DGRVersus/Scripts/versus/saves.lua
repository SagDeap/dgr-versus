-- Saves: keep PvP from writing any save file.
-- Loading this file has no side effects; it returns the module table.
--
-- A UE4SS Lua hook cannot skip the original function, so the actual blocking lives in the DGRNet C++ mod
-- (DGRNet.BlockSaves): it silences BCS_PlayerProgressSubsystem:AsyncSaveData and sends every write into the
-- save folder to a shadow folder, which also covers native code that saves without any UFunction.
-- This module counts AsyncSaveData attempts and forwards Block() to DGRNet.

local Saves = {}

local ASYNC_SAVE = "/Script/Bacchus.BCS_PlayerProgressSubsystem:AsyncSaveData"

local state = { installed = false, attempts = 0 }

function Saves.Install()
    if state.installed then return end
    RegisterHook(ASYNC_SAVE, function() state.attempts = state.attempts + 1 end)
    state.installed = true
end

-- Write attempts seen since Install(), blocked or not.
function Saves.Intercepted()
    return state.attempts
end

function Saves.Block(on)
    if DGRNet == nil or DGRNet.BlockSaves == nil then
        error("save blocking needs the DGRNet C++ mod (DGRNet.BlockSaves)")
    end
    DGRNet.BlockSaves(on)
end

function Saves.IsBlocked()
    return DGRNet ~= nil and DGRNet.SavesBlocked ~= nil and DGRNet.SavesBlocked() or false
end

return Saves

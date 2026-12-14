-- DGR Versus 0.0.1: a match for two players over Steam, one plays the human and the other picks the goddess's
-- glasses. At the title screen F7 hosts a match (and shows its code), F8 joins one by its code (digits, Enter);
-- F9 cancels or leaves; J / K / L take the left / center / right glass on the goddess's turn. Nothing else runs
-- until a key is pressed (versus/app.lua).

local App = require("versus.app")

RegisterKeyBind(Key.F7, App.OnHostKey)
RegisterKeyBind(Key.F8, App.OnJoinKey)
RegisterKeyBind(Key.F9, App.OnCancelKey)
RegisterKeyBind(Key.BACKSPACE, App.OnBackspace)
RegisterKeyBind(Key.RETURN, App.OnEnter)

local DIGITS = { "ZERO", "ONE", "TWO", "THREE", "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE" }
for d, name in ipairs(DIGITS) do
    RegisterKeyBind(Key[name], function() App.OnDigit(d - 1) end)
    RegisterKeyBind(Key["NUM_" .. name], function() App.OnDigit(d - 1) end)
end

for slot, key in ipairs({ Key.J, Key.K, Key.L }) do
    RegisterKeyBind(key, function() App.OnGlassKey(slot) end)
end

LoopInGameThreadWithDelay(100, function()
    App.Tick()
    return false
end)

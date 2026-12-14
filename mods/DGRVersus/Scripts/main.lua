-- DGR Versus 0.0.1: a match for two players over Steam, one plays the human and the other picks the goddess's
-- glasses. At the title screen F7 hosts a match (and shows its code), F8 joins one by its code (four digits);
-- F9 cancels or leaves; J / K / L take the left / center / right glass on the goddess's turn. Nothing else runs
-- until a key is pressed (versus/app.lua). UE4SS calls key callbacks off the game thread, so each one only queues
-- its handler (App.Key) for the game-thread loop below.

local App = require("versus.app")

RegisterKeyBind(Key.F7, function() App.Key(App.OnHostKey) end)
RegisterKeyBind(Key.F8, function() App.Key(App.OnJoinKey) end)
RegisterKeyBind(Key.F9, function() App.Key(App.OnCancelKey) end)
RegisterKeyBind(Key.BACKSPACE, function() App.Key(App.OnBackspace) end)

local DIGITS = { "ZERO", "ONE", "TWO", "THREE", "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE" }
for d, name in ipairs(DIGITS) do
    RegisterKeyBind(Key[name], function() App.Key(function() App.OnDigit(d - 1) end) end)
    RegisterKeyBind(Key["NUM_" .. name], function() App.Key(function() App.OnDigit(d - 1) end) end)
end

for slot, key in ipairs({ Key.J, Key.K, Key.L }) do
    RegisterKeyBind(key, function() App.Key(function() App.OnGlassKey(slot) end) end)
end

LoopInGameThreadWithDelay(100, function()
    App.Tick()
    return false
end)

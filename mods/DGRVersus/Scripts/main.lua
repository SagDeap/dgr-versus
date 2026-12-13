-- DGRVersus: hotseat prototype. A second human picks the goddess's glass with J / K / L
-- (left / center / right). Without a pick her own AI decides, as usual.
--
-- How it works (versus/goddess.lua): when her pick starts, the other free glasses briefly count as taken, so her
-- own AI picks P2's glass: her hand, the glass's look and the turn all follow the game's own path.

local Goddess = require("versus.goddess")

local LOG_PATH = [[C:\Users\<user>\Documents\multi_fix\logs\match.log]]
local SLOT_NAMES = { "left", "center", "right" }

local function Log(msg)
    local line = os.date("%H:%M:%S") .. " VS " .. msg
    print("[DGRVersus] " .. line .. "\n")
    local f = io.open(LOG_PATH, "ab")
    if f then f:write(line .. "\n"); f:close() end
end

Goddess.Install()

for slot, key in ipairs({ Key.J, Key.K, Key.L }) do
    RegisterKeyBind(key, function()
        Log("last pick: " .. Goddess.LastResult() .. "; P2 picks the " .. SLOT_NAMES[slot] .. " glass for the goddess")
        Goddess.QueueGlass(slot)
    end)
end

Log("versus prototype ready: J / K / L = the goddess takes the left / center / right glass")

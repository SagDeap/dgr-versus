-- DGRProbe: first-contact probe for Drunken Goddess Reflux.
-- Dumps USMAP + C++ headers once a world is up, and logs game actors as they spawn.

local function Log(msg)
    print(string.format("[DGRProbe] %s\n", msg))
end

local function Try(label, fn)
    local ok, err = pcall(fn)
    if not ok then Log(label .. " failed: " .. tostring(err)) end
end

local dumpCount = 0
local function DumpAll(reason)
    dumpCount = dumpCount + 1
    Log(string.format("dump #%d (%s)", dumpCount, reason))
    Try("DumpUSMAP", DumpUSMAP)
    Try("GenerateSDK", GenerateSDK)
    Log("dump done")
end

RegisterInitGameStatePostHook(function(ContextParam)
    local gs = ContextParam:get()
    local name = gs:IsValid() and gs:GetFullName() or "<invalid>"
    Log("InitGameState: " .. name)
    -- Boot map first, then the main game map; the second dump sees more loaded classes.
    if dumpCount < 2 then
        ExecuteInGameThreadWithDelay(15000, function() DumpAll(name) end)
    end
end)

RegisterBeginPlayPostHook(function(ContextParam)
    local actor = ContextParam:get()
    if not actor:IsValid() then return end
    local cls = actor:GetClass():GetFullName()
    if cls:find("Bacchus", 1, true) or cls:find("BCS_", 1, true) then
        Log("BeginPlay: " .. actor:GetFullName())
    end
end)

Log("loaded")

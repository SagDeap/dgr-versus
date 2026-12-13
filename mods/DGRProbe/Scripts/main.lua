-- DGRProbe: first-contact probe for Drunken Goddess Reflux. Logs game actors as they spawn.
-- It used to dump USMAP + C++ headers on its own after every start; each dump blocks the game thread ~4 s and
-- the dumps are in dumps\ now, so dump on demand through the bridge instead: DumpUSMAP() GenerateSDK()

local function Log(msg)
    print(string.format("[DGRProbe] %s\n", msg))
end

RegisterBeginPlayPostHook(function(ContextParam)
    local actor = ContextParam:get()
    if not actor:IsValid() then return end
    local cls = actor:GetClass():GetFullName()
    if cls:find("Bacchus", 1, true) or cls:find("BCS_", 1, true) then
        Log("BeginPlay: " .. actor:GetFullName())
    end
end)

Log("loaded")

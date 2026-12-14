-- Link: two copies meet in a Steam lobby by a 4-digit code and agree on versions before any other message.
-- Loading this file has no side effects; it returns the module table. Game thread only; nothing touches DGRNet
-- until Host or Join, and Tick polls only while a link is open.
--
--   PROTOCOL, MOD_VERSION   compared in the handshake (a test may change MOD_VERSION before Join)
--   GameVersion()           the game's ProjectVersion ("1.0.1"; it does not carry the build number)
--   Host() -> code          open a lobby tagged with a new code ("1000"-"9999")
--   Join(code)              look for that lobby and join it
--   Leave()                 leave the lobby; back to "idle"
--   Tick() -> messages      drive search, join and handshake; the peer's messages since the last Tick, in order,
--                           as { kind = string, fields = { strings } } (never the handshake's hello)
--   State()                 "idle" | "hosting" | "searching" | "joining" | "ready" | "mismatch" | "notfound" | "lost"
--   Error()                 what went wrong for "mismatch", "notfound" and "lost"
--   Send(kind, ...)         one message to the peer (Proto.Encode); false unless "ready"
--   Peer()                  the other player's Steam ID while in a lobby, else nil
--
-- Handshake: once the peer shows up in the lobby, each side sends hello PROTOCOL MOD_VERSION GameVersion() once;
-- "ready" when the peer's three values equal ours, else "mismatch" (and nothing else is sent or delivered).

local Proto = require("versus.proto")

local Link = { PROTOCOL = 1, MOD_VERSION = "0.0.1" }

local SEARCH_TIMEOUT_S = 15
local JOIN_TIMEOUT_S = 15
local SEARCH_EVERY_S = 1

local state = "idle"
local err = ""
local code = nil
local deadline = 0
local lastSearch = -math.huge
local helloSent = false

local function Now() return os.clock() end -- MSVC: wall time since the process started

local function Reset(newState)
    state, err, helloSent = newState, "", false
    lastSearch = -math.huge
end

function Link.GameVersion()
    local settings = StaticFindObject("/Script/EngineSettings.Default__GeneralProjectSettings")
    if settings == nil or not settings:IsValid() then return "?" end
    return settings.ProjectVersion:ToString()
end

function Link.Leave()
    if state ~= "idle" then DGRNet.LeaveLobby() end
    Reset("idle")
    code = nil
end

function Link.Host()
    Link.Leave()
    code = tostring(math.random(1000, 9999))
    if not DGRNet.HostLobby(code) then
        Reset("notfound")
        err = "Could not open a lobby: " .. DGRNet.NetError()
        return code
    end
    Reset("hosting")
    return code
end

function Link.Join(joinCode)
    Link.Leave()
    code = joinCode
    Reset("searching")
    deadline = Now() + SEARCH_TIMEOUT_S
end

local function Hello()
    return Proto.Encode("hello", Link.PROTOCOL, Link.MOD_VERSION, Link.GameVersion())
end

-- The first value that differs between the peer's hello and ours, as "what ours vs theirs", or nil.
local function Difference(fields)
    local ours = { tostring(Link.PROTOCOL), Link.MOD_VERSION, Link.GameVersion() }
    local names = { "protocol", "mod", "game" }
    for i = 1, 3 do
        if fields[i] ~= ours[i] then return names[i] .. " " .. ours[i] .. " vs " .. tostring(fields[i]) end
    end
    return nil
end

local function Search()
    if Now() > deadline then
        Reset("notfound")
        err = "No match with code " .. code
        return
    end
    if Now() - lastSearch < SEARCH_EVERY_S then return end
    lastSearch = Now()
    local found = DGRNet.FindLobbies(code)
    if #found > 0 and DGRNet.JoinLobby(found[1]) then
        state = "joining"
        deadline = Now() + JOIN_TIMEOUT_S
    end
end

local function Receive(messages)
    for _, line in ipairs(DGRNet.Poll()) do
        local kind, fields = Proto.Decode(line)
        if kind == "hello" then
            if state ~= "ready" then
                local difference = Difference(fields)
                if difference then
                    state, err = "mismatch", "Versions differ: " .. difference
                    return
                end
                state = "ready"
            end
        elseif state == "ready" then
            messages[#messages + 1] = { kind = kind, fields = fields }
        end
    end
end

function Link.Tick()
    local messages = {}
    if state == "searching" then
        Search()
    elseif state == "hosting" or state == "joining" then
        if state == "joining" and DGRNet.Lobby() == nil and Now() > deadline then
            Reset("notfound")
            err = "Could not join the match with code " .. code
            return messages
        end
        if DGRNet.Peer() ~= nil then
            if not helloSent then helloSent = DGRNet.Send(Hello()) end
            Receive(messages)
        end
    elseif state == "ready" then
        if DGRNet.Lobby() == nil or DGRNet.Peer() == nil then
            state, err = "lost", "connection lost"
            return messages
        end
        Receive(messages)
    end
    return messages
end

function Link.State() return state end

function Link.Error() return err end

function Link.Send(kind, ...)
    if state ~= "ready" then return false end
    return DGRNet.Send(Proto.Encode(kind, ...))
end

function Link.Peer() return DGRNet.Peer() end

return Link

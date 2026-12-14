-- App: the mod's keys and on-screen text around Link and Match (DGR Versus 0.0.1). Loading this file has no side
-- effects; it returns the module table. Game thread only; main.lua binds the keys and calls Tick every 100 ms.
--
--   Key(handler)       queue one of the handlers below for the next Tick. UE4SS runs key callbacks on its own
--                      event-loop thread, not the game thread, so main.lua binds every key through this.
--   OnHostKey()        F7 at the title: open a lobby and show its code
--   OnJoinKey()        F8 at the title: type a code
--   OnDigit(d)         0-9 while typing the code; the 4th digit looks for the lobby with that code. No Enter: at the
--                      title the game's menu takes Enter and would press its selected button.
--   OnBackspace()      while typing the code
--   OnCancelKey()      F9: stop typing, close the lobby, leave the match, or put a finished match away
--   OnGlassKey(slot)   J/K/L for the goddess's player on her turn: glass 1/2/3 = left/center/right -> true if taken
--   Tick()             the lobby until the match begins, then the match; the overlay text; the shield over the
--                      goddess's copy while her match runs (versus/shield.lua)
--   Text()             what the overlay shows now, or nil
--   Status()           { screen = "idle" | "hosting" | "typing" | "joining" | "notfound" | "mismatch" | "lost" |
--                      "match", code, typed }

local Link = require("versus.link")
local Match = require("versus.match")
local Overlay = require("versus.overlay")
local Shield = require("versus.shield")
local Challenge = require("versus.challenge")

local App = {}

local NOTICE_S = 4
local TITLE_ONLY = "F7 / F8 work only from the title screen"

local screen, code, typed = "idle", nil, ""
local hosted = false -- the lobby was ours (F7), not one we looked for (F8)
local notice, noticeUntil = nil, 0
local shown = nil
local keys = {} -- handlers queued by key callbacks, run by the next Tick

local function Notice(text)
    notice, noticeUntil = text, os.clock() + NOTICE_S
end

local function AtTitle()
    if Challenge.AtTitle() then return true end
    Notice(TITLE_ONLY)
    return false
end

-- Before a match only: a running or finished one keeps F7 / F8 away.
local function Free()
    return screen == "idle" or screen == "notfound" or screen == "mismatch" or screen == "lost"
end

function App.OnHostKey()
    if not Free() or not AtTitle() then return end
    code = Link.Host()
    screen, hosted = "hosting", true
end

function App.OnJoinKey()
    if not Free() or not AtTitle() then return end
    screen, typed = "typing", ""
end

function App.Key(handler)
    keys[#keys + 1] = handler
end

function App.OnDigit(d)
    if screen ~= "typing" then return end
    typed = typed .. tostring(d)
    if #typed == 4 then
        code = typed
        Link.Join(code)
        screen, hosted = "joining", false
    end
end

function App.OnBackspace()
    if screen == "typing" then typed = typed:sub(1, -2) end
end

function App.OnCancelKey()
    if screen == "typing" then
        screen = "idle"
    elseif screen == "hosting" or screen == "joining" then
        Link.Leave()
        screen = "idle"
    elseif screen == "match" then
        local phase = Match.Status().phase
        if phase == "stopped" or phase == "over" then
            Match.End()
            screen = "idle"
        else
            Match.Stop(Match.Status().role == "host" and "the human player left" or "the goddess player left")
        end
    else
        screen = "idle"
    end
end

function App.OnGlassKey(slot)
    if screen ~= "match" then return false end
    return Match.PickGlass(slot)
end

local function LivesLost(before, after)
    local human = after.human < before.human
    local goddess = after.goddess < before.goddess
    if human and goddess then return "Both lost a life" end
    if human then return "The human lost a life" end
    return "The goddess lost a life"
end

local lastLives = nil -- lives when the current bout began, for the "between" text

local function MatchText()
    local s = Match.Status()
    local host = s.role == "host"
    if s.phase == "starting" then
        lastLives = { human = s.lives.human, goddess = s.lives.goddess }
    end
    if s.phase == "starting" or s.phase == "bout" then
        if host then
            return string.format("You are the human - bout %d - lives: you %d, goddess %d", s.bout, s.lives.human,
                s.lives.goddess)
        end
        return string.format("You are the goddess - bout %d - lives: human %d, you %d", s.bout, s.lives.human,
            s.lives.goddess)
    elseif s.phase == "her_turn" then
        if host then return string.format("The goddess is choosing... (%d s)", s.seconds or 0) end
        return string.format("Your glass: J left, K center, L right (%d s)", s.seconds or 0)
    elseif s.phase == "between" then
        return LivesLost(lastLives or { human = 3, goddess = 3 }, s.lives) .. " - next bout in 5 s"
    elseif s.phase == "over" then
        local result = ({ human = "The human wins", goddess = "The goddess wins", draw = "Draw" })[s.result]
        return result .. " - restart the game before playing normally"
    elseif s.phase == "stopped" then
        return "Match stopped: " .. tostring(s.reason) .. ". Restart the game before playing normally."
    end
    return nil
end

function App.Text()
    if notice ~= nil and os.clock() < noticeUntil then return notice end
    notice = nil
    if screen == "idle" then
        return Challenge.AtTitle() and "DGR Versus 0.0.1: F7 host a match, F8 join by code" or nil
    elseif screen == "hosting" then
        return "Code: " .. code .. " - waiting for the goddess player (F9 cancel)"
    elseif screen == "typing" then
        return "Join: type the code " .. typed .. string.rep("_", 4 - #typed) .. " (F9 cancel)"
    elseif screen == "joining" then
        return "Joining " .. code .. "..."
    elseif screen == "notfound" then
        return Link.Error() .. (hosted and " (F7 to try again)" or " (F8 to try again)")
    elseif screen == "mismatch" then
        return Link.Error()
    elseif screen == "lost" then
        return "Match stopped: connection lost. Restart the game before playing normally."
    elseif screen == "match" then
        return MatchText()
    end
    return nil
end

-- The goddess's copy while her match runs: its clicks and the human's marks over the glasses are kept from her.
local function Shielded()
    if screen ~= "match" then return false end
    local s = Match.Status()
    return s.role == "guest" and s.phase ~= "stopped" and s.phase ~= "over"
end

function App.Tick()
    local pressed = keys
    keys = {}
    for _, handler in ipairs(pressed) do handler() end
    if screen == "hosting" or screen == "joining" then
        Link.Tick()
        local state = Link.State()
        if state == "ready" then
            Match.Begin(screen == "hosting" and "host" or "guest")
            screen = "match"
        elseif state == "notfound" or state == "mismatch" or state == "lost" then
            screen = state
        end
    elseif screen == "match" then
        Match.Tick()
    end
    if Shielded() then Shield.Up() else Shield.Down() end
    Overlay.Tick()
    local text = App.Text()
    if text ~= shown or (text ~= nil and Overlay.Text() ~= text) then
        if text == nil then Overlay.Hide() else Overlay.Show(text) end
        shown = text
    end
end

function App.Status()
    return { screen = screen, code = code, typed = typed }
end

return App

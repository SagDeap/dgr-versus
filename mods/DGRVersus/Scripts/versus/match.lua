-- Match: a PvP match over the Steam link (0.0.1). The host's human plays his copy as usual, the guest picks the
-- goddess's glass, and both copies play the same bouts. Loading this file has no side effects; it returns the
-- module table. Game thread only; Tick runs every 100 ms from the app loop.
--
--   Begin(role)       "host" | "guest", with the link ready: blocks saves and starts bout 1
--   Tick()            drive the match: link messages, bout start, her turn, the human's actions, busts
--   PickGlass(slot)   guest, her turn: she takes glass 1/2/3 (from the player's seat) if it is free -> true
--   Status()          { role, phase, bout, lives = { human, goddess }, result, reason, seconds }
--                     phase "starting" | "bout" | "her_turn" | "between" | "over" | "stopped" ("idle" without a
--                     match); result "human" | "goddess" | "draw" once over; seconds left for her decision
--                     (both copies are in "her_turn" while she decides)
--   Stop(reason)      stop the match in both copies with that reason
--   End()             unhook everything and leave the lobby (saves stay blocked until the game restarts)
--   LastHistory()     Force.History() at the end of the last bout
--   Turns()           this bout's turn checks so far, { [n] = "deck | board | alcohol" } (a copy)
--   HER_TIMEOUT_S     how long the goddess may think; then a random free glass is taken for her
--   STALL_S           how long the guest's copy may fail to repeat a human's action before the match stops
--
-- Messages (Proto kind and fields): host -> guest "start" bout seed snapshot, "act" n action, "turn" n capture,
-- "bust" bout state; guest -> host "ready" bout, "glass" bout slot; either way "stop" reason.
--
-- A bout: both copies go to the title. The host installs Force with a new seed, starts a run, holds it at its
-- Start state and sends "start" with its start snapshot; the guest starts a run with that seed, applies the
-- snapshot at its own Start and answers "ready", which releases the host. The host's Record entries go to the
-- guest as "act" and into its Replay; an action the guest's own Record sees that Replay did not press is someone
-- clicking the goddess's copy; an action the guest cannot repeat for STALL_S means the runs parted. At the
-- goddess's turn the host sends its deck, board and both drinkers' alcohol ("turn"), the guest compares them with
-- its own, and both copies hold until her glass is known. (Not at the player's pick: the game swaps the drinks
-- between the glasses a moment after the pick opens, so a board read then depends on timing.) A bust costs lives
-- in both copies; the host's "bust" must equal the guest's. What happens goes to the UE4SS log ("[DGRVersus]
-- match: ...").

local Link = require("versus.link")
local Challenge = require("versus.challenge")
local Actions = require("versus.actions")
local Gate = require("versus.gate")
local Force = require("versus.force")
local Goddess = require("versus.goddess")
local Snapshot = require("versus.snapshot")
local Record = require("versus.record")
local Replay = require("versus.replay")

local Match = { HER_TIMEOUT_S = 60, STALL_S = 60 }

local LIVES = 3
local BETWEEN_S = 5
local START_HOLD_MS = 60000
local HER_HOLD_MS = 120000
local STATES = "/Game/Bacchus/Gameplay/MainGame/State/"
local START_STATE = STATES .. "GA_MainGameState_Start.GA_MainGameState_Start_C"
local HER_STATE = STATES .. "GA_MainGameState_SelectGlassBartender.GA_MainGameState_SelectGlassBartender_C"
local SLOTS = { "GetGlassLeft", "GetGlassCenter", "GetGlassRight" }
-- lives each bust costs
local BUSTS = {
    BustPlayer = { human = 1, goddess = 0 },
    BustBartender = { human = 0, goddess = 1 },
    BustBoth = { human = 1, goddess = 1 },
}

local match = nil    -- the match between Begin and End
local watching = {}  -- class path -> true once NotifyOnNewObject watches it (cannot be undone in UE4SS)

local function Valid(o) return o ~= nil and o:IsValid() end

local function Log(fmt, ...)
    print("[DGRVersus] match: " .. string.format(fmt, ...) .. "\n")
end

-- a message's fields for the log (a start snapshot is long)
local function Fields(f)
    local t = {}
    for i, v in ipairs(f) do t[i] = tostring(v) end
    local s = table.concat(t, " ")
    return #s > 160 and s:sub(1, 160) .. "..." or s
end

local function Send(kind, ...)
    Log("send %s %s", kind, Fields({ ... }))
    Link.Send(kind, ...)
end

local function Glass(slot)
    local m = FindFirstOf("BCS_MainGameSubsystem")
    if not Valid(m) or not Valid(m.GlassPlacementHandler) or SLOTS[slot] == nil then return nil end
    local glass = m.GlassPlacementHandler[SLOTS[slot]](m.GlassPlacementHandler)
    return Valid(glass) and glass or nil
end

local function FreeSlots()
    local free = {}
    for slot = 1, #SLOTS do
        local glass = Glass(slot)
        if glass ~= nil and not Valid(glass.SelectedBy) then free[#free + 1] = slot end
    end
    return free
end

local function Unhook()
    Gate.Release("start")
    Gate.Release("her glass")
    Force.Uninstall()
    Goddess.Uninstall()
    Record.Uninstall()
    Replay.Clear()
end

local function Stopped(reason)
    if match.phase == "stopped" or match.phase == "over" then return end
    match.phase, match.reason = "stopped", reason
    Log("stopped: %s", tostring(reason))
    Unhook()
end

function Match.Stop(reason)
    if match == nil or match.phase == "stopped" or match.phase == "over" then return end
    if Link.State() == "ready" then Send("stop", reason) end
    Stopped(reason)
end

-- What a bout starts from; the guest's comes with the host's "start".
local function NewBout(bout, seed, snapshot)
    match.bout, match.seed, match.snapshot = bout, seed, snapshot
    match.phase = "starting"
    match.started, match.startSeen, match.startSent, match.guestReady = false, false, false, false
    match.acts = 0
    match.turns, match.hostTurns = {}, {}
    match.herTurn, match.herSince, match.herGlasses = false, nil, {}
    match.bust, match.hostBust, match.betweenUntil = nil, nil, nil
    match.progress, match.goddess = os.clock(), Goddess.LastResult()
    Replay.Clear()
    Log("bout %s starting (seed %s)", tostring(bout), tostring(seed))
end

local function Alcohol(m, who)
    local s = Valid(m[who]) and m[who].DrinkerStatus or nil
    return Valid(s) and string.format("%d/%d", s.AlcoholCurrent, s.AlcoholMax) or "-"
end

-- "deck | board | the human's alcohol, the goddess's" of this turn, deck and board as Force sees them
local function Capture(m)
    local c = Force.Capture()
    return string.format("%s | %s | %s %s", c.deck, table.concat(c.board, " "), Alcohol(m, "Player"),
        Alcohol(m, "Bartender"))
end

local function CompareTurn(n)
    local own, host = match.turns[n], match.hostTurns[n]
    if own ~= nil and host ~= nil and own ~= host then
        Match.Stop(string.format("desync turn %d: host %s, here %s", n, host, own))
    end
end

local function CompareBust()
    if match.bust ~= nil and match.hostBust ~= nil and match.bust ~= match.hostBust then
        Match.Stop(string.format("desync bout %d: host %s, here %s", match.bout, match.hostBust, match.bust))
    end
end

-- The run's Start state appeared: hold it until both copies have the same start.
local function OnStart()
    if match.phase ~= "starting" or not match.started or match.startSeen then return end
    match.startSeen = true
    Gate.Hold("start", START_HOLD_MS)
end

-- The goddess's turn: check the turn (once a turn; a rule may give her two picks), then hold until her glass is
-- known.
local function OnHerTurn()
    if match.phase ~= "bout" then return end
    local m = FindFirstOf("BCS_MainGameSubsystem")
    if Valid(m) and match.turns[m.CurrentTurn + 1] == nil then
        local n = m.CurrentTurn + 1
        match.turns[n] = Capture(m)
        Log("turn %d: %s", n, match.turns[n])
        if match.role == "host" then Send("turn", n, match.turns[n]) else CompareTurn(n) end
        if match.phase ~= "bout" then return end
    end
    match.herTurn, match.herSince, match.phase = true, os.clock(), "her_turn"
    Log("her turn")
    Gate.Hold("her glass", HER_HOLD_MS)
end

local function Watch(path, callback)
    if watching[path] then return end
    watching[path] = true
    NotifyOnNewObject(path, function(object)
        if match == nil or not Valid(object) or object:GetFName():ToString():find("^Default__") then return end
        local ok, err = pcall(callback)
        if not ok then print("[DGRVersus] match: " .. tostring(err) .. "\n") end
    end)
end

local function Receive(kind, f)
    Log("got %s %s", kind, Fields(f))
    if kind == "stop" then
        Stopped(f[1])
    elseif match.role == "host" and kind == "ready" then
        if tonumber(f[1]) == match.bout then match.guestReady = true end
    elseif match.role == "host" and kind == "glass" then
        if tonumber(f[1]) == match.bout then match.herGlasses[#match.herGlasses + 1] = tonumber(f[2]) end
    elseif match.role == "guest" and kind == "start" then
        if match.phase == "bout" or match.phase == "her_turn" then
            Match.Stop(string.format("desync bout %s: the host started it while this copy's bout went on", f[1]))
        else
            NewBout(tonumber(f[1]), tonumber(f[2]), f[3])
        end
    elseif match.role == "guest" and kind == "act" then
        local n = tonumber(f[1])
        if n ~= match.acts + 1 then
            Match.Stop(string.format("protocol: action %s after %d", f[1], match.acts))
            return
        end
        match.acts = n
        Replay.Push(f[2])
    elseif match.role == "guest" and kind == "turn" then
        local n = tonumber(f[1])
        match.hostTurns[n] = f[2]
        CompareTurn(n)
    elseif match.role == "guest" and kind == "bust" then
        if tonumber(f[1]) == match.bout then
            match.hostBust = f[2]
            CompareBust()
        end
    else
        Match.Stop("protocol: unexpected message " .. kind)
    end
end

local function StartTick()
    if not match.started then
        if not Challenge.AtTitle() then
            if not match.toTitle then
                match.toTitle = true
                Challenge.ToTitle()
            end
            return
        end
        if match.seed == nil then return end -- the guest waits for the host's start
        Force.Install(match.seed)
        Goddess.Uninstall()
        Goddess.Install()
        Record.Uninstall()
        Record.Install()
        if not Challenge.StartNew() then
            Match.Stop(DGRNet.SaveGuardReady() and "could not start a run"
                or "this copy cannot block saving (see UE4SS.log)")
            return
        end
        match.started, match.toTitle = true, false
        return
    end
    if not match.startSeen then return end -- the run is loading
    if match.role == "host" then
        if not match.startSent then
            match.startSent = true
            Send("start", match.bout, match.seed, Snapshot.Take())
        end
        if match.guestReady then
            Gate.Release("start")
            match.phase = "bout"
            Log("bout %d runs", match.bout)
        end
    else
        local ok, key = Snapshot.Apply(match.snapshot)
        if not ok then
            Match.Stop("the host's start did not apply here: " .. tostring(key))
            return
        end
        Send("ready", match.bout)
        Gate.Release("start")
        match.phase, match.progress = "bout", os.clock()
        Log("bout %d runs", match.bout)
    end
end

local function Bust(state)
    match.bust = state
    local history = {}
    for i, line in ipairs(Force.History()) do history[i] = line end
    match.history = history
    match.lives.human = match.lives.human - BUSTS[state].human
    match.lives.goddess = match.lives.goddess - BUSTS[state].goddess
    match.herTurn = false
    Gate.Release("her glass")
    match.phase, match.betweenUntil = "between", os.clock() + BETWEEN_S
    Log("bust: %s, lives human %d goddess %d", state, match.lives.human, match.lives.goddess)
    if match.role == "host" then Send("bust", match.bout, state) else CompareBust() end
end

local function BoutTick()
    if match.role == "host" then
        for _, action in ipairs(Record.Take()) do
            match.acts = match.acts + 1
            Send("act", match.acts, action)
        end
        if match.herTurn and #match.herGlasses > 0 then
            Goddess.QueueGlass(table.remove(match.herGlasses, 1))
            match.herTurn, match.phase = false, "bout"
            Gate.Release("her glass")
        end
    else
        if Gate.IsHeld() or #Replay.Tick() > 0 or Replay.Pending() == 0 then match.progress = os.clock() end
        local unexpected = Replay.Unexpected()
        if #unexpected > 0 then
            Log("local input: %s", table.concat(unexpected, ", "))
            Match.Stop("local input on the goddess's copy")
            return
        end
        if os.clock() - match.progress >= Match.STALL_S then
            Match.Stop("desync: this copy could not repeat the human's " .. tostring(Replay.Next()))
            return
        end
        if match.phase == "her_turn" and os.clock() - match.herSince >= Match.HER_TIMEOUT_S then
            local free = FreeSlots()
            if #free > 0 then Match.PickGlass(free[math.random(#free)]) end
        end
    end
    if Goddess.LastResult() ~= match.goddess then
        match.goddess = Goddess.LastResult()
        Log("her glass: %s", match.goddess)
    end
    local state = Actions.State()
    if BUSTS[state] ~= nil and match.bust == nil then Bust(state) end
end

-- A bust state appeared (the guest's Replay clicks its screen on, so a poll can miss it).
local function OnBust(state)
    if (match.phase == "bout" or match.phase == "her_turn") and match.bust == nil then Bust(state) end
end

local function Over()
    local human, goddess = match.lives.human > 0, match.lives.goddess > 0
    match.result = (human and "human") or (goddess and "goddess") or "draw"
    match.phase = "over"
    Log("over: %s", match.result)
    Unhook()
    if not Challenge.AtTitle() then Challenge.ToTitle() end
end

local function BetweenTick()
    if os.clock() < match.betweenUntil then return end
    if match.lives.human <= 0 or match.lives.goddess <= 0 then
        Over()
    elseif match.role == "host" then
        NewBout(match.bout + 1, math.random(1, 0x7FFFFFFF), nil)
    else
        match.phase = "starting" -- to the title, then wait for the host's start
        match.seed, match.started = nil, false
    end
end

function Match.Begin(role)
    if Link.State() ~= "ready" then error("Match.Begin: the link is not ready (" .. Link.State() .. ")") end
    DGRNet.BlockSaves(true)
    match = { role = role, lives = { human = LIVES, goddess = LIVES }, history = {}, toTitle = false }
    Log("begin as %s", role)
    NewBout(0, nil, nil)
    if role == "host" then NewBout(1, math.random(1, 0x7FFFFFFF), nil) end
    Watch(START_STATE, OnStart)
    Watch(HER_STATE, OnHerTurn)
    for state in pairs(BUSTS) do
        Watch(STATES .. "GA_MainGameState_" .. state .. ".GA_MainGameState_" .. state .. "_C", function() OnBust(state) end)
    end
end

function Match.Tick()
    if match == nil or match.phase == "stopped" or match.phase == "over" then return end
    local messages = Link.Tick()
    if Link.State() ~= "ready" then
        Match.Stop("connection lost")
        return
    end
    for _, msg in ipairs(messages) do
        Receive(msg.kind, msg.fields)
        if match.phase == "stopped" then return end
    end
    if match.phase == "starting" then StartTick()
    elseif match.phase == "bout" or match.phase == "her_turn" then BoutTick()
    elseif match.phase == "between" then BetweenTick() end
end

function Match.PickGlass(slot)
    if match == nil or match.role ~= "guest" or match.phase ~= "her_turn" then return false end
    local glass = Glass(slot)
    if glass == nil or Valid(glass.SelectedBy) then return false end
    Goddess.QueueGlass(slot)
    Send("glass", match.bout, slot)
    match.herTurn, match.phase = false, "bout"
    Gate.Release("her glass")
    return true
end

function Match.Status()
    if match == nil then
        return { phase = "idle", bout = 0, lives = { human = LIVES, goddess = LIVES } }
    end
    local seconds = nil
    if match.phase == "her_turn" then
        seconds = math.max(0, math.ceil(Match.HER_TIMEOUT_S - (os.clock() - match.herSince)))
    end
    return {
        role = match.role, phase = match.phase, bout = match.bout,
        lives = { human = match.lives.human, goddess = match.lives.goddess },
        result = match.result, reason = match.reason, seconds = seconds,
    }
end

function Match.End()
    if match ~= nil then Unhook() end
    match = nil
    Link.Leave()
end

function Match.LastHistory()
    return match ~= nil and match.history or {}
end

function Match.Turns()
    local turns = {}
    if match ~= nil then for n, capture in pairs(match.turns) do turns[n] = capture end end
    return turns
end

return Match

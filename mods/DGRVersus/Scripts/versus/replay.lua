-- Replay: the guest's copy repeats the host's recorded actions (Record's strings), in order. Loading this file has
-- no side effects; it returns the module table. Game thread only; Record must be installed on this copy too.
--
--   Push(action)   queue one action of the host's
--   Tick()         click dialogue on (Actions.Advance), press the first queued action when the game waits for it;
--                  returns the actions this copy's game has done since the last Tick, as { strings } (call it often)
--   Pending()      how many queued actions the game here has not done yet
--   Next()         the first of them, or nil
--   Unexpected()   actions this copy's game did that the host never did (someone clicked here), since the last call
--   Clear()        forget everything (a new bout)
--
-- An action counts as done when this copy's Record sees the game act on it, not when it is pressed: a press the game
-- ignores (too early, during a line of dialogue) is pressed again (Actions retries after a few seconds) instead of
-- being lost. A trick phase can also end here by itself ("skip" with nothing to play) before the host's "skip"
-- arrives; it is kept and matched when that comes.

local Actions = require("versus.actions")
local Record = require("versus.record")

local Replay = {}

local queue = {}      -- the host's actions not done here yet
local early = {}      -- "skip"s done here before the host's arrived
local matched = {}    -- early ones the host's caught up with, for the next Tick to report
local unexpected = {}

local function Arg(action) return tonumber(action:match("%s(%d+)$")) end

local function Press(action)
    local verb = action:match("^(%S+)")
    if action == "drinks play" then return Actions.PlayDrinks() end
    if action == "drinks reroll" then return Actions.RerollDrinks() end
    if action == "rule accept" then return Actions.RuleAccept() end
    if action == "rule change" then return Actions.RuleChange() end
    if action == "skip" then return Actions.SkipTrick() end
    if action == "cancel" then return Actions.CancelTrick() end
    if action == "confirm" then return Actions.ConfirmDiscard() end
    if verb == "trick" then return Actions.PlayTrick(Arg(action)) end
    if verb == "target" then return Actions.TrickTargetPending() and Actions.SelectGlass(Arg(action)) end
    if verb == "glass" then return Actions.GlassPickable() and Actions.SelectGlass(Arg(action)) end
    if verb == "discard" then return Actions.DiscardTrick(Arg(action)) end
    if verb == "undiscard" then return Actions.UndiscardTrick(Arg(action)) end
    error("unknown action: " .. action)
end

local function Match(done)
    for _, action in ipairs(Record.Take()) do
        if queue[1] == action then
            table.remove(queue, 1)
            done[#done + 1] = action
        elseif action == "skip" then
            early[#early + 1] = action
        else
            unexpected[#unexpected + 1] = action
        end
    end
end

function Replay.Push(action)
    if early[1] ~= nil then
        local first = table.remove(early, 1)
        if first == action then
            matched[#matched + 1] = action
            return
        end
        unexpected[#unexpected + 1] = first
    end
    queue[#queue + 1] = action
end

function Replay.Tick()
    local done = matched
    matched = {}
    Actions.Advance()
    Match(done)
    if queue[1] ~= nil then
        Press(queue[1])
        Match(done) -- most actions are recorded inside the press itself
    end
    return done
end

function Replay.Pending()
    return #queue
end

function Replay.Next()
    return queue[1]
end

function Replay.Unexpected()
    local list = unexpected
    unexpected = {}
    return list
end

function Replay.Clear()
    queue, early, matched, unexpected = {}, {}, {}, {}
    Record.Take()
end

return Replay

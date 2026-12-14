-- Gate: holds the match where it is (e.g. the guest at a sync point until the host's data arrives).
-- Loading this file has no side effects; it returns the module table. Game thread only.
--
--   Hold(reason, timeoutMs)   hold until Release(reason), at most timeoutMs; holding the same reason again
--                             restarts its timeout. On timeout the hold ends by itself and logs
--                             "gate timeout: <reason>".
--   Release(reason)           end that hold; the match runs again once no reason holds it
--   IsHeld()                  some reason holds the match
--   Ticks()                   how many times the hold loop has run (diagnostics)
--
-- How (docs/findings/phase0.md, "The gate"): the world is paused (SetGamePaused), which stops ability tasks,
-- timers and actor ticks while the UE4SS game-thread loop keeps running. Media players ignore the pause,
-- and a movie reaching its end would move abilities on, so the gate also stops every playing one and
-- restarts it at its own rate on release. While held, a loop puts both back every tick, should the game
-- unpause (its own pause menu) or start a movie.

local Gate = {}

local TICK_MS = 50

local holds = {}       -- reason -> os.clock() deadline (MSVC's clock() is wall time since process start)
local loop = nil       -- the hold loop's handle while it runs
local ticks = 0
local pausedByUs = false
local stoppedMovies = {} -- full name -> { player = UMediaPlayer, rate = number }

local function Valid(o) return o ~= nil and o:IsValid() end

local function Statics() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end

local function WorldContext()
    local pc = FindFirstOf("PlayerController")
    return Valid(pc) and pc or nil
end

local function Apply()
    local ctx = WorldContext()
    if ctx ~= nil and not Statics():IsGamePaused(ctx) then
        Statics():SetGamePaused(ctx, true)
        pausedByUs = true
    end
    for _, player in ipairs(FindAllOf("MediaPlayer") or {}) do
        if Valid(player) and player:IsPlaying() then
            local name = player:GetFullName()
            stoppedMovies[name] = stoppedMovies[name] or { player = player, rate = player:GetRate() }
            player:SetRate(0.0)
        end
    end
end

local function Lift()
    for _, movie in pairs(stoppedMovies) do
        -- a movie the game has since stopped, closed or restarted is the game's business
        if Valid(movie.player) and movie.player:GetRate() == 0.0 and not movie.player:IsClosed() then
            movie.player:SetRate(movie.rate)
        end
    end
    stoppedMovies = {}
    local ctx = WorldContext()
    if pausedByUs and ctx ~= nil then Statics():SetGamePaused(ctx, false) end
    pausedByUs = false
end

-- This UE4SS keeps a LoopInGameThreadWithDelay loop running whatever its callback returns; only
-- CancelDelayedAction ends it.
local function Loop()
    if loop ~= nil then return end
    loop = LoopInGameThreadWithDelay(TICK_MS, function()
        ticks = ticks + 1
        local now = os.clock()
        for reason, deadline in pairs(holds) do
            if now >= deadline then
                holds[reason] = nil
                print("[DGRVersus] gate timeout: " .. reason .. "\n")
            end
        end
        if next(holds) == nil then
            Lift()
            CancelDelayedAction(loop)
            loop = nil
            return
        end
        Apply()
    end)
end

function Gate.Hold(reason, timeoutMs)
    holds[reason] = os.clock() + timeoutMs / 1000
    Apply()
    Loop()
end

function Gate.Release(reason)
    holds[reason] = nil
    if next(holds) == nil then Lift() end
end

function Gate.IsHeld()
    return next(holds) ~= nil
end

function Gate.Ticks() return ticks end

return Gate

-- Trace: records the reflected calls the game makes while a person plays, to find which function each input goes
-- through. Load it into a copy's bridge state:  Trace = dofile([[...\tools\lua\trace.lua]])
-- then Trace.Start(), let the person play, Trace.Dump(path), Trace.Stop().
--
-- Trace.Start() hooks every function of the match state abilities, the glass/selection/script-command classes, the
-- hand/choice widgets and every WB_* widget and state class created while tracing.
-- Trace.Start("random") is for finding where chance enters a bout: it hooks every function of every loaded game
-- class (native /Script/Bacchus and Blueprint /Game/Bacchus, no widgets or anim BPs, plus the ability and actor
-- classes created while tracing) for RANDOM_SCOPE_LIMIT records each, then unhooks it; and the engine's random
-- functions Blueprints call (RANDOM_FUNCTIONS), RANDOM_LIMIT records each, without arguments (a native function
-- called from Blueprint bytecode has not read its arguments yet when the hook fires).
--
-- Hooks on Blueprint functions fire after the function body, on native ones before it, so a BP function is logged
-- after the calls it makes. At most LIMIT records per function, so per-frame calls do not flood the log.
-- Game thread only (RegisterHook / NotifyOnNewObject callbacks).

local Trace = {}

local LIMIT = 40
local RANDOM_SCOPE_LIMIT = 3
local RANDOM_LIMIT = 200

local RANDOM_FUNCTIONS = {
    "/Script/Engine.KismetMathLibrary:RandomBool",
    "/Script/Engine.KismetMathLibrary:RandomBoolWithWeight",
    "/Script/Engine.KismetMathLibrary:RandomInteger",
    "/Script/Engine.KismetMathLibrary:RandomIntegerInRange",
    "/Script/Engine.KismetMathLibrary:RandomInteger64",
    "/Script/Engine.KismetMathLibrary:RandomInteger64InRange",
    "/Script/Engine.KismetMathLibrary:RandomFloat",
    "/Script/Engine.KismetMathLibrary:RandomFloatInRange",
    "/Script/Engine.KismetMathLibrary:RandomUnitVector",
    "/Script/Engine.KismetMathLibrary:RandomRotator",
    "/Script/Engine.KismetMathLibrary:RandomPointInBoundingBox",
    -- Never the wildcard Array_Random / Array_Shuffle: a UE4SS hook breaks their output (the goddess AI then picks
    -- no glass) until the game restarts, even after the hook is removed.
}

local NATIVE_CLASSES = {
    "/Script/Bacchus.BCS_ActorSelectionSubsystem",
    "/Script/Bacchus.BCS_Glass",
    "/Script/Bacchus.BCS_GlassPlacementHandler",
    "/Script/Bacchus.BCS_MainGameStateAbility",
    "/Script/Bacchus.BCS_MainGameSubsystem",
    "/Script/Bacchus.BCS_ChobiCommand_WaitSelectGlass",
    "/Script/Bacchus.BCS_ChobiCommand_WaitChoice",
    "/Script/Bacchus.BCS_ChobiCommand_WaitChoiceWithHelp",
    "/Script/Bacchus.BCS_ChobiCommand_ShowTutorial",
    "/Script/Bacchus.BCS_ChobiCommand_Dialogue",
    "/Script/Bacchus.BCS_ChoiceListWidget",
    "/Script/Bacchus.BCS_HandChoiceWidget",
    "/Script/Bacchus.BCS_HandCardsWidget",
    "/Script/Bacchus.BCS_TrickCardButton",
    "/Script/Bacchus.BCS_TrickListWidget",
    "/Script/Bacchus.BCS_SkipButton",
}

local state = {
    on = false, log = {}, counts = {}, hooks = {}, hooked = {}, seq = 0, notify = false,
    scope = nil,     -- nil or "random"
    byName = {},     -- record name -> index in hooks
    retire = {},     -- names of hooks that used up their records, unhooked by the retire loop
    retiring = false,
}

local function describe(v)
    if type(v) ~= "userdata" then return tostring(v) end
    local ok, s = pcall(function()
        if v.IsValid and v.GetClass and v:IsValid() then
            local id = v:GetFName():ToString():match("_(%d+)$") or v:GetFName():ToString()
            return v:GetClass():GetFName():ToString() .. "#" .. id
        end
        if v.ToString then return '"' .. v:ToString() .. '"' end
        return tostring(v)
    end)
    return ok and s or "?"
end

local function unwrap(p)
    local ok, v = pcall(function() return p:get() end)
    if ok then return v end
    return p
end

local function line(text)
    state.seq = state.seq + 1
    state.log[#state.log + 1] = string.format("%5d %s %s", state.seq, os.date("%X"), text)
end

-- Unhooks the functions that used up their records, outside their own hook callbacks.
local function retire_loop()
    if state.retiring then return end
    state.retiring = true
    LoopInGameThreadWithDelay(100, function()
        for name in pairs(state.retire) do
            local h = state.hooks[state.byName[name] or 0]
            if h and not h.off then
                pcall(UnregisterHook, h[1], h[2], h[3])
                h.off = true
            end
        end
        state.retire = {}
        if not state.on then
            state.retiring = false
            return true
        end
        return false
    end)
end

local function record(spec, ...)
    if not state.on then return end
    local name = spec.name
    local n = (state.counts[name] or 0) + 1
    state.counts[name] = n
    if n > spec.limit then return end
    if n == spec.limit and spec.retire then state.retire[name] = true end
    local args = {}
    if not spec.noargs then
        for i = 2, select("#", ...) do args[#args + 1] = describe(unwrap((select(i, ...)))) end
    end
    line(string.format("%s  %s(%s)", describe(unwrap((select(1, ...)))), name, table.concat(args, ", ")))
end

-- spec: optional { limit = n, noargs = true, retire = true }
local function hook(path, name, spec)
    if state.hooked[path] then return end
    state.hooked[path] = true
    spec = spec or {}
    spec.name = name
    spec.limit = spec.limit or LIMIT
    local ok, pre, post = pcall(RegisterHook, path, function(...) record(spec, ...) end)
    if ok then
        state.hooks[#state.hooks + 1] = { path, pre, post }
        state.byName[name] = #state.hooks
    end
end

-- spec: optional { limit = n, retire = true } for every function of the class
local function hook_class(cls, spec)
    if cls == nil or not cls:IsValid() then return end
    local full = cls:GetFullName():match("^%S+%s+(.+)$")
    local short = cls:GetFName():ToString()
    if state.hooked[full] then return end
    state.hooked[full] = true
    cls:ForEachFunction(function(fn)
        local fname = fn:GetFName():ToString()
        if not fname:find("^ExecuteUbergraph") and not fname:find("__DelegateSignature$") and fname ~= "Tick"
            and fname ~= "ReceiveTick" then
            hook(full .. ":" .. fname, short .. ":" .. fname, spec and { limit = spec.limit, retire = spec.retire })
        end
    end)
end

-- A class the random scope traces: native Bacchus or a Bacchus Blueprint, not a widget or an anim BP.
local function game_class(cls)
    local full = cls:GetFullName()
    if not (full:find(" /Script/Bacchus.", 1, true) or full:find(" /Game/Bacchus/", 1, true)) then return false end
    local short = cls:GetFName():ToString()
    return not short:find("^WB_") and not short:find("^ABP_") and not short:find("Widget")
end

local RANDOM_SCOPE = { limit = RANDOM_SCOPE_LIMIT, retire = true }

local function on_new(obj, kind)
    if not state.on then return end
    local cls = obj:GetClass()
    local name = cls:GetFName():ToString()
    if kind == "game" then
        if state.scope ~= "random" or state.hooked[cls:GetFullName():match("^%S+%s+(.+)$")] or not game_class(cls) then
            return
        end
        line("NEW " .. name)
        hook_class(cls, RANDOM_SCOPE)
        return
    end
    if state.scope == "random" then return end
    if kind == "widget" and not name:find("^WB_") then return end
    line("NEW " .. name)
    hook_class(cls)
end

local function start_random()
    for _, path in ipairs(RANDOM_FUNCTIONS) do
        hook(path, path:match("%.([%w_]+:[%w_]+)$"), { limit = RANDOM_LIMIT, noargs = true })
    end
    -- FindAllOf("Class") finds nothing: class objects are not found as instances, so walk all objects
    local classes = {}
    ForEachUObject(function(o)
        local kind = o:GetClass():GetFName():ToString()
        if (kind == "Class" or kind == "BlueprintGeneratedClass") and game_class(o) then classes[#classes + 1] = o end
    end)
    for _, cls in ipairs(classes) do hook_class(cls, RANDOM_SCOPE) end
    if not state.notifyGame then
        -- cannot be unregistered; gated by state.on and state.scope
        NotifyOnNewObject("/Script/GameplayAbilities.GameplayAbility", function(o) on_new(o, "game") end)
        NotifyOnNewObject("/Script/Engine.Actor", function(o) on_new(o, "game") end)
        state.notifyGame = true
    end
    retire_loop()
end

function Trace.Start(scope)
    state.on = true
    state.scope = scope
    if scope == "random" then
        start_random()
        line("START random hooks=" .. #state.hooks)
        return #state.hooks
    end
    for _, path in ipairs(NATIVE_CLASSES) do hook_class(StaticFindObject(path)) end
    for _, w in ipairs(FindAllOf("UserWidget") or {}) do
        if w:GetClass():GetFName():ToString():find("^WB_") then hook_class(w:GetClass()) end
    end
    for _, a in ipairs(FindAllOf("BCS_MainGameStateAbility") or {}) do hook_class(a:GetClass()) end
    local pc = FindFirstOf("PlayerController")
    if pc and pc:IsValid() then hook_class(pc:GetClass()) end
    if not state.notify then
        -- cannot be unregistered; gated by state.on
        NotifyOnNewObject("/Script/Bacchus.BCS_MainGameStateAbility", function(o) on_new(o, "state") end)
        NotifyOnNewObject("/Script/UMG.UserWidget", function(o) on_new(o, "widget") end)
        state.notify = true
    end
    line("START hooks=" .. #state.hooks)
    return #state.hooks
end

function Trace.Stop()
    state.on = false
    for _, h in ipairs(state.hooks) do
        if not h.off then pcall(UnregisterHook, h[1], h[2], h[3]) end
    end
    local n = #state.hooks
    state.hooks, state.hooked, state.byName, state.retire = {}, {}, {}, {}
    return n
end

-- Starts a new window: clears the log and the per-function counts (hooks retired so far stay off).
function Trace.Clear()
    state.log, state.counts, state.seq = {}, {}, 0
end

function Trace.Count()
    return #state.log
end

function Trace.Dump(path)
    local f = assert(io.open(path, "w"))
    f:write(table.concat(state.log, "\n"), "\n")
    f:close()
    return #state.log
end

return Trace

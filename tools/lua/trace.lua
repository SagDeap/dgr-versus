-- Trace: records the reflected calls the game makes while a person plays, to find which function each input goes
-- through. Load it into a copy's bridge state:  Trace = dofile([[...\tools\lua\trace.lua]])
-- then Trace.Start(), let the person play, Trace.Dump(path), Trace.Stop().
--
-- Hooks every function of the match state abilities, the glass/selection/script-command classes, the hand/choice
-- widgets and every WB_* widget and state class created while tracing. Hooks on Blueprint functions fire after the
-- function body, so a BP function is logged after the calls it makes. At most LIMIT records per function, so
-- per-frame calls do not flood the log. Game thread only (RegisterHook / NotifyOnNewObject callbacks).

local Trace = {}

local LIMIT = 40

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

local state = { on = false, log = {}, counts = {}, hooks = {}, hooked = {}, seq = 0, notify = false }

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

local function record(name, ...)
    if not state.on then return end
    local n = (state.counts[name] or 0) + 1
    state.counts[name] = n
    if n > LIMIT then return end
    local args = {}
    for i = 2, select("#", ...) do args[#args + 1] = describe(unwrap((select(i, ...)))) end
    line(string.format("%s  %s(%s)", describe(unwrap((select(1, ...)))), name, table.concat(args, ", ")))
end

local function hook(path, name)
    if state.hooked[path] then return end
    state.hooked[path] = true
    local ok, pre, post = pcall(RegisterHook, path, function(...) record(name, ...) end)
    if ok then state.hooks[#state.hooks + 1] = { path, pre, post } end
end

local function hook_class(cls)
    if cls == nil or not cls:IsValid() then return end
    local full = cls:GetFullName():match("^%S+%s+(.+)$")
    local short = cls:GetFName():ToString()
    if state.hooked[full] then return end
    state.hooked[full] = true
    cls:ForEachFunction(function(fn)
        local fname = fn:GetFName():ToString()
        if not fname:find("^ExecuteUbergraph") and not fname:find("__DelegateSignature$") and fname ~= "Tick"
            and fname ~= "ReceiveTick" then
            hook(full .. ":" .. fname, short .. ":" .. fname)
        end
    end)
end

local function on_new(obj, kind)
    if not state.on then return end
    local cls = obj:GetClass()
    local name = cls:GetFName():ToString()
    if kind == "widget" and not name:find("^WB_") then return end
    line("NEW " .. name)
    hook_class(cls)
end

function Trace.Start()
    state.on = true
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
    for _, h in ipairs(state.hooks) do pcall(UnregisterHook, h[1], h[2], h[3]) end
    local n = #state.hooks
    state.hooks, state.hooked = {}, {}
    return n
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

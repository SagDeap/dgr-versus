-- DGRBridge: file-based Lua REPL for research and tests, addressed per game copy.
-- Two copies run on one PC under two Steam accounts, so each copy names its files after its Steam
-- profile: bridge\<DGR_InstanceDir(persona)>.in.lua / .out.txt / .alive.json. Files, not folders:
-- plain Lua can only create a folder by spawning cmd, which flashes a console over the game.
-- Put Lua into <name>.in.lua (first line "--#<id>"); it runs on the game thread, and whatever it
-- passes to out(...) lands in <name>.out.txt followed by "--done #<id>--".
-- Globals assigned by snippets persist between calls (shared env).

-- this project's folder: tools/deploy_mods.ps1 writes it into Scripts\project_path.lua next to this file
local BRIDGE_ROOT = require("project_path") .. [[bridge\]]
local ALIVE_EVERY_TICKS = 8 -- 8 x 250 ms = 2 s

local function ReadAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end

local function WriteAll(path, s)
    local f = io.open(path, "wb")
    if not f then return end
    f:write(s)
    f:close()
end

-- ASCII-safe name plus FNV-1a-32 of the raw UTF-8 bytes, so different profiles never share files.
function DGR_InstanceDir(persona)
    local safe = persona:gsub("[^A-Za-z0-9_-]", "_")
    local h = 0x811C9DC5
    for i = 1, #persona do
        h = ((h ~ persona:byte(i)) * 0x01000193) & 0xFFFFFFFF
    end
    return string.format("%s-%08x", safe, h)
end

local function JsonString(s)
    return '"' .. s:gsub('[\\"]', "\\%0"):gsub("%c", " ") .. '"'
end

local env = setmetatable({}, { __index = _G })

local function Run(code)
    local buf = {}
    env.out = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        buf[#buf + 1] = table.concat(parts, "\t")
    end
    local fn, err = load(code, "bridge", "t", env)
    if not fn then return "COMPILE ERROR: " .. tostring(err) end
    local ok, res = pcall(fn)
    if not ok then
        buf[#buf + 1] = "RUNTIME ERROR: " .. tostring(res)
    elseif res ~= nil then
        buf[#buf + 1] = "return: " .. tostring(res)
    end
    return table.concat(buf, "\n")
end

local base = nil -- BRIDGE_ROOT .. <name>, set once the copy knows its Steam profile
local persona = nil
local ticks = 0

local function Bind()
    local ps = FindFirstOf("PlayerState")
    if not ps or not ps:IsValid() then return end
    local name = ps:GetPlayerName():ToString()
    if name == "" then return end
    persona = name
    base = BRIDGE_ROOT .. DGR_InstanceDir(name)
    print("[DGRBridge] bound to " .. base .. ".in.lua\n")
end

-- All Lua in this mod's state must run on the game thread: hooks fire there, and a lua_State
-- touched from two threads at once gets corrupted (that is what crashed the game on 2026-12-12).
-- So poll with LoopInGameThreadWithDelay, never LoopAsync. For the same reason, snippets sent
-- through the bridge should be short queries; long-lived hooks belong in their own mod.
LoopInGameThreadWithDelay(250, function()
    if not base then
        Bind()
        if not base then return false end
    end
    ticks = ticks + 1
    if ticks % ALIVE_EVERY_TICKS == 1 then
        WriteAll(base .. ".alive.json", string.format('{"persona": %s, "dir": %s, "t": %d}',
            JsonString(persona), JsonString(DGR_InstanceDir(persona)), os.time()))
    end
    local code = ReadAll(base .. ".in.lua")
    if code and code ~= "" then
        WriteAll(base .. ".in.lua", "")
        local id = code:match("^%-%-#(%S+)") or "?"
        WriteAll(base .. ".out.txt", Run(code) .. "\n--done #" .. id .. "--\n")
    end
    return false
end)

print("[DGRBridge] waiting for PlayerState to bind\n")

-- DGRBridge: file-based Lua REPL used for research.
-- Put Lua into bridge\in.lua (first line "--#<id>"); it runs on the game thread,
-- and whatever it passes to out(...) lands in bridge\out.txt followed by "--done #<id>--".
-- Globals assigned by snippets persist between calls (shared env).

local BRIDGE_DIR = [[C:\Users\<user>\Documents\multi_fix\bridge\]]
local IN_PATH = BRIDGE_DIR .. "in.lua"
local OUT_PATH = BRIDGE_DIR .. "out.txt"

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

-- All Lua in this mod's state must run on the game thread: hooks fire there, and a lua_State
-- touched from two threads at once gets corrupted (that is what crashed the game on 2026-12-12).
-- So poll with LoopInGameThreadWithDelay, never LoopAsync. For the same reason, snippets sent
-- through the bridge should be short queries; long-lived hooks belong in their own mod.
LoopInGameThreadWithDelay(250, function()
    local code = ReadAll(IN_PATH)
    if code and code ~= "" then
        WriteAll(IN_PATH, "")
        local id = code:match("^%-%-#(%S+)") or "?"
        WriteAll(OUT_PATH, Run(code) .. "\n--done #" .. id .. "--\n")
    end
    return false
end)

print("[DGRBridge] listening on " .. IN_PATH .. "\n")

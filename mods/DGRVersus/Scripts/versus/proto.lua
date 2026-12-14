-- Proto: the text of a DGR Versus message, a kind and its fields separated by tabs. Fields keep their spaces, so a
-- whole action ("glass 2") or snapshot travels as one field. Pure Lua, no game calls.
--
--   Encode(kind, ...)   one message; an error if the kind or a field holds a tab, a newline or a NUL byte
--   Decode(line)        kind, { fields... } (as strings; an empty field stays "")

local Proto = {}

local SEPARATOR = "\t"

local function Checked(value)
    local s = tostring(value)
    if s:find("[\t\n%z]") then error("a message field cannot hold a tab, a newline or a NUL byte: " .. s, 3) end
    return s
end

function Proto.Encode(kind, ...)
    local parts = { Checked(kind) }
    for i = 1, select("#", ...) do parts[#parts + 1] = Checked(select(i, ...)) end
    return table.concat(parts, SEPARATOR)
end

function Proto.Decode(line)
    local parts = {}
    for part in (line .. SEPARATOR):gmatch("(.-)" .. SEPARATOR) do parts[#parts + 1] = part end
    local kind = table.remove(parts, 1)
    return kind, parts
end

return Proto

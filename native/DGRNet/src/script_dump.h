// Blueprint bytecode for tools/bp_dump.py (DGRNet.ScriptHex / DGRNet.NameAt), to read the game's Blueprint logic
// while it runs. Game thread only.
#pragma once

#include <cstdint>
#include <string>

namespace dgr::script
{
    // The raw script bytes of the UFunction at function_path ("/Game/.../GA_X.GA_X_C:Func") as hex.
    auto hex(const std::string& function_path) -> std::string;

    // "object <full name>", "field <name>" or "?" for an address read from a script; the address is checked before
    // anything is read through it.
    auto name_at(uint64_t address) -> std::string;
} // namespace dgr::script

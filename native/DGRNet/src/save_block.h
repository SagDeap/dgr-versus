#pragma once

#include <cstdint>

// Save gate: while blocked, BCS_PlayerProgressSubsystem:AsyncSaveData does nothing, so a PvP match never
// writes a save file. Works by swapping the UFunction's native pointer; every reflected call (Blueprint,
// ProcessEvent) goes through it. UE4SS Lua hooks cannot skip a call, which is why this lives in C++.
// Native code that saves directly never reaches the UFunction, so blocking also turns on the file guard
// (file_guard.h), which keeps every write away from the real save folder.
namespace dgr::saves
{
    // Installs the gate (idempotent). Call once Unreal is initialised. Returns false if the function is missing.
    auto install() -> bool;

    auto set_blocked(bool blocked) -> void;
    auto is_blocked() -> bool;

    // AsyncSaveData calls swallowed by the gate since the game started.
    auto blocked_count() -> int64_t;
} // namespace dgr::saves

#pragma once

#include <cstdint>
#include <string>

// File guard: the backstop of save blocking. Native game code writes save files directly (StartChallengeFromTitle
// writes ChallengeData.sav without going through any UFunction), so blocking UFunctions alone is not enough.
// The guard detours the KernelBase/kernel32 file functions; while redirecting, every write into the game's save
// folder (%LOCALAPPDATA%Low\AllianceArts\PUKEY_GODDESS_SHOT_TRICK) lands in a per-process shadow folder instead
// and reads prefer the shadow copy, so the game sees its own writes but the real save files never change.
// Every file operation on the save folder is also journaled, redirected or not.
namespace dgr::files
{
    // Installs the detours (idempotent). Returns false if the save folder cannot be resolved or a detour fails.
    auto install() -> bool;

    // true: empties the shadow folder, then redirects. false: stops redirecting (the shadow folder stays for inspection).
    auto set_redirecting(bool on) -> void;
    auto is_redirecting() -> bool;

    // File operations sent to the shadow folder since the game started.
    auto redirected_count() -> int64_t;

    // UTF-8, one line per file operation on the save folder: "<op> <path> <details> -> <action> @ <call stack>".
    auto journal() -> std::string;
    auto clear_journal() -> void;

    auto save_dir() -> std::string;
    auto shadow_dir() -> std::string;
} // namespace dgr::files

// Steam lobby and P2P messages for DGR Versus, through the steam_api64.dll the game has already loaded and
// initialised (flat C API, looked up with GetProcAddress, so no Steamworks SDK is needed to build).
// Game thread only: every call also advances the pending Steam requests (no Steam callbacks are registered).
#pragma once

#include <string>
#include <vector>

namespace dgr::net
{
    // This account's Steam ID ("7656..."), or "" when Steam is not up in this process.
    auto my_steam_id() -> std::string;

    // Creates a public two-player lobby tagged with code; lobby() tells when it is ready.
    auto host_lobby(const std::string& code) -> bool;

    // The lobby this copy is in, or "".
    auto lobby() -> std::string;

    // Lobbies tagged with code, as of the last finished search; starts a new search when none is running.
    auto find_lobbies(const std::string& code) -> std::vector<std::string>;

    auto join_lobby(const std::string& lobby_id) -> bool;
    auto leave_lobby() -> void;

    // The other member of the lobby, or "".
    auto peer() -> std::string;

    // Reliable message to the peer on channel 0.
    auto send(const std::string& payload) -> bool;

    // Messages the peer sent since the last call, in order.
    auto poll() -> std::vector<std::string>;

    // The last thing that went wrong, or "".
    auto last_error() -> std::string;
} // namespace dgr::net

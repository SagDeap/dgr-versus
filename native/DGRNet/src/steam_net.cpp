// Steam lobby and P2P messages (see steam_net.h). Signatures and layouts follow Steamworks SDK 1.64's
// steam_api_flat.h, the version the game ships (Engine/Binaries/ThirdParty/Steamworks/Steamv164).
#include "steam_net.h"

#include <cstdint>
#include <cstring>
#include <format>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <Windows.h>

namespace dgr::net
{
    namespace
    {
        using u64 = uint64_t;
        using ApiCall = uint64_t;

        constexpr const char* kProtocol = "1";  // lobbies of other DGR Versus versions are not listed
        constexpr int kLobbyTypePublic = 2;     // ELobbyType; only public lobbies show up in lobby searches
        constexpr int kComparisonEqual = 0;     // ELobbyComparison
        constexpr int kDistanceWorldwide = 3;   // ELobbyDistanceFilter
        constexpr int kResultOK = 1;            // EResult
        constexpr int kEnterSuccess = 1;        // EChatRoomEnterResponse
        constexpr int kSendReliable = 8 | 32;   // Reliable | AutoRestartBrokenSession
        constexpr int kLobbyEnter = 504;        // callback ids: k_iSteamMatchmakingCallbacks + n
        constexpr int kLobbyMatchList = 510;
        constexpr int kLobbyCreated = 513;
        constexpr char kControl = '\x01';       // first byte of messages DGRNet sends itself (never handed to Lua)

        // SteamNetworkingIdentity: 136 bytes, 8-aligned; filled by SteamAPI_SteamNetworkingIdentity_SetSteamID64
        struct Identity
        {
            alignas(8) unsigned char bytes[136]{};
        };

#pragma pack(push, 8)
        struct LobbyCreated
        {
            int result;
            u64 lobby;
        };
        struct LobbyEnter
        {
            u64 lobby;
            uint32_t permissions;
            bool locked;
            uint32_t response;
        };
        struct LobbyMatchList
        {
            uint32_t count;
        };
#pragma pack(pop)

        // SteamNetworkingMessage_t: the data pointer, its size, the connection, then the sender's identity
        constexpr size_t kMessageData = 0;
        constexpr size_t kMessageSize = 8;
        constexpr size_t kMessagePeer = 16;

        struct Api
        {
            void* (*matchmaking)();
            void* (*user)();
            void* (*utils)();
            void* (*messages)();
            ApiCall (*create_lobby)(void*, int, int);
            ApiCall (*join_lobby)(void*, u64);
            void (*leave_lobby)(void*, u64);
            ApiCall (*request_lobby_list)(void*);
            void (*add_string_filter)(void*, const char*, const char*, int);
            void (*add_distance_filter)(void*, int);
            u64 (*lobby_by_index)(void*, int);
            bool (*set_lobby_data)(void*, u64, const char*, const char*);
            int (*member_count)(void*, u64);
            u64 (*member_by_index)(void*, u64, int);
            u64 (*steam_id)(void*);
            bool (*call_completed)(void*, ApiCall, bool*);
            bool (*call_result)(void*, ApiCall, void*, int, int, bool*);
            int (*send_to_user)(void*, const Identity*, const void*, uint32_t, int, int);
            int (*receive_on_channel)(void*, int, void**, int);
            bool (*accept_session)(void*, const Identity*);
            void (*set_steam_id)(Identity*, u64);
            u64 (*get_steam_id)(const Identity*);
            void (*release)(void*);
            bool loaded{};
        };

        template <typename F>
        auto bind(HMODULE module, F& out, const char* name) -> bool
        {
            out = reinterpret_cast<F>(GetProcAddress(module, name));
            return out != nullptr;
        }

        auto api() -> const Api&
        {
            static Api a = [] {
                Api r{};
                auto m = GetModuleHandleW(L"steam_api64.dll");
                if (!m) return r;
                r.loaded = bind(m, r.matchmaking, "SteamAPI_SteamMatchmaking_v009") && bind(m, r.user, "SteamAPI_SteamUser_v023") &&
                           bind(m, r.utils, "SteamAPI_SteamUtils_v010") &&
                           bind(m, r.messages, "SteamAPI_SteamNetworkingMessages_SteamAPI_v002") &&
                           bind(m, r.create_lobby, "SteamAPI_ISteamMatchmaking_CreateLobby") &&
                           bind(m, r.join_lobby, "SteamAPI_ISteamMatchmaking_JoinLobby") &&
                           bind(m, r.leave_lobby, "SteamAPI_ISteamMatchmaking_LeaveLobby") &&
                           bind(m, r.request_lobby_list, "SteamAPI_ISteamMatchmaking_RequestLobbyList") &&
                           bind(m, r.add_string_filter, "SteamAPI_ISteamMatchmaking_AddRequestLobbyListStringFilter") &&
                           bind(m, r.add_distance_filter, "SteamAPI_ISteamMatchmaking_AddRequestLobbyListDistanceFilter") &&
                           bind(m, r.lobby_by_index, "SteamAPI_ISteamMatchmaking_GetLobbyByIndex") &&
                           bind(m, r.set_lobby_data, "SteamAPI_ISteamMatchmaking_SetLobbyData") &&
                           bind(m, r.member_count, "SteamAPI_ISteamMatchmaking_GetNumLobbyMembers") &&
                           bind(m, r.member_by_index, "SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex") &&
                           bind(m, r.steam_id, "SteamAPI_ISteamUser_GetSteamID") &&
                           bind(m, r.call_completed, "SteamAPI_ISteamUtils_IsAPICallCompleted") &&
                           bind(m, r.call_result, "SteamAPI_ISteamUtils_GetAPICallResult") &&
                           bind(m, r.send_to_user, "SteamAPI_ISteamNetworkingMessages_SendMessageToUser") &&
                           bind(m, r.receive_on_channel, "SteamAPI_ISteamNetworkingMessages_ReceiveMessagesOnChannel") &&
                           bind(m, r.accept_session, "SteamAPI_ISteamNetworkingMessages_AcceptSessionWithUser") &&
                           bind(m, r.set_steam_id, "SteamAPI_SteamNetworkingIdentity_SetSteamID64") &&
                           bind(m, r.get_steam_id, "SteamAPI_SteamNetworkingIdentity_GetSteamID64") &&
                           bind(m, r.release, "SteamAPI_SteamNetworkingMessage_t_Release");
                return r;
            }();
            return a;
        }

        struct State
        {
            ApiCall creating{};
            ApiCall joining{};
            ApiCall searching{};
            std::string host_code;   // tag for the lobby being created
            std::string search_code; // tag the running / last search asked for
            std::vector<std::string> found;
            u64 lobby{};
            u64 greeted{}; // the peer DGRNet has sent its first message to (sending accepts the session)
            std::string error;
        };

        auto state() -> State&
        {
            static State s;
            return s;
        }

        auto ready() -> bool
        {
            auto& a = api();
            if (!a.loaded)
            {
                state().error = "steam_api64.dll or one of its functions is missing";
                return false;
            }
            if (!a.matchmaking() || !a.user() || !a.utils() || !a.messages())
            {
                state().error = "Steam is not initialised in this process";
                return false;
            }
            return true;
        }

        // A finished asynchronous Steam call's result, or false while it runs (on failure the call is dropped).
        template <typename T>
        auto take_result(ApiCall& call, int callback_id, T& out, const char* what) -> bool
        {
            if (!call) return false;
            auto& a = api();
            bool failed = false;
            if (!a.call_completed(a.utils(), call, &failed)) return false;
            bool io_failed = false;
            bool ok = !failed && a.call_result(a.utils(), call, &out, sizeof(T), callback_id, &io_failed) && !io_failed;
            call = 0;
            if (!ok) state().error = std::format("{} failed", what);
            return ok;
        }

        auto update() -> void
        {
            auto& s = state();
            auto& a = api();
            if (LobbyCreated created{}; take_result(s.creating, kLobbyCreated, created, "CreateLobby"))
            {
                if (created.result == kResultOK)
                {
                    s.lobby = created.lobby;
                    a.set_lobby_data(a.matchmaking(), s.lobby, "dgr_versus", kProtocol);
                    a.set_lobby_data(a.matchmaking(), s.lobby, "dgr_code", s.host_code.c_str());
                }
                else
                {
                    s.error = std::format("CreateLobby: EResult {}", created.result);
                }
            }
            if (LobbyEnter entered{}; take_result(s.joining, kLobbyEnter, entered, "JoinLobby"))
            {
                if (entered.response == kEnterSuccess) s.lobby = entered.lobby;
                else s.error = std::format("JoinLobby: response {}", entered.response);
            }
            if (LobbyMatchList list{}; take_result(s.searching, kLobbyMatchList, list, "RequestLobbyList"))
            {
                s.found.clear();
                for (uint32_t i = 0; i < list.count; ++i)
                {
                    if (auto id = a.lobby_by_index(a.matchmaking(), static_cast<int>(i))) s.found.push_back(std::to_string(id));
                }
            }
        }

        auto peer_id() -> u64
        {
            auto& s = state();
            if (!s.lobby) return 0;
            auto& a = api();
            auto me = a.steam_id(a.user());
            int n = a.member_count(a.matchmaking(), s.lobby);
            for (int i = 0; i < n; ++i)
            {
                auto member = a.member_by_index(a.matchmaking(), s.lobby, i);
                if (member && member != me) return member;
            }
            return 0;
        }

        auto send_raw(u64 to, const std::string& payload) -> bool
        {
            auto& a = api();
            Identity id;
            a.set_steam_id(&id, to);
            int result = a.send_to_user(a.messages(), &id, payload.data(), static_cast<uint32_t>(payload.size()), kSendReliable, 0);
            if (result != kResultOK) state().error = std::format("SendMessageToUser: EResult {}", result);
            return result == kResultOK;
        }

        auto parse_id(const std::string& text) -> u64
        {
            try
            {
                return std::stoull(text);
            }
            catch (...)
            {
                return 0;
            }
        }
    } // namespace

    auto my_steam_id() -> std::string
    {
        if (!ready()) return {};
        auto& a = api();
        return std::to_string(a.steam_id(a.user()));
    }

    auto host_lobby(const std::string& code) -> bool
    {
        if (!ready()) return false;
        leave_lobby();
        auto& s = state();
        auto& a = api();
        s.host_code = code;
        s.creating = a.create_lobby(a.matchmaking(), kLobbyTypePublic, 2);
        return s.creating != 0;
    }

    auto lobby() -> std::string
    {
        if (!ready()) return {};
        update();
        auto& s = state();
        return s.lobby ? std::to_string(s.lobby) : std::string{};
    }

    auto find_lobbies(const std::string& code) -> std::vector<std::string>
    {
        if (!ready()) return {};
        update();
        auto& s = state();
        auto& a = api();
        std::vector<std::string> result = s.search_code == code ? s.found : std::vector<std::string>{};
        if (!s.searching)
        {
            // filters apply to the next RequestLobbyList only
            a.add_string_filter(a.matchmaking(), "dgr_versus", kProtocol, kComparisonEqual);
            a.add_string_filter(a.matchmaking(), "dgr_code", code.c_str(), kComparisonEqual);
            a.add_distance_filter(a.matchmaking(), kDistanceWorldwide);
            if (s.search_code != code) s.found.clear();
            s.search_code = code;
            s.searching = a.request_lobby_list(a.matchmaking());
        }
        return result;
    }

    auto join_lobby(const std::string& lobby_id) -> bool
    {
        if (!ready()) return false;
        auto id = parse_id(lobby_id);
        if (!id) return false;
        leave_lobby();
        auto& s = state();
        auto& a = api();
        s.joining = a.join_lobby(a.matchmaking(), id);
        return s.joining != 0;
    }

    auto leave_lobby() -> void
    {
        if (!ready()) return;
        auto& s = state();
        auto& a = api();
        if (s.lobby) a.leave_lobby(a.matchmaking(), s.lobby);
        s.lobby = 0;
        s.greeted = 0;
        s.creating = 0;
        s.joining = 0;
    }

    auto peer() -> std::string
    {
        if (!ready()) return {};
        update();
        auto id = peer_id();
        return id ? std::to_string(id) : std::string{};
    }

    auto send(const std::string& payload) -> bool
    {
        if (!ready()) return false;
        update();
        auto to = peer_id();
        if (!to)
        {
            state().error = "no peer in the lobby";
            return false;
        }
        return send_raw(to, payload);
    }

    auto poll() -> std::vector<std::string>
    {
        std::vector<std::string> out;
        if (!ready()) return out;
        update();
        auto& s = state();
        auto& a = api();
        auto from = peer_id();
        if (from)
        {
            // Sending to a user accepts a session they open; the first message opens ours. Both copies poll, so both
            // sessions are up before either side's payloads matter. Only the lobby peer's session is accepted.
            if (s.greeted != from && send_raw(from, std::string{kControl} + "hello")) s.greeted = from;
            Identity id;
            a.set_steam_id(&id, from);
            a.accept_session(a.messages(), &id);
        }
        void* batch[32];
        for (;;)
        {
            int n = a.receive_on_channel(a.messages(), 0, batch, 32);
            for (int i = 0; i < n; ++i)
            {
                auto msg = static_cast<unsigned char*>(batch[i]);
                auto data = *reinterpret_cast<const char**>(msg + kMessageData);
                auto size = *reinterpret_cast<int*>(msg + kMessageSize);
                auto sender = a.get_steam_id(reinterpret_cast<const Identity*>(msg + kMessagePeer));
                if (sender == from && size > 0 && data[0] != kControl) out.emplace_back(data, static_cast<size_t>(size));
                a.release(msg);
            }
            if (n < 32) break;
        }
        return out;
    }

    auto last_error() -> std::string
    {
        return state().error;
    }
} // namespace dgr::net

// DGRNet: the C++ side of DGR Versus. Exposes a global Lua table `DGRNet` to every Lua mod.
#include <DynamicOutput/DynamicOutput.hpp>
#include <LuaMadeSimple/LuaMadeSimple.hpp>
#include <Mod/CppUserModBase.hpp>

#include <Windows.h>

#include <cstdlib>

#include "file_guard.h"
#include "save_block.h"
#include "script_dump.h"
#include "steam_net.h"

using namespace RC;

namespace
{
    constexpr const char* kVersion = "0.1.0";
    constexpr const char* kUE4SSCommit = "69732ea2";

    // Both save layers went in at startup. BlockSaves only sets a flag, so without them a "blocked" run would still
    // write the game's saves.
    bool g_guard_ready = false;

    // Steam IDs travel as decimal strings (Lua integers are signed 64-bit); "" from steam_net becomes nil.
    auto set_id(const LuaMadeSimple::Lua& l, const std::string& id) -> int
    {
        if (id.empty()) l.set_nil();
        else l.set_string(id);
        return 1;
    }

    auto set_strings(const LuaMadeSimple::Lua& l, const std::vector<std::string>& items) -> int
    {
        auto table = l.prepare_new_table();
        for (size_t i = 0; i < items.size(); ++i) table.add_pair(static_cast<int>(i + 1), items[i].c_str());
        return 1;
    }
} // namespace

class DGRNet : public CppUserModBase
{
  public:
    DGRNet() : CppUserModBase()
    {
        ModName = STR("DGRNet");
        ModVersion = STR("0.1.0");
        ModDescription = STR("Drunken Goddess Reflux PvP: networking and save blocking");
        ModAuthors = STR("DGR Versus");

        // UE4SS hot reload (Ctrl+R) frees C++ mod DLLs, but the AsyncSaveData swap and the file detours point into
        // this one, and a save block must hold through a reload. Pinned, the DLL stays loaded: its state carries over
        // to the next mod instance and the install() calls become no-ops.
        HMODULE self{};
        GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                           reinterpret_cast<LPCWSTR>(&kVersion),
                           &self);
    }

    auto on_unreal_init() -> void override
    {
        const bool gate = dgr::saves::install();
        const bool files = dgr::files::install();
        g_guard_ready = gate && files;
    }

    auto on_lua_start(StringViewType mod_name,
                      LuaMadeSimple::Lua& lua,
                      LuaMadeSimple::Lua& main_lua,
                      LuaMadeSimple::Lua& async_lua,
                      LuaMadeSimple::Lua* hook_lua) -> void override
    {
        auto table = lua.prepare_new_table();
        // module-style table: functions are called as DGRNet.X(...), with no self userdata in param #1
        table.set_has_userdata(false);
        table.add_pair("Version", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_string(kVersion);
            return 1;
        });
        table.add_pair("UE4SSCommit", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_string(kUE4SSCommit);
            return 1;
        });
        table.add_pair("BlockSaves", [](const LuaMadeSimple::Lua& l) -> int {
            dgr::saves::set_blocked(l.get_bool());
            return 0;
        });
        table.add_pair("SavesBlocked", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_bool(dgr::saves::is_blocked());
            return 1;
        });
        table.add_pair("SaveGuardReady", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_bool(g_guard_ready);
            return 1;
        });
        table.add_pair("BlockedSaves", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_integer(dgr::saves::blocked_count());
            return 1;
        });
        table.add_pair("RedirectedFiles", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_integer(dgr::files::redirected_count());
            return 1;
        });
        table.add_pair("FileJournal", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_string(dgr::files::journal());
            return 1;
        });
        table.add_pair("ClearFileJournal", [](const LuaMadeSimple::Lua& l) -> int {
            dgr::files::clear_journal();
            return 0;
        });
        table.add_pair("SaveDir", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_string(dgr::files::save_dir());
            return 1;
        });
        table.add_pair("ShadowDir", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_string(dgr::files::shadow_dir());
            return 1;
        });
        // The game draws its chance from the CRT's rand(): it imports rand/srand from the dynamic UCRT, as this DLL
        // does, and the UCRT keeps the rand state per thread. Called on the game thread (any Lua hook), this seeds
        // the game's next draws there; NextRandom() takes one draw from the same state.
        table.add_pair("SeedRandom", [](const LuaMadeSimple::Lua& l) -> int {
            std::srand(static_cast<unsigned int>(l.get_integer()));
            return 0;
        });
        table.add_pair("NextRandom", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_integer(std::rand());
            return 1;
        });
        // Blueprint bytecode for tools/bp_dump.py, to read how the game decides something (its Blueprint assets are not
        // unpacked anywhere else). NameAt takes the address as a decimal or 0x string (Lua integers are signed).
        table.add_pair("NameAt", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_string(dgr::script::name_at(std::stoull(std::string{l.get_string()}, nullptr, 0)));
            return 1;
        });
        table.add_pair("ScriptHex", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_string(dgr::script::hex(std::string{l.get_string()}));
            return 1;
        });
        // Steam lobby and P2P messages (steam_net.h); a lobby is found by the code its host tags it with.
        table.add_pair("MySteamId", [](const LuaMadeSimple::Lua& l) -> int {
            return set_id(l, dgr::net::my_steam_id());
        });
        table.add_pair("HostLobby", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_bool(dgr::net::host_lobby(std::string{l.get_string()}));
            return 1;
        });
        table.add_pair("Lobby", [](const LuaMadeSimple::Lua& l) -> int {
            return set_id(l, dgr::net::lobby());
        });
        table.add_pair("FindLobbies", [](const LuaMadeSimple::Lua& l) -> int {
            return set_strings(l, dgr::net::find_lobbies(std::string{l.get_string()}));
        });
        table.add_pair("JoinLobby", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_bool(dgr::net::join_lobby(std::string{l.get_string()}));
            return 1;
        });
        table.add_pair("LeaveLobby", [](const LuaMadeSimple::Lua& l) -> int {
            dgr::net::leave_lobby();
            return 0;
        });
        table.add_pair("Peer", [](const LuaMadeSimple::Lua& l) -> int {
            return set_id(l, dgr::net::peer());
        });
        table.add_pair("Send", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_bool(dgr::net::send(std::string{l.get_string()}));
            return 1;
        });
        table.add_pair("Poll", [](const LuaMadeSimple::Lua& l) -> int {
            return set_strings(l, dgr::net::poll());
        });
        table.add_pair("NetError", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_string(dgr::net::last_error());
            return 1;
        });
        table.make_global("DGRNet");
    }
};

#define DGRNET_API __declspec(dllexport)
extern "C"
{
    DGRNET_API RC::CppUserModBase* start_mod()
    {
        return new DGRNet();
    }

    DGRNET_API void uninstall_mod(RC::CppUserModBase* mod)
    {
        delete mod;
    }
}

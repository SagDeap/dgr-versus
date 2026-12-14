#include "file_guard.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <Windows.h>
#include <ShlObj.h>

#include <algorithm>
#include <atomic>
#include <deque>
#include <filesystem>
#include <format>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <vector>

#include <DynamicOutput/DynamicOutput.hpp>
#include <polyhook2/Detour/x64Detour.hpp>

using namespace RC;

namespace dgr::files
{
    namespace
    {
        constexpr size_t kJournalLines = 500;

        std::wstring g_save_dir;   // normalized (see normalize), ends with a backslash
        std::wstring g_shadow_dir; // ends with a backslash
        HMODULE g_self = nullptr;
        std::atomic<bool> g_on{false};
        std::atomic<int64_t> g_redirected{0};

        std::mutex g_mutex; // guards g_journal and g_deleted
        std::deque<std::string> g_journal;
        std::set<std::wstring> g_deleted; // save-folder files (relative) the game deleted or moved away while redirecting

        // File calls nested inside a hook (ours, or the hooked function's own) pass straight through.
        thread_local int t_depth = 0;
        struct Nested
        {
            Nested() { ++t_depth; }
            ~Nested() { --t_depth; }
        };

        // Trampolines to the original functions.
        uint64_t g_create_file_w = 0;
        uint64_t g_create_file_2 = 0;
        uint64_t g_delete_file_w = 0;
        uint64_t g_move_file_ex_w = 0;
        uint64_t g_move_file_with_progress_w = 0;
        uint64_t g_replace_file_w_base = 0;
        uint64_t g_move_file_w_k32 = 0;
        uint64_t g_replace_file_w_k32 = 0;
        std::vector<std::unique_ptr<PLH::x64Detour>> g_detours;
        bool g_all_detoured = false; // every target got its detour (install's answer, also on a repeat call)

        auto utf8(std::wstring_view text) -> std::string
        {
            if (text.empty())
            {
                return {};
            }
            int size = WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
            std::string out(size, '\0');
            WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), size, nullptr, nullptr);
            return out;
        }

        auto utf8(const wchar_t* text) -> std::string
        {
            return text ? utf8(std::wstring_view{text}) : std::string{"(null)"};
        }

        // Absolute, lower-case, backslashes, no \\?\ prefix. Empty if the path cannot be resolved.
        auto normalize(const wchar_t* path) -> std::wstring
        {
            if (!path || !*path)
            {
                return {};
            }
            std::wstring p = path;
            if (p.starts_with(LR"(\\?\)"))
            {
                p.erase(0, 4);
            }
            std::replace(p.begin(), p.end(), L'/', L'\\');
            wchar_t buffer[2048];
            DWORD size = GetFullPathNameW(p.c_str(), static_cast<DWORD>(std::size(buffer)), buffer, nullptr);
            if (size == 0 || size >= std::size(buffer))
            {
                return {};
            }
            CharLowerBuffW(buffer, size);
            return {buffer, size};
        }

        // The path relative to the save folder, if it is inside it.
        auto in_save_dir(const wchar_t* path) -> std::optional<std::wstring>
        {
            if (!path || g_save_dir.empty())
            {
                return std::nullopt;
            }
            auto full = normalize(path);
            if (full.size() <= g_save_dir.size() || !full.starts_with(g_save_dir))
            {
                return std::nullopt;
            }
            return full.substr(g_save_dir.size());
        }

        auto call_stack() -> std::string
        {
            void* frames[16];
            USHORT count = RtlCaptureStackBackTrace(1, static_cast<DWORD>(std::size(frames)), frames, nullptr);
            std::string out;
            int shown = 0;
            for (USHORT i = 0; i < count && shown < 8; ++i)
            {
                HMODULE module = nullptr;
                GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                                   static_cast<LPCWSTR>(frames[i]),
                                   &module);
                if (module == g_self)
                {
                    continue;
                }
                wchar_t name[MAX_PATH] = L"?";
                if (module)
                {
                    GetModuleFileNameW(module, name, MAX_PATH);
                }
                out += std::format("{}{}+0x{:x}",
                                   shown++ ? " < " : "",
                                   utf8(std::filesystem::path(name).filename().wstring()),
                                   reinterpret_cast<uintptr_t>(frames[i]) - reinterpret_cast<uintptr_t>(module));
            }
            return out;
        }

        auto note(std::string line) -> void
        {
            line += " @ " + call_stack();
            std::lock_guard lock(g_mutex);
            g_journal.push_back(std::move(line));
            if (g_journal.size() > kJournalLines)
            {
                g_journal.pop_front();
            }
        }

        auto exists(const std::wstring& path) -> bool
        {
            return GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
        }

        auto is_deleted(const std::wstring& rel) -> bool
        {
            std::lock_guard lock(g_mutex);
            return g_deleted.contains(rel);
        }

        auto set_deleted(const std::wstring& rel, bool deleted) -> void
        {
            std::lock_guard lock(g_mutex);
            if (deleted)
            {
                g_deleted.insert(rel);
            }
            else
            {
                g_deleted.erase(rel);
            }
        }

        // The shadow path of a save-folder file, with its parent folders created.
        auto shadow_path(const std::wstring& rel) -> std::wstring
        {
            auto path = g_shadow_dir + rel;
            std::error_code error;
            std::filesystem::create_directories(std::filesystem::path(path).parent_path(), error);
            return path;
        }

        // The shadow copy of a save-folder file the game is about to modify or move: copied from the real folder on
        // first use, so the real file stays as it is.
        auto shadow_copy(const std::wstring& rel, const wchar_t* real) -> std::wstring
        {
            auto shadow = shadow_path(rel);
            if (!exists(shadow) && !is_deleted(rel) && exists(real))
            {
                CopyFileW(real, shadow.c_str(), TRUE);
            }
            return shadow;
        }

        // Where a read of a save-folder file goes: the game's own writes come first, deleted files stay deleted.
        auto read_path(const std::wstring& rel, const wchar_t* real) -> std::wstring
        {
            auto shadow = g_shadow_dir + rel;
            return exists(shadow) || is_deleted(rel) ? shadow : std::wstring{real};
        }

        auto wants_write(DWORD access, DWORD disposition, DWORD flags) -> bool
        {
            constexpr DWORD kWriteAccess = GENERIC_WRITE | GENERIC_ALL | MAXIMUM_ALLOWED | FILE_WRITE_DATA | FILE_APPEND_DATA |
                                           FILE_WRITE_EA | FILE_WRITE_ATTRIBUTES | DELETE | WRITE_DAC | WRITE_OWNER;
            return (access & kWriteAccess) || disposition == CREATE_ALWAYS || disposition == CREATE_NEW ||
                   disposition == TRUNCATE_EXISTING || (flags & FILE_FLAG_DELETE_ON_CLOSE);
        }

        // Where an open of a save-folder file goes while redirecting.
        auto open_target(const std::wstring& rel, const wchar_t* real, DWORD access, DWORD disposition, DWORD flags) -> std::wstring
        {
            if (!wants_write(access, disposition, flags))
            {
                return read_path(rel, real);
            }
            bool keeps_content = disposition == OPEN_EXISTING || disposition == OPEN_ALWAYS;
            auto target = keeps_content ? shadow_copy(rel, real) : shadow_path(rel);
            if (disposition == CREATE_ALWAYS || disposition == CREATE_NEW || disposition == OPEN_ALWAYS)
            {
                set_deleted(rel, false);
            }
            return target;
        }

        auto where(const std::wstring& target, const wchar_t* real) -> const char*
        {
            return target == real ? "real" : "SHADOW";
        }

        template <typename Open>
        auto guarded_open(const char* op, LPCWSTR name, DWORD access, DWORD disposition, DWORD flags, Open open) -> HANDLE
        {
            auto rel = in_save_dir(name);
            if (!rel)
            {
                return open(name);
            }
            std::wstring target = g_on.load() ? open_target(*rel, name, access, disposition, flags) : std::wstring{name};
            HANDLE handle = open(target.c_str());
            DWORD error = GetLastError();
            if (target != name)
            {
                g_redirected.fetch_add(1);
            }
            note(std::format("{} {} access=0x{:x} disp={} flags=0x{:x} -> {} ({})",
                             op,
                             utf8(name),
                             access,
                             disposition,
                             flags,
                             where(target, name),
                             handle == INVALID_HANDLE_VALUE ? std::format("error {}", error) : std::string{"ok"}));
            SetLastError(error);
            return handle;
        }

        HANDLE WINAPI hook_create_file_w(LPCWSTR name, DWORD access, DWORD share, LPSECURITY_ATTRIBUTES security, DWORD disposition,
                                         DWORD flags, HANDLE template_file)
        {
            auto original = PLH::FnCast(g_create_file_w, &CreateFileW);
            if (t_depth > 0)
            {
                return original(name, access, share, security, disposition, flags, template_file);
            }
            Nested nested;
            return guarded_open("CreateFileW", name, access, disposition, flags, [&](LPCWSTR path) {
                return original(path, access, share, security, disposition, flags, template_file);
            });
        }

        HANDLE WINAPI hook_create_file_2(LPCWSTR name, DWORD access, DWORD share, DWORD disposition,
                                         LPCREATEFILE2_EXTENDED_PARAMETERS parameters)
        {
            auto original = PLH::FnCast(g_create_file_2, &CreateFile2);
            if (t_depth > 0)
            {
                return original(name, access, share, disposition, parameters);
            }
            Nested nested;
            DWORD flags = parameters ? parameters->dwFileFlags : 0;
            return guarded_open("CreateFile2", name, access, disposition, flags, [&](LPCWSTR path) {
                return original(path, access, share, disposition, parameters);
            });
        }

        BOOL WINAPI hook_delete_file_w(LPCWSTR name)
        {
            auto original = PLH::FnCast(g_delete_file_w, &DeleteFileW);
            if (t_depth > 0)
            {
                return original(name);
            }
            Nested nested;
            auto rel = in_save_dir(name);
            if (!rel)
            {
                return original(name);
            }
            if (!g_on.load())
            {
                BOOL ok = original(name);
                note(std::format("DeleteFileW {} -> real ({})", utf8(name), ok ? "ok" : "failed"));
                return ok;
            }
            bool existed = exists(read_path(*rel, name));
            auto shadow = g_shadow_dir + *rel;
            if (exists(shadow))
            {
                original(shadow.c_str());
            }
            set_deleted(*rel, true);
            g_redirected.fetch_add(1);
            note(std::format("DeleteFileW {} -> SHADOW ({})", utf8(name), existed ? "ok" : "not found"));
            if (!existed)
            {
                SetLastError(ERROR_FILE_NOT_FOUND);
                return FALSE;
            }
            return TRUE;
        }

        // A move or rename touching the save folder. While redirecting, the source comes from the shadow folder (a real
        // save file is copied there first) and a destination in the save folder goes to the shadow folder.
        template <typename Move>
        auto guarded_move(const char* op, LPCWSTR from, LPCWSTR to, DWORD flags, Move move) -> BOOL
        {
            auto from_rel = in_save_dir(from);
            auto to_rel = in_save_dir(to);
            if (!from_rel && !to_rel)
            {
                return move(from, to);
            }
            std::wstring from_target = from ? from : L"";
            std::wstring to_target = to ? to : L"";
            bool shadow = g_on.load();
            if (shadow)
            {
                if (from_rel)
                {
                    from_target = shadow_copy(*from_rel, from);
                }
                if (to_rel)
                {
                    to_target = shadow_path(*to_rel);
                }
            }
            BOOL ok = move(from_target.c_str(), to ? to_target.c_str() : nullptr);
            DWORD error = GetLastError();
            if (shadow && ok)
            {
                if (from_rel)
                {
                    set_deleted(*from_rel, true);
                }
                if (to_rel)
                {
                    set_deleted(*to_rel, false);
                }
                g_redirected.fetch_add(1);
            }
            note(std::format("{} {} => {} flags=0x{:x} -> {} ({})",
                             op,
                             utf8(from),
                             utf8(to),
                             flags,
                             shadow ? "SHADOW" : "real",
                             ok ? std::string{"ok"} : std::format("error {}", error)));
            SetLastError(error);
            return ok;
        }

        BOOL WINAPI hook_move_file_ex_w(LPCWSTR from, LPCWSTR to, DWORD flags)
        {
            auto original = PLH::FnCast(g_move_file_ex_w, &MoveFileExW);
            if (t_depth > 0)
            {
                return original(from, to, flags);
            }
            Nested nested;
            return guarded_move("MoveFileExW", from, to, flags, [&](LPCWSTR a, LPCWSTR b) { return original(a, b, flags); });
        }

        BOOL WINAPI hook_move_file_with_progress_w(LPCWSTR from, LPCWSTR to, LPPROGRESS_ROUTINE progress, LPVOID data, DWORD flags)
        {
            auto original = PLH::FnCast(g_move_file_with_progress_w, &MoveFileWithProgressW);
            if (t_depth > 0)
            {
                return original(from, to, progress, data, flags);
            }
            Nested nested;
            return guarded_move("MoveFileWithProgressW", from, to, flags, [&](LPCWSTR a, LPCWSTR b) {
                return original(a, b, progress, data, flags);
            });
        }

        BOOL WINAPI hook_move_file_w_k32(LPCWSTR from, LPCWSTR to)
        {
            auto original = PLH::FnCast(g_move_file_w_k32, &MoveFileW);
            if (t_depth > 0)
            {
                return original(from, to);
            }
            Nested nested;
            return guarded_move("MoveFileW", from, to, 0, [&](LPCWSTR a, LPCWSTR b) { return original(a, b); });
        }

        // ReplaceFileW: `replacement` takes the place of `replaced`, which optionally moves to `backup`.
        auto guarded_replace(uint64_t trampoline, LPCWSTR replaced, LPCWSTR replacement, LPCWSTR backup, DWORD flags,
                             LPVOID exclude, LPVOID reserved) -> BOOL
        {
            auto original = PLH::FnCast(trampoline, &ReplaceFileW);
            if (t_depth > 0)
            {
                return original(replaced, replacement, backup, flags, exclude, reserved);
            }
            Nested nested;
            auto replaced_rel = in_save_dir(replaced);
            auto replacement_rel = in_save_dir(replacement);
            auto backup_rel = in_save_dir(backup);
            if (!replaced_rel && !replacement_rel && !backup_rel)
            {
                return original(replaced, replacement, backup, flags, exclude, reserved);
            }
            std::wstring replaced_target = replaced ? replaced : L"";
            std::wstring replacement_target = replacement ? replacement : L"";
            std::wstring backup_target = backup ? backup : L"";
            bool shadow = g_on.load();
            if (shadow)
            {
                if (replaced_rel)
                {
                    replaced_target = shadow_copy(*replaced_rel, replaced);
                }
                if (replacement_rel)
                {
                    replacement_target = shadow_copy(*replacement_rel, replacement);
                }
                if (backup_rel)
                {
                    backup_target = shadow_path(*backup_rel);
                }
            }
            BOOL ok = original(replaced_target.c_str(),
                               replacement_target.c_str(),
                               backup ? backup_target.c_str() : nullptr,
                               flags,
                               exclude,
                               reserved);
            DWORD error = GetLastError();
            if (shadow && ok)
            {
                if (replacement_rel)
                {
                    set_deleted(*replacement_rel, true);
                }
                if (replaced_rel)
                {
                    set_deleted(*replaced_rel, false);
                }
                if (backup_rel)
                {
                    set_deleted(*backup_rel, false);
                }
                g_redirected.fetch_add(1);
            }
            note(std::format("ReplaceFileW {} <= {} backup={} -> {} ({})",
                             utf8(replaced),
                             utf8(replacement),
                             utf8(backup),
                             shadow ? "SHADOW" : "real",
                             ok ? std::string{"ok"} : std::format("error {}", error)));
            SetLastError(error);
            return ok;
        }

        BOOL WINAPI hook_replace_file_w_base(LPCWSTR replaced, LPCWSTR replacement, LPCWSTR backup, DWORD flags, LPVOID exclude,
                                             LPVOID reserved)
        {
            return guarded_replace(g_replace_file_w_base, replaced, replacement, backup, flags, exclude, reserved);
        }

        BOOL WINAPI hook_replace_file_w_k32(LPCWSTR replaced, LPCWSTR replacement, LPCWSTR backup, DWORD flags, LPVOID exclude,
                                            LPVOID reserved)
        {
            return guarded_replace(g_replace_file_w_k32, replaced, replacement, backup, flags, exclude, reserved);
        }
    } // namespace

    auto install() -> bool
    {
        if (!g_detours.empty())
        {
            return g_all_detoured;
        }
        PWSTR local_low = nullptr;
        if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppDataLow, 0, nullptr, &local_low)))
        {
            Output::send<LogLevel::Error>(STR("[DGRNet] LocalLow folder not found, the save folder is not guarded\n"));
            return false;
        }
        std::wstring save_dir = std::wstring{local_low} + LR"(\AllianceArts\PUKEY_GODDESS_SHOT_TRICK\)";
        CoTaskMemFree(local_low);
        g_save_dir = normalize(save_dir.c_str());
        wchar_t temp[MAX_PATH + 1];
        GetTempPathW(MAX_PATH + 1, temp);
        g_shadow_dir = std::format(LR"({}DGRVersus\shadow-{}\)", temp, GetCurrentProcessId());
        GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                           reinterpret_cast<LPCWSTR>(&install),
                           &g_self);

        struct Target
        {
            const wchar_t* module;
            const char* name;
            void* hook;
            uint64_t* trampoline;
        };
        const Target targets[] = {
                {L"kernelbase.dll", "CreateFileW", reinterpret_cast<void*>(&hook_create_file_w), &g_create_file_w},
                {L"kernelbase.dll", "CreateFile2", reinterpret_cast<void*>(&hook_create_file_2), &g_create_file_2},
                {L"kernelbase.dll", "DeleteFileW", reinterpret_cast<void*>(&hook_delete_file_w), &g_delete_file_w},
                {L"kernelbase.dll", "MoveFileExW", reinterpret_cast<void*>(&hook_move_file_ex_w), &g_move_file_ex_w},
                {L"kernelbase.dll", "MoveFileWithProgressW", reinterpret_cast<void*>(&hook_move_file_with_progress_w), &g_move_file_with_progress_w},
                {L"kernelbase.dll", "ReplaceFileW", reinterpret_cast<void*>(&hook_replace_file_w_base), &g_replace_file_w_base},
                {L"kernel32.dll", "MoveFileW", reinterpret_cast<void*>(&hook_move_file_w_k32), &g_move_file_w_k32},
                {L"kernel32.dll", "ReplaceFileW", reinterpret_cast<void*>(&hook_replace_file_w_k32), &g_replace_file_w_k32},
        };
        bool all = true;
        for (const auto& target : targets)
        {
            auto address = GetProcAddress(GetModuleHandleW(target.module), target.name);
            auto detour = address ? std::make_unique<PLH::x64Detour>(reinterpret_cast<uint64_t>(address),
                                                                     reinterpret_cast<uint64_t>(target.hook),
                                                                     target.trampoline)
                                  : nullptr;
            if (!detour || !detour->hook())
            {
                Output::send<LogLevel::Error>(STR("[DGRNet] could not detour {}!{}\n"),
                                              target.module,
                                              std::wstring{target.name, target.name + strlen(target.name)});
                all = false;
                continue;
            }
            g_detours.push_back(std::move(detour));
        }
        Output::send<LogLevel::Verbose>(STR("[DGRNet] save folder guard: {} detours, {} -> {}\n"), g_detours.size(), g_save_dir, g_shadow_dir);
        g_all_detoured = all;
        return all;
    }

    auto set_redirecting(bool on) -> void
    {
        if (on)
        {
            std::error_code error;
            std::filesystem::remove_all(g_shadow_dir, error);
            std::lock_guard lock(g_mutex);
            g_deleted.clear();
        }
        g_on.store(on);
    }

    auto is_redirecting() -> bool
    {
        return g_on.load();
    }

    auto redirected_count() -> int64_t
    {
        return g_redirected.load();
    }

    auto journal() -> std::string
    {
        std::lock_guard lock(g_mutex);
        std::string out;
        for (const auto& line : g_journal)
        {
            out += line;
            out += '\n';
        }
        return out;
    }

    auto clear_journal() -> void
    {
        std::lock_guard lock(g_mutex);
        g_journal.clear();
    }

    auto save_dir() -> std::string
    {
        return utf8(g_save_dir);
    }

    auto shadow_dir() -> std::string
    {
        return utf8(g_shadow_dir);
    }
} // namespace dgr::files

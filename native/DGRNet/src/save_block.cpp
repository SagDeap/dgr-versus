#include "save_block.h"

#include "file_guard.h"

#include <atomic>

#include <DynamicOutput/DynamicOutput.hpp>
#include <Unreal/CoreUObject/UObject/Class.hpp>
#include <Unreal/FFrame.hpp>
#include <Unreal/UObjectGlobals.hpp>

using namespace RC;
using namespace RC::Unreal;

namespace dgr::saves
{
    namespace
    {
        constexpr auto kAsyncSaveData = STR("/Script/Bacchus.BCS_PlayerProgressSubsystem:AsyncSaveData");

        std::atomic<bool> g_blocked{false};
        std::atomic<int64_t> g_blocked_count{0};
        UFunction* g_function = nullptr;
        UnrealScriptFunction g_previous = nullptr;

        void gate(UObject* context, FFrame& stack, void* result)
        {
            if (g_blocked.load())
            {
                // AsyncSaveData takes no parameters: only step past the end-of-params byte when called
                // from Blueprint bytecode, exactly what P_FINISH does in the generated thunk.
                auto& code = stack.Code();
                code += !!code;
                g_blocked_count.fetch_add(1);
                return;
            }
            g_previous(context, stack, result);
        }
    } // namespace

    auto install() -> bool
    {
        if (g_function)
        {
            return true;
        }
        auto* function = UObjectGlobals::StaticFindObject<UFunction*>(nullptr, nullptr, kAsyncSaveData);
        if (!function)
        {
            Output::send<LogLevel::Error>(STR("[DGRNet] {} not found, saves cannot be blocked\n"), kAsyncSaveData);
            return false;
        }
        g_previous = function->GetFuncPtr();
        function->SetFuncPtr(&gate);
        g_function = function;
        Output::send<LogLevel::Verbose>(STR("[DGRNet] save gate installed on {}\n"), kAsyncSaveData);
        return true;
    }

    auto set_blocked(bool blocked) -> void
    {
        g_blocked.store(blocked);
        files::set_redirecting(blocked);
        Output::send<LogLevel::Verbose>(STR("[DGRNet] saves {}\n"), blocked ? STR("blocked") : STR("allowed"));
    }

    auto is_blocked() -> bool
    {
        return g_blocked.load();
    }

    auto blocked_count() -> int64_t
    {
        return g_blocked_count.load();
    }
} // namespace dgr::saves

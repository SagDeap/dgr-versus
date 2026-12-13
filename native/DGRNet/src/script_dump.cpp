// Blueprint bytecode for tools/bp_dump.py, so the game's Blueprint logic can be read without unpacking its assets.
// The walk itself is in Python: here are only the raw bytes and a checked lookup of the addresses inside them.
#include "script_dump.h"

#include <format>

#include <Helpers/String.hpp>
#include <Unreal/CoreUObject/UObject/Class.hpp>
#include <Unreal/CoreUObject/UObject/UnrealType.hpp>
#include <Unreal/UObjectArray.hpp>
#include <Unreal/UObjectGlobals.hpp>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <Windows.h>

namespace dgr::script
{
    using namespace RC;
    using namespace RC::Unreal;

    namespace
    {
        // A misread opcode turns script bytes into a "pointer"; names are only read through pointers that are mapped,
        // registered (objects) or typed like a property (fields), and under SEH, so a bad address gives "?" instead of
        // crashing the game.
        auto readable(const void* p, size_t n) -> bool
        {
            MEMORY_BASIC_INFORMATION info{};
            if (!p || !VirtualQuery(p, &info, sizeof(info))) return false;
            if (info.State != MEM_COMMIT || (info.Protect & (PAGE_NOACCESS | PAGE_GUARD))) return false;
            return reinterpret_cast<uintptr_t>(p) + n <= reinterpret_cast<uintptr_t>(info.BaseAddress) + info.RegionSize;
        }

        using NameFn = void (*)(void* ptr, std::string* out);

        auto guarded(NameFn fn, void* ptr, std::string* out) -> bool
        {
            __try
            {
                fn(ptr, out);
                return true;
            }
            __except (EXCEPTION_EXECUTE_HANDLER)
            {
                return false;
            }
        }

        void object_name(void* p, std::string* out)
        {
            auto o = static_cast<UObject*>(p);
            auto index = o->GetInternalIndex();
            if (index < 0 || index >= UObjectArray::GetNumElements()) return;
            auto item = UObjectArray::IndexToObject(index);
            if (item && item->GetUObject() == o) *out = to_utf8_string(o->GetFullName());
        }

        void field_name(void* p, std::string* out)
        {
            auto cls = *reinterpret_cast<void**>(static_cast<char*>(p) + 8); // FField::ClassPrivate
            if (!readable(cls, 0x10)) return;
            auto f = static_cast<FField*>(p);
            if (!to_utf8_string(f->GetClass().GetName()).ends_with("Property")) return;
            *out = to_utf8_string(f->GetName());
        }

        auto describe(void* p, NameFn fn) -> std::string
        {
            std::string name;
            if (!readable(p, 0x40) || !guarded(fn, p, &name)) return {};
            return name;
        }
    } // namespace

    auto name_at(uint64_t address) -> std::string
    {
        auto p = reinterpret_cast<void*>(address);
        if (auto object = describe(p, &object_name); !object.empty()) return "object " + object;
        if (auto field = describe(p, &field_name); !field.empty()) return "field " + field;
        return "?";
    }

    auto hex(const std::string& function_path) -> std::string
    {
        auto fn = UObjectGlobals::StaticFindObject<UFunction*>(nullptr, nullptr, ensure_str(function_path));
        if (!fn) return "no such function: " + function_path;
        auto& script = fn->GetScript();
        std::string out;
        for (int i = 0; i < script.Num(); ++i) out += std::format("{:02x}", script.GetData()[i]);
        return out;
    }
} // namespace dgr::script

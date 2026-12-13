set(TARGET DGRNet)

add_library(${TARGET} SHARED
    src/dllmain.cpp
    src/save_block.cpp
    src/file_guard.cpp
    src/script_dump.cpp
)

target_include_directories(${TARGET} PRIVATE src)
target_link_libraries(${TARGET} PUBLIC UE4SS)
target_link_libraries(${TARGET} PRIVATE Shell32 User32)

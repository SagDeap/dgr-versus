cmake_minimum_required(VERSION 3.22)
project(DGRNative)

# UE4SS at the exact commit of the installed build (v4.0.0-40-g69732ea2), so the C++ mod ABI matches.
add_subdirectory(third_party/RE-UE4SS)
add_subdirectory(DGRNet)

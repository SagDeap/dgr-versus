# Builds UE4SS (commit 69732ea2, Game__Shipping__Win64) and the DGRNet C++ mod with the VS 2026 Build Tools.
# Output: native\build\...\DGRNet.dll and UE4SS.dll. Log: native\build\build.log
# The compilers write source paths into the DLLs (assert and panic messages, the PDB path), and these DLLs ship in
# the release archive, so the project is built through a drive letter (subst, R: by default) and Cargo keeps its
# own home in the build folder: the DLLs name R:\... instead of this machine's folders.
param([string]$Target = "DGRNet", [string]$Drive = "R:")
# No ErrorActionPreference=Stop: PowerShell 5.1 turns any stderr line of a native tool (vcvars, cmake
# warnings) into a terminating error. Success is judged by exit codes instead.
$project = Split-Path $PSScriptRoot -Parent
$vcvars = "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
$ninja = "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja"

if (Test-Path "$Drive\") { throw "$Drive is taken; pass -Drive with a free letter" }
subst $Drive $project
if ($LASTEXITCODE -ne 0) { throw "subst $Drive failed" }
try {
    # Import the MSVC x64 developer environment into this PowerShell process.
    cmd /c "`"$vcvars`" >nul 2>&1 && set" | ForEach-Object {
        if ($_ -match '^([^=]+)=(.*)$') { [Environment]::SetEnvironmentVariable($matches[1], $matches[2]) }
    }
    $env:PATH = "$ninja;$env:PATH"

    $native = "$Drive\native"
    $build = "$native\build"
    $env:CARGO_HOME = "$build\cargo-home"
    New-Item -ItemType Directory -Force $build | Out-Null
    $log = Join-Path $build "build.log"
    cmake -S $native -B $build -G Ninja -DCMAKE_BUILD_TYPE=Game__Shipping__Win64 *>&1 | Tee-Object -FilePath $log
    if ($LASTEXITCODE -ne 0) { throw "configure failed (see $log)" }
    cmake --build $build --target $Target *>&1 | Tee-Object -FilePath $log -Append
    if ($LASTEXITCODE -ne 0) { throw "build failed (see $log)" }
    Get-ChildItem $build -Recurse -Include "DGRNet.dll", "UE4SS.dll" | ForEach-Object { "{0,12:N0}  {1}" -f $_.Length, $_.FullName }
} finally {
    subst $Drive /D
}

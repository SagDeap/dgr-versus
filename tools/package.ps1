# Builds the Nexus archive dist\DGRVersus-<version>.zip in the game folder's layout: UE4SS (dwmapi.dll and ue4ss\
# with players' settings), DGRNet and DGR Versus, both enabled by enabled.txt. No mods.txt, so a player's other
# UE4SS mods keep their settings; none of the development mods (bridge, match log, probe). Nothing goes into the
# game folder.
# UE4SS.dll is our build of the release's commit 69732ea2, the one DGRNet was tested with: with the stock release's
# DLL DGRNet loads, but the first join after a fresh start failed (docs/findings/phase0.md, "UE4SS for the release").
#   -StockUE4SS   bundle the stock release's UE4SS.dll instead
param([switch]$StockUE4SS)

$ErrorActionPreference = "Stop"
$project = Split-Path $PSScriptRoot -Parent
$link = Get-Content (Join-Path $project "mods\DGRVersus\Scripts\versus\link.lua") -Raw
$version = [regex]::Match($link, 'MOD_VERSION = "([^"]+)"').Groups[1].Value
if (-not $version) { throw "no MOD_VERSION in link.lua" }

$release = Join-Path $project "tools\UE4SS"
$build = Join-Path $project "native\build"
$dist = Join-Path $project "dist"
$stage = Join-Path $dist "stage"
$win64 = Join-Path $stage "PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64"
$ue4ss = Join-Path $win64 "ue4ss"
$mods = Join-Path $ue4ss "Mods"

$core = if ($StockUE4SS) { Get-Item (Join-Path $release "ue4ss\UE4SS.dll") }
        else { Get-ChildItem $build -Recurse -Filter "UE4SS.dll" | Select-Object -First 1 }
$net = Get-ChildItem $build -Recurse -Filter "DGRNet.dll" | Select-Object -First 1
if (-not $core -or -not $net) { throw "build first: tools\build_dgrnet.ps1" }

if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force $mods | Out-Null

Copy-Item (Join-Path $release "dwmapi.dll") $win64
foreach ($item in "LICENSE", "UE4SS_SDK_Backends") { Copy-Item (Join-Path $release "ue4ss\$item") $ue4ss -Recurse }
Copy-Item $core.FullName (Join-Path $ue4ss "UE4SS.dll")

# players' settings: no debug console window, no Ctrl+R reload in the middle of a match
$settings = Get-Content (Join-Path $release "ue4ss\UE4SS-settings.ini") -Raw
foreach ($key in "ConsoleEnabled", "GuiConsoleEnabled", "GuiConsoleVisible", "EnableHotReloadSystem") {
    $settings = [regex]::Replace($settings, "(?m)^$key = \d+", "$key = 0")
}
[IO.File]::WriteAllText((Join-Path $ue4ss "UE4SS-settings.ini"), $settings)

Copy-Item (Join-Path $project "mods\DGRVersus") $mods -Recurse
New-Item -ItemType Directory -Force (Join-Path $mods "DGRNet\dlls") | Out-Null
Copy-Item $net.FullName (Join-Path $mods "DGRNet\dlls\main.dll")
foreach ($mod in "DGRVersus", "DGRNet") {
    New-Item (Join-Path $mods "$mod\enabled.txt") -ItemType File | Out-Null
    Copy-Item (Join-Path $project "LICENSE") (Join-Path $mods "$mod\LICENSE")  # GPL v3 goes with the binaries
}

# entries named with "/", as zip tools expect (the .NET Framework's CreateFromDirectory may write "\")
$zip = Join-Path $dist "DGRVersus-$version.zip"
if (Test-Path $zip) { Remove-Item $zip }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::Open($zip, "Create")
try {
    foreach ($file in Get-ChildItem $stage -Recurse -File) {
        $name = $file.FullName.Substring($stage.Length + 1).Replace('\', '/')
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $name)
    }
} finally {
    $archive.Dispose()
}
Remove-Item $stage -Recurse -Force
"built $zip ($((Get-Item $zip).Length) bytes, UE4SS.dll: $(if ($StockUE4SS) { 'stock' } else { 'our build' }))"

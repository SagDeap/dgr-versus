# Copies our mods into the game's UE4SS Mods folder and enables them in mods.txt.
#   Lua mods:  <project>\mods\<Name>            -> Mods\<Name>
#   C++ mod:   native\build\DGRNet\DGRNet.dll   -> Mods\DGRNet\dlls\main.dll (needs every game copy closed)
# -Native also installs our own UE4SS.dll build (same commit 69732ea2), so the C++ mod ABI matches exactly;
# the original UE4SS.dll stays in tools\_backup\UE4SS.dll.original.
param([switch]$Native)

$project = Split-Path $PSScriptRoot -Parent
$ue4ss = "C:\Program Files (x86)\Steam\steamapps\common\PUKEY_GODDESS_SHOT_TRICK\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\ue4ss"
$gameMods = Join-Path $ue4ss "Mods"
$modsTxt = Join-Path $gameMods "mods.txt"

function Enable-Mod([string]$name) {
    $lines = Get-Content $modsTxt
    if (-not ($lines | Where-Object { $_ -match "^\s*$name\s*:" })) {
        # keep "Keybinds" last, as UE4SS asks
        $i = [Array]::FindIndex([string[]]$lines, [Predicate[string]]{ param($l) $l -match '^; Built-in keybinds' })
        if ($i -lt 0) { $i = $lines.Count }
        $lines = @($lines[0..($i - 1)]) + "$name : 1" + @($lines[$i..($lines.Count - 1)])
        Set-Content $modsTxt $lines -Encoding ascii
    }
}

foreach ($mod in Get-ChildItem (Join-Path $project "mods") -Directory) {
    Copy-Item $mod.FullName $gameMods -Recurse -Force
    Enable-Mod $mod.Name
    "deployed $($mod.Name)"
}

# The development mods write into this project's folder (the bridge's files, the match log); it is not in the
# repository, so they read it from here
foreach ($mod in "DGRBridge", "DGRMatchLog") {
    [IO.File]::WriteAllText((Join-Path $gameMods "$mod\Scripts\project_path.lua"), "return [[$project\]]`n")
}

if ($Native) {
    if (Get-Process "PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping" -ErrorAction SilentlyContinue) {
        throw "close every game copy first: UE4SS.dll and C++ mods are locked while the game runs"
    }
    $build = Join-Path $project "native\build"
    $dll = Get-ChildItem $build -Recurse -Filter "DGRNet.dll" | Select-Object -First 1
    $core = Get-ChildItem $build -Recurse -Filter "UE4SS.dll" | Select-Object -First 1
    if (-not $dll -or -not $core) { throw "build first: tools\build_dgrnet.ps1" }

    $backup = Join-Path $project "tools\_backup\UE4SS.dll.original"
    if (-not (Test-Path $backup)) { Copy-Item (Join-Path $ue4ss "UE4SS.dll") $backup }
    Copy-Item $core.FullName (Join-Path $ue4ss "UE4SS.dll") -Force

    $dlls = Join-Path $gameMods "DGRNet\dlls"
    New-Item -ItemType Directory -Force $dlls | Out-Null
    Copy-Item $dll.FullName (Join-Path $dlls "main.dll") -Force
    Enable-Mod "DGRNet"
    "deployed UE4SS.dll ($($core.Length) bytes) and DGRNet ($($dll.Length) bytes)"
}

# Copies our Lua mods from <project>\mods into the game's UE4SS Mods folder and enables them in mods.txt.
$project = Split-Path $PSScriptRoot -Parent
$gameMods = "C:\Program Files (x86)\Steam\steamapps\common\PUKEY_GODDESS_SHOT_TRICK\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\ue4ss\Mods"
$modsTxt = Join-Path $gameMods "mods.txt"

foreach ($mod in Get-ChildItem (Join-Path $project "mods") -Directory) {
    Copy-Item $mod.FullName $gameMods -Recurse -Force
    $lines = Get-Content $modsTxt
    if (-not ($lines | Where-Object { $_ -match "^\s*$($mod.Name)\s*:" })) {
        # keep "Keybinds" last, as UE4SS asks
        $i = [Array]::FindIndex([string[]]$lines, [Predicate[string]]{ param($l) $l -match '^; Built-in keybinds' })
        if ($i -lt 0) { $i = $lines.Count }
        $lines = @($lines[0..($i - 1)]) + "$($mod.Name) : 1" + @($lines[$i..($lines.Count - 1)])
        Set-Content $modsTxt $lines -Encoding ascii
    }
    "deployed $($mod.Name)"
}

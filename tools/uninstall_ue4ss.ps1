# Removes UE4SS from Drunken Goddess Reflux. UE4SS only adds these two entries; the game's own files are untouched.
# A full copy of the original Win64 folder is kept in tools\_backup\Win64_original.
$w = "C:\Program Files (x86)\Steam\steamapps\common\PUKEY_GODDESS_SHOT_TRICK\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64"
Remove-Item "$w\dwmapi.dll" -ErrorAction SilentlyContinue
Remove-Item "$w\ue4ss" -Recurse -ErrorAction SilentlyContinue
Get-ChildItem $w | Select-Object -ExpandProperty Name

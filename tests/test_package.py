import hashlib
import os
import re
import unittest
import zipfile

from tests import harness

DIST = harness.ROOT / 'dist' / 'DGRVersus-0.0.1.zip'
WIN64 = 'PUKEY_GODDESS_SHOT_TRICK/Binaries/Win64/'
MODS = WIN64 + 'ue4ss/Mods/'


class PackageTest(unittest.TestCase):
    """The Nexus archive: unpacked into the game folder it adds UE4SS, DGRNet and DGR Versus, and nothing of ours
    that is only for development (no game needed)."""

    def test_archive_has_the_mod_and_nothing_else(self):
        zip = zipfile.ZipFile(DIST)
        names = zip.namelist()
        for required in (WIN64 + 'dwmapi.dll', WIN64 + 'ue4ss/UE4SS.dll', WIN64 + 'ue4ss/UE4SS-settings.ini',
                         MODS + 'DGRVersus/Scripts/main.lua', MODS + 'DGRVersus/enabled.txt',
                         MODS + 'DGRNet/dlls/main.dll', MODS + 'DGRNet/enabled.txt'):
            self.assertIn(required, names)
        self.assertFalse([n for n in names if re.search(r'DGRBridge|DGRMatchLog|DGRProbe|mods\.txt$', n)])
        for n in names:
            if n.endswith('.lua'):
                self.assertNotIn('C:\\Users', zip.read(n).decode('utf-8'), n)
        # the version shown in game matches the archive name
        self.assertIn('Link = { PROTOCOL = 1, MOD_VERSION = "0.0.1" }',
                      zip.read(MODS + 'DGRVersus/Scripts/versus/link.lua').decode())

    def test_bundles_the_ue4ss_build_dgrnet_was_tested_with(self):
        # with the stock release DGRNet loads, but the first join after a fresh start failed (phase0.md, "UE4SS for
        # the release"); every bench run used our build of the same commit
        ours = harness.ROOT / 'native' / 'build' / 'Game__Shipping__Win64' / 'bin' / 'UE4SS.dll'
        bundled = zipfile.ZipFile(DIST).read(WIN64 + 'ue4ss/UE4SS.dll')
        self.assertEqual(hashlib.sha256(bundled).hexdigest(), hashlib.sha256(ours.read_bytes()).hexdigest())

    def test_nothing_names_this_machines_user(self):
        # compilers write source paths into the DLLs; tools/build_dgrnet.ps1 builds through a drive letter instead
        user = os.environ['USERNAME'].lower()
        zip = zipfile.ZipFile(DIST)
        found = [n for n in zip.namelist()
                 if user.encode() in zip.read(n).lower() or user.encode('utf-16-le') in zip.read(n).lower()]
        self.assertEqual(found, [])

    def test_our_mods_carry_their_license(self):
        # GPL v3: the license text goes with the binaries
        license_text = (harness.ROOT / 'LICENSE').read_bytes()
        zip = zipfile.ZipFile(DIST)
        for mod in ('DGRVersus', 'DGRNet'):
            self.assertEqual(zip.read(MODS + mod + '/LICENSE'), license_text, mod)

    def test_players_get_no_debug_console(self):
        settings = zipfile.ZipFile(DIST).read(WIN64 + 'ue4ss/UE4SS-settings.ini').decode('utf-8')
        for key in ('ConsoleEnabled', 'GuiConsoleEnabled', 'GuiConsoleVisible'):
            self.assertRegex(settings, rf'(?m)^{key} = 0\s*$', key)


if __name__ == '__main__':
    unittest.main()

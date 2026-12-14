import subprocess
import time
import unittest

from tests import harness

# the bench's guest is the Sandboxie copy (Sandboxie renames the classes of sandboxed windows)
GUEST_WINDOW = 'Sandbox:DefaultBox:UnrealWindow'
LEFT = 'FindFirstOf("BCS_MainGameSubsystem").GlassPlacementHandler:GetGlassLeft()'
# where the left glass is on screen, as fractions of the viewport: across, its location projected; down, the glasses'
# bodies (the camera never moves; the projected location is above the body, at the mark), measured on a screenshot
ON_SCREEN = (f'(function() local pc = FindFirstOf("PlayerController") local p = {{}} '
             f'pc:ProjectWorldLocationToScreen({LEFT}:K2_GetActorLocation(), p, false) '
             'local v = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary"):GetViewportSize(pc) '
             'return string.format("%f 0.68", p.X / v.X) end)()')
# the marks over the board's glasses that can be seen: each glass's two planes ("?", or the strength a trick revealed
# to the player) and its trick flame
MARKS = ('(function() local h = FindFirstOf("BCS_MainGameSubsystem").GlassPlacementHandler local n = 0 '
         'for _, get in ipairs({ "GetGlassLeft", "GetGlassCenter", "GetGlassRight" }) do local gl = h[get](h) '
         'if gl:IsValid() then for _, c in ipairs({ gl.SM_DrinkPlane0, gl.SM_DrinkPlane1, gl.PaperFlipbook_OpenToPlayer }) '
         'do if c:IsVisible() and not c.bHiddenInGame then n = n + 1 end end end end return n end)()')


def click(fx: str, fy: str) -> None:
    subprocess.run(['powershell', '-ExecutionPolicy', 'Bypass', '-File', str(harness.ROOT / 'tools' / 'game_click.ps1'),
                    '-WindowClass', GUEST_WINDOW, '-X', fx, '-Y', fy], check=True, capture_output=True)


class ShieldTest(harness.BoutTestCase):
    """What the goddess's copy keeps from its player in a match: the clicks, and the human's marks over the glasses
    (spec 3)."""

    def setUp(self):
        super().setUp()
        harness.load(self.guest, 'shield')
        self.addCleanup(self.guest.lua, 'Shield.Down()')
        self.assertTrue(harness.drive_until(self.guest, 'Actions.GlassPickable()', 240), 'no glass pick')
        time.sleep(1)  # the game swaps the drinks between the glasses a moment after the pick opens

    def test_shield_takes_the_clicks(self):
        g = self.guest
        fx, fy = g.value(ON_SCREEN).split()
        self.assertEqual(g.value('Shield.Up()'), 'true')
        click(fx, fy)
        time.sleep(1.5)
        self.assertEqual(g.value(f'{LEFT}.SelectedBy:IsValid()'), 'false', 'the click went through the shield')
        g.lua('Shield.Down()')
        self.assertEqual(g.value('Shield.IsUp()'), 'false')
        # the same click without the shield takes the glass, so the one above did reach the window
        click(fx, fy)
        harness.wait_for(g, f'{LEFT}.SelectedBy:IsValid()', 'true', 5)

    def test_marks_over_the_glasses_are_hidden(self):
        g = self.guest
        self.assertEqual(g.value(MARKS), '3')
        g.lua('Shield.Up()')
        self.assertEqual(g.value(MARKS), '0')


if __name__ == '__main__':
    unittest.main()

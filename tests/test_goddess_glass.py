import time
import unittest

from tests import harness

MAIN = 'FindFirstOf("BCS_MainGameSubsystem")'
GETTERS = ('GetGlassLeft', 'GetGlassCenter', 'GetGlassRight')
# Who holds a glass: "her", "player", "free", or "gone" once the actor is destroyed. Glasses are kept from before the
# picks: a taken glass leaves the board, and then GetGlassLeft/Center/Right no longer return it (or return null).
OWNER = f'''function VersusOwner(s)
    local gl = VersusGlasses[s]
    if gl == nil or not gl:IsValid() then return "gone" end
    if not gl.SelectedBy:IsValid() then return "free" end
    return gl.SelectedBy:GetAddress() == {MAIN}.Bartender:GetAddress() and "her" or "player"
end'''
KEEP_GLASSES = 'VersusGlasses = {' + ', '.join(f'{MAIN}.GlassPlacementHandler:{g}()' for g in GETTERS) + '}'
PLAYER_PICKS = 'Actions.GlassPickable()'
HER_PICK = ('(VersusOwner(1) == "her" or VersusOwner(2) == "her" or VersusOwner(3) == "her" '
            'or ({SelectedGlassBoth = true, Cheer = true, DrawCard = true})[Actions.State()] == true)')


class GoddessGlassTest(harness.BoutTestCase):
    """The goddess's glass is picked by a person, and only that glass looks and counts as hers (spike 6)."""

    def setUp(self):
        super().setUp()
        harness.load(self.guest, 'goddess')
        self.guest.lua(OWNER)
        self.guest.lua('Goddess.Install()')
        self.addCleanup(self.guest.lua, 'Goddess.Uninstall()')

    def assert_only_hers(self, slot: int, when: str):
        g = self.guest
        for s in (1, 2, 3):
            owner = g.value(f'VersusOwner({s})')
            looks = g.value(f'VersusGlasses[{s}]:IsValid() and VersusGlasses[{s}].IsSelected')
            if s == slot:
                self.assertEqual((owner, looks), ('her', 'true'), f'{when}: her glass {s} is not hers')
            elif s == 1:
                self.assertEqual(owner, 'player', f'{when}: the player lost glass 1')
            else:
                # neither left with a stand-in owner nor taken by the player as a second glass
                self.assertEqual((owner, looks), ('free', 'false'), f'{when}: glass {s} is not free')

    def reach_player_pick(self):
        """Play on to the player's glass pick, starting a new run when a drinker goes bust first."""
        g = self.guest
        for _ in range(3):
            if harness.drive_until(g, PLAYER_PICKS, 300):
                return
            self.assertIn(g.value('Actions.State()'), harness.BUSTS, 'the player never got to pick a glass')
            self.assertEqual(g.value('Challenge.ToTitle()'), 'true')
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)
            self.assertEqual(g.value('Challenge.StartNew()'), 'true')
            harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)
        self.fail('every run went bust before the player could pick')

    def test_queued_glass_is_her_pick(self):
        g = self.guest
        # the player takes the left glass (the simplest policy), she gets each other glass twice: her own AI picks
        # uniformly among the free glasses, so luck passes four turns one time in sixteen
        steered = 0
        for slot in (3, 2, 2, 3):
            self.reach_player_pick()
            g.lua(KEEP_GLASSES)
            g.lua(f'Goddess.QueueGlass({slot})')
            self.assertEqual(g.value('Actions.SelectGlass(1)'), 'true')
            # dialogue lines wait for a click before her turn
            self.assertTrue(harness.drive_until(g, HER_PICK, 60))
            if g.value('Goddess.LastResult()') == 'taken':
                continue  # a rule let the player take two glasses
            self.assertEqual(g.value('Goddess.LastResult()'), 'steered')
            self.assert_only_hers(slot, 'right after her pick')
            time.sleep(0.3)
            self.assert_only_hers(slot, '300 ms later')
            steered += 1
        self.assertGreaterEqual(steered, 3, 'too few turns had the queued glass free')


if __name__ == '__main__':
    unittest.main()

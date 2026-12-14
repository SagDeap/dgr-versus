import time
import unittest

from tests import harness

MAIN = 'FindFirstOf("BCS_MainGameSubsystem")'
GETTERS = ('GetGlassLeft', 'GetGlassCenter', 'GetGlassRight')
BARTENDER_STATE = ('/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_SelectGlassBartender.'
                   'GA_MainGameState_SelectGlassBartender_C')
# Who holds a glass: "her", "player", "free", or "gone" once the actor is destroyed. Glasses are kept from before the
# picks: a taken glass leaves the board, and then GetGlassLeft/Center/Right no longer return it (or return null).
# VersusTable(): the state, then owner/IsSelected of each glass, read in one game-thread call. During Cheer the two
# drunk glasses are destroyed (seen 2.4 s after her pick), so the table is read in the call that first sees her pick.
OWNER = f'''function VersusOwner(s)
    local gl = VersusGlasses[s]
    if gl == nil or not gl:IsValid() then return "gone" end
    if not gl.SelectedBy:IsValid() then return "free" end
    return gl.SelectedBy:GetAddress() == {MAIN}.Bartender:GetAddress() and "her" or "player"
end
function VersusTable()
    local t = {{Actions.State()}}
    for s = 1, 3 do
        local gl = VersusGlasses[s]
        t[#t + 1] = VersusOwner(s) .. "/" .. tostring(gl ~= nil and gl:IsValid() and gl.IsSelected)
    end
    return table.concat(t, " ")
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

    def assert_only_hers(self, table: str, slot: int, when: str, drunk_may_be_gone: bool = False):
        state, *glasses = table.split()
        when = f'{when} (in {state})'
        self.assertNotEqual(state, 'SelectGlassPlayer', f'{when}: the turn went back to the player')
        for s, glass in enumerate(glasses, 1):
            owner, looks = glass.split('/')
            if drunk_may_be_gone and s in (slot, 1) and owner == 'gone':
                continue
            if s == slot:
                self.assertEqual((owner, looks), ('her', 'true'), f'{when}: her glass {s} is not hers')
            elif s == 1:
                self.assertEqual(owner, 'player', f'{when}: the player lost glass 1')
            else:
                # neither left with a stand-in owner nor taken by the player as a second glass
                self.assertEqual((owner, looks), ('free', 'false'), f'{when}: glass {s} is not free')

    def her_pick(self) -> str:
        """Play on (dialogue lines wait for a click before her turn) until she has picked; the table at that moment."""
        g = self.guest
        deadline = time.time() + 60
        while time.time() < deadline:
            table = g.lua(f'if {HER_PICK} then out(VersusTable()) else '
                          f'Actions.AutoStep(function() return {HER_PICK} end) out("") end')
            if table:
                return table
            time.sleep(0.1)
        self.fail(f'she did not pick within 60 s (in {g.value("Actions.State()")})')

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
            table = self.her_pick()
            if g.value('Goddess.LastResult()') == 'taken':
                continue  # a rule let the player take two glasses
            self.assertEqual(g.value('Goddess.LastResult()'), 'steered')
            self.assert_only_hers(table, slot, 'right after her pick')
            time.sleep(0.3)
            self.assert_only_hers(g.value('VersusTable()'), slot, '300 ms later', drunk_may_be_gone=True)
            steered += 1
        self.assertGreaterEqual(steered, 3, 'too few turns had the queued glass free')

    def test_glass_queued_while_her_turn_waits_is_her_pick(self):
        # in PvP her turn is held (the gate) until a person decides, seconds after her ability started
        g = self.guest
        harness.load(g, 'gate')
        self.addCleanup(g.lua, 'T_HER_ARM = false Gate.Release("her")')
        g.lua(f'if not T_HER_NOTIFY then T_HER_NOTIFY = true NotifyOnNewObject("{BARTENDER_STATE}", '
              'function() if T_HER_ARM then T_HER_ARM = false Gate.Hold("her", 60000) end end) end')
        steered = 0
        for slot in (3, 2, 2, 3):
            self.reach_player_pick()
            g.lua(KEEP_GLASSES)
            g.lua('T_HER_ARM = true')
            self.assertEqual(g.value('Actions.SelectGlass(1)'), 'true')
            harness.wait_for(g, 'Gate.IsHeld()', 'true', 30)
            time.sleep(3)
            g.lua(f'Goddess.QueueGlass({slot}) Gate.Release("her")')
            table = self.her_pick()
            if g.value('Goddess.LastResult()') == 'taken':
                continue  # a rule let the player take two glasses
            self.assertEqual(g.value('Goddess.LastResult()'), 'steered')
            self.assert_only_hers(table, slot, 'right after her pick')
            steered += 1
        self.assertGreaterEqual(steered, 3, 'too few turns had the queued glass free')


if __name__ == '__main__':
    unittest.main()

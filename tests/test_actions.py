import time
import unittest

from tests import harness

MAIN = 'FindFirstOf("BCS_MainGameSubsystem")'


class ActionsTest(harness.BoutTestCase):
    """The human's actions, driven from code in the guest copy (spike 3)."""

    def test_select_glass_advances_state(self):
        g = self.guest
        # the first turn's tutorial still talks while glasses are selectable; GlassPickable waits for it
        self.assertTrue(harness.drive_until(g, 'Actions.GlassPickable()', 120))
        g.lua(f'T_GLASS = {MAIN}.GlassPlacementHandler:GetGlassLeft()')
        self.assertEqual(g.value('Actions.SelectGlass(1)'), 'true')
        harness.wait_for(g, f'T_GLASS.SelectedBy:GetAddress() == {MAIN}.Player:GetAddress()', 'true', 5)
        next_states = '({SelectGlassBartender = true, SelectedGlassBoth = true, Cheer = true})[Actions.State()] == true'
        harness.wait_for(g, next_states, 'true', 5)

    def test_rule_accept_advances_state(self):
        g = self.guest
        if not harness.drive_until(g, 'Actions.RuleOffered()', 600):
            self.skipTest('the goddess offered no rule before the bout ended')
        self.assertEqual(g.value('Actions.RuleAccept()'), 'true')
        harness.wait_for(g, 'Actions.State()', 'PlayDrinkToBoard', 10)

    def test_reroll_drinks_draws_other_bottles(self):
        g = self.guest
        self.assertTrue(harness.drive_until(g, 'Actions.DrinksOffered()', 120))
        # while the bottles are offered, DrinkDeck holds exactly the drawn ones
        drawn = (f'(function() local t = {{}} {MAIN}.DrinkDeck:ForEach(function(_, e) '
                 't[#t + 1] = string.format("%x", e:get():GetAddress()) end) return table.concat(t, ",") end)()')
        before = g.value(drawn)
        self.assertEqual(g.value('Actions.RerollDrinks()'), 'true')
        deadline = time.time() + 10
        while g.value(drawn) in (before, ''):
            if time.time() > deadline:
                self.fail(f'the drawn bottles are still {before} 10 s after the reroll')
            time.sleep(0.5)
        self.assertEqual(g.value('Actions.State()'), 'PlayDrinkToBoard')

    def test_rule_change_costs_coins(self):
        g = self.guest
        if not harness.drive_until(g, 'Actions.RuleOffered()', 600):
            self.skipTest('the goddess offered no rule before the bout ended')
        coins = 'FindFirstOf("BCS_PlayerProgressSubsystem"):GetCoin()'
        before = int(g.value(coins))
        self.assertEqual(g.value('Actions.RuleChange()'), 'true')
        harness.wait_for(g, f'{coins} < {before}', 'true', 10)

    def test_play_trick_uses_the_card(self):
        g = self.guest
        usable = 'Actions.State() == "SelectTrickCard" and #Actions.UsableTricks() > 0'
        if not harness.drive_until(g, usable, 600):
            self.skipTest('no usable trick card before the bout ended')
        hand = '#FindFirstOf("BCS_PlayerProgressSubsystem"):GetCurrentSkillItems()'
        before = int(g.value(hand))
        trick = g.value('Actions.UsableTricks()[1]')
        self.assertEqual(g.value(f'Actions.PlayTrick({trick})'), 'true')
        # a trick with a glass target waits for it (with a "Назад" button); the target is picked like a glass
        deadline = time.time() + 15
        while int(g.value(hand)) != before - 1:
            if time.time() > deadline:
                self.fail(f'trick {trick} is still in the hand after 15 s')
            g.lua('Actions.SelectGlass(1)')
            time.sleep(0.5)

    def test_advance_leaves_a_played_trick_alone(self):
        g = self.guest
        # a played trick's "Назад" button is a skip button too (BCS_SkipButton); clicking it takes the trick back
        progress = 'FindFirstOf("BCS_PlayerProgressSubsystem")'
        trick1 = 'StaticFindObject("/Game/Bacchus/Gameplay/MainGame/SkillItem/DA_SkillItemV2_0001.DA_SkillItemV2_0001")'
        g.lua(f'{progress}:AddCurrentSkillItemAllowOverLimit({trick1})')
        g.lua(f'{MAIN}.Player.DrinkerStatus:SetCurrentAlcohol(5, false)')  # trick 1 needs some alcohol
        hand_shown = 'Actions.State() == "SelectTrickCard" and FindFirstOf("WB_MainGame_BeforeStart_V2_C"):IsVisible()'
        self.assertTrue(harness.drive_until(g, hand_shown, 120))
        self.assertEqual(g.value('Actions.TrickTargetPending()'), 'false')
        self.assertEqual(g.value('Actions.PlayTrick(1)'), 'true')
        harness.wait_for(g, 'Actions.TrickTargetPending()', 'true', 10)
        for _ in range(5):
            g.lua('Actions.Advance()')
            time.sleep(0.3)
        self.assertEqual(g.value('Actions.TrickTargetPending()'), 'true', 'Advance took the played trick back')
        self.assertEqual(g.value('Actions.SelectGlass(2)'), 'true')

    def test_usable_tricks_follow_the_game_check(self):
        g = self.guest
        # trick 3 needs some alcohol first: on the first turn its card looks selectable, but the game ignores a press
        progress = 'FindFirstOf("BCS_PlayerProgressSubsystem")'
        trick3 = 'StaticFindObject("/Game/Bacchus/Gameplay/MainGame/SkillItem/DA_SkillItemV2_0003.DA_SkillItemV2_0003")'
        g.lua(f'{progress}:AddCurrentSkillItemAllowOverLimit({trick3})')
        hand_shown = 'Actions.State() == "SelectTrickCard" and FindFirstOf("WB_MainGame_BeforeStart_V2_C"):IsVisible()'
        self.assertTrue(harness.drive_until(g, hand_shown, 120))
        allowed = g.lua(f'''local ids = {{}}
            for _, p in ipairs({progress}:GetCurrentSkillItems()) do
                if {MAIN}:CanUseTrick(p:get(), {{}}) then ids[#ids + 1] = p:get().SkillItemID end
            end
            out(table.concat(ids, ","))''')
        self.assertNotIn('3', allowed.split(','), 'the game already lets trick 3 be used on the first turn')
        self.assertEqual(g.value('table.concat(Actions.UsableTricks(), ",")'), allowed)
        self.assertEqual(g.value('Actions.PlayTrick(3)'), 'false')

    def test_full_bout_runs_unattended(self):
        self.assertIn(harness.auto_bout(self.guest, 40), ('bust_player', 'bust_bartender', 'bust_both'))


if __name__ == '__main__':
    unittest.main()

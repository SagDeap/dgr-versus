import threading
import time
import unittest

from tests import harness
import saves

MAIN = 'FindFirstOf("BCS_MainGameSubsystem")'
# far apart: right after srand(s) MSVC's rand() returns about s * 214013 >> 16, so close small seeds all draw
# nearly the same first number
SEEDS = (1234567, 7654321, 2468013, 1357911, 9876543, 3141592)


class SeedTest(harness.BoutTestCase):
    """Each random point of a bout draws from the CRT's rand(), so seeding right before it repeats the draw
    (spike 2: the game's chance can be steered)."""

    def setUp(self):
        super().setUp()
        harness.load(self.guest, 'force')

    def draws(self, draw: str) -> dict[int, str]:
        """Seed, run the Lua expression `draw`, collect its result per seed; the first seed twice."""
        g = self.guest
        results = {}
        for seed in (SEEDS[0],) + SEEDS:
            got = g.value(f'(function() DGRNet.SeedRandom({seed}) return {draw} end)()')
            if seed in results:
                self.assertEqual(got, results[seed], f'seed {seed} drew {results[seed]!r}, then {got!r}')
            results[seed] = got
        return results

    def assert_seed_steers(self, results: dict[int, str]):
        self.assertGreater(len(set(results.values())), 1, f'every seed drew the same: {results}')

    def test_seed_repeats_drink_draw(self):
        g = self.guest
        harness.wait_for(g, 'Actions.State() ~= "none"', 'true', 60)
        # a new run offers one drink per alcohol type (10 weak, 20 strong), so its draws do not vary yet; later
        # levels add options, as these two do here
        g.lua('for _, d in ipairs(FindAllOf("BCS_DrinkDataAsset")) do if d:GetFullName():find(" /Game/", 1, true) '
              f'and (d.DrinkID == 30 or d.DrinkID == 40) then {MAIN}:AddDrinkToDeckOption(d) end end')
        self.assert_seed_steers(self.draws(f'(function() {MAIN}:SetupDrinkDeck() return Force.Capture().deck end)()'))

    def test_seed_repeats_glass_shuffle(self):
        g = self.guest
        self.assertTrue(harness.drive_until(g, 'Actions.State() == "SelectTrickCard"', 120))
        # Shuffle moves the drinks between the three glasses; the draw is that permutation of slots
        perm = (f'(function() local before = Force.Capture().board {MAIN}.GlassPlacementHandler:Shuffle(false) '
                'local after = Force.Capture().board local p = {} for i = 1, 3 do for j = 1, 3 do '
                'if after[j] == before[i] then p[i] = j end end end return table.concat(p, ",") end)()')
        # three drinks with distinct instance ids make the permutation unambiguous
        self.assert_seed_steers(self.draws(perm))

    def test_seed_repeats_rule_choice(self):
        g = self.guest
        harness.wait_for(g, 'Actions.State() ~= "none"', 'true', 60)
        results = self.draws(f'(function() {MAIN}:SelectRandomFamSkillItem() return Force.Capture().famSkill end)()')
        if len(set(results.values())) == 1:
            self.skipTest(f'one rule to choose from at this level: {results}')

    def test_seed_repeats_trick_draw(self):
        g = self.guest
        self.assertTrue(harness.drive_until(g, 'Actions.State() == "SelectTrickCard"', 120))
        draw = (f'(function() local d = {MAIN}.DrinkDeck[1] local s = d:GetAdditionalSkillRandom({MAIN}) '
                'return s:IsValid() and s.SkillItemID or "none" end)()')
        results = self.draws(draw)
        if len(set(results.values())) == 1:
            self.skipTest(f'that drink offers one trick: {results}')


class MirrorTest(unittest.TestCase):
    """Two copies seeded alike play the same bout: every random point draws the same (the guest's mirror)."""

    def test_same_seeds_same_bout(self):
        before = saves.snapshot()
        host, guest = harness.bench()
        for g in (host, guest):
            for m in ('challenge', 'actions', 'force', 'goddess'):
                harness.load(g, m)
            if g.value('Challenge.AtTitle()') != 'true':
                g.lua('Challenge.ToTitle()')
        for g in (host, guest):
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)
            g.lua('DGRNet.BlockSaves(true)')
            # installed before the run starts, so both copies count their draws from the first one
            g.lua('Force.Install(4242)')
            g.lua('Goddess.Install()')
            self.assertEqual(g.value('Challenge.StartNew()'), 'true')
        for g in (host, guest):
            harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)
        # a new run takes its drinks from the player's progress; the mirror starts from the host's
        options = host.value('Force.DrinkOptions()')
        self.assertEqual(guest.value(f'Force.SetDrinkOptions("{options}")'), 'true')
        self.assertEqual(guest.value('Force.DrinkOptions()'), options)
        results = {}

        # her glass is the guest's decision in PvP, not chance: both copies get the same one, the right glass (the
        # player takes the first free one)
        step = 'if Actions.State() == "SelectGlassPlayer" then Goddess.QueueGlass(3) end Actions.AutoStep()'

        def play(g):
            # an exception in a thread would not fail the test by itself
            try:
                results[g.persona] = harness.auto_bout(g, 6, step=step)
            except Exception as e:
                results[g.persona] = e
        threads = [threading.Thread(target=play, args=(g,)) for g in (host, guest)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        for result in results.values():
            if isinstance(result, Exception):
                raise result
        histories = [g.lua('out(table.concat(Force.History(), string.char(10)))', timeout=30).splitlines()
                     for g in (host, guest)]
        for g in (host, guest):
            g.lua('Force.Uninstall()')
            g.lua('Goddess.Uninstall()')
        # the rules she offers also come from the account's progress (one seeded draw gave rule 14 on the host and 4
        # on the guest): until the start snapshot carries them (phase 1) the bouts are compared up to the first rule
        histories = [h[:next((i for i, line in enumerate(h) if line.startswith('rule ')), len(h))] for h in histories]
        n = min(len(h) for h in histories)
        self.assertGreater(n, 5, f'too few random points recorded: {histories}')
        self.maxDiff = None
        self.assertEqual(histories[0][:n], histories[1][:n], f'bouts diverged ({results})')
        saves.assert_saves_unchanged(before)


if __name__ == '__main__':
    unittest.main()

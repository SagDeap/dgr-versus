import unittest

from tests import harness
from tests.harness import saves

# what the run reads from the account's souls and key items (BCS_SoulSubsystem), not only from its progress
EFFECTS = ('local p, s = FindFirstOf("BCS_PlayerProgressSubsystem"), FindFirstOf("BCS_SoulSubsystem") '
           'out("hand limit " .. p:GetHandLimit() .. ", free rule changes " .. s:GetFreeChangeCount() '
           '.. ", alcohol max bonus " .. s:GetPassiveAlcoholMaxBonus())')


class SnapshotTest(unittest.TestCase):
    """A new run takes the account's progress; the guest's run must start from the host's (0.0.1 start snapshot)."""

    def test_guest_takes_the_hosts_start(self):
        before = saves.snapshot()
        host, guest = harness.bench()
        for g in (host, guest):
            for m in ('challenge', 'force', 'snapshot'):
                harness.load(g, m)
            if g.value('Challenge.AtTitle()') != 'true':
                g.lua('Challenge.ToTitle()')
        for g in (host, guest):
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)
            g.lua('DGRNet.BlockSaves(true)')
            self.assertEqual(g.value('Challenge.StartNew()'), 'true')
        for g in (host, guest):
            harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)
        host_snap = host.value('Snapshot.Take()')
        self.assertNotIn('\t', host_snap)
        self.assertNotEqual(guest.value(f'Snapshot.Diff(Snapshot.Take(), [[{host_snap}]])'), '',
                            'the two accounts start alike, so the test proves nothing')
        self.assertEqual(guest.value(f'Snapshot.Apply([[{host_snap}]])'), 'true')
        self.assertEqual(guest.value(f'Snapshot.Diff(Snapshot.Take(), [[{host_snap}]])'), '')
        self.assertEqual(guest.lua(EFFECTS), host.lua(EFFECTS))
        saves.assert_saves_unchanged(before)


if __name__ == '__main__':
    unittest.main()

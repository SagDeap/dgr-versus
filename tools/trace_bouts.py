"""Trace where chance enters endless-mode bouts: plays bouts unattended in the guest copy with
Trace.Start("random") (tools/lua/trace.lua) and writes one log per bout to logs/trace_random_<n>.txt.
--coverage fills the goddess's rule gauge every turn, so she offers rules and their effects run too
(logs/trace_random_cov_<n>.txt); short bouts rarely fill it. Trick cards stay unplayed: a trick waiting for a glass
target ignores a glass it cannot take (e.g. an already revealed one for a peek), and a blind policy loops there.

Saves are blocked for the run and must be unchanged afterwards; restart the guest copy before playing it normally.

Usage:
    python tools/trace_bouts.py [bouts=3] [--coverage]
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from tests import harness  # noqa: E402
import saves  # noqa: E402

TRACE = ROOT / 'tools' / 'lua' / 'trace.lua'

# fill the rule gauge before it is checked, otherwise the simplest policy
COVERAGE_STEP = (
    'local m = FindFirstOf("BCS_MainGameSubsystem") '
    'if Actions.State() == "DrawCard" and not m:IsFamRuleGaugeFull() then m:AddFamRuleGauge(m:GetFamRuleGaugeMax()) end '
    'Actions.AutoStep()')


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    coverage = '--coverage' in sys.argv
    bouts = int(args[0]) if args else 3
    before = saves.snapshot()
    _, g = harness.bench()
    harness.load(g, 'challenge')
    harness.load(g, 'actions')
    g.lua(f'Trace = dofile([[{TRACE}]])')
    for n in range(1, bouts + 1):
        if g.value('Challenge.AtTitle()') != 'true':
            g.lua('Challenge.ToTitle()')
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)
        g.lua('DGRNet.BlockSaves(true)')
        g.lua('Challenge.StartNew()')
        harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)
        # hooking every game function takes a while on the game thread
        hooks = g.lua('out(Trace.Start("random"))', timeout=180)
        result = harness.auto_bout(g, 40, step=COVERAGE_STEP if coverage else 'Actions.AutoStep()')
        out = ROOT / 'logs' / f'trace_random_{"cov_" if coverage else ""}{n}.txt'
        records = g.value(f'Trace.Dump([[{out}]])')
        g.lua('Trace.Stop() Trace.Clear()')
        print(f'bout {n}: {result}, {hooks} hooks, {records} records -> {out.name}')
    saves.assert_saves_unchanged(before)
    print('saves unchanged')


if __name__ == '__main__':
    main()

import time
import unittest

from tests import harness


def wait_value(game, expr: str, ok, timeout: float, what: str):
    """Poll a Lua expression until ok(value); AssertionError naming what with the last value and DGRNet's error."""
    deadline = time.time() + timeout
    value = None
    while time.time() < deadline:
        value = game.value(expr)
        if ok(value):
            return value
        time.sleep(0.5)
    raise AssertionError(f'{game.persona}: {what} within {timeout:.0f} s (last {expr} = {value!r}, '
                         f'NetError = {game.value("DGRNet.NetError()")!r})')


def poll(game) -> list[str]:
    text = game.lua('local t = DGRNet.Poll() out(#t == 0 and "" or table.concat(t, string.char(10)))')
    return text.splitlines() if text else []


class P2PTest(unittest.TestCase):
    """Two Steam accounts on one PC meet in a lobby found by its code and exchange messages (spikes 0-Steam, 5)."""

    def setUp(self):
        self.host, self.guest = harness.bench()
        self.code = f'test{int(time.time() * 1000) % 100000000}'
        self.addCleanup(self.leave)

    def leave(self):
        for g in (self.host, self.guest):
            g.lua('DGRNet.LeaveLobby()')

    def connect(self):
        host, guest = self.host, self.guest
        ids = {g.persona: g.value('DGRNet.MySteamId()') for g in (host, guest)}
        for persona, steam_id in ids.items():
            self.assertTrue(steam_id.isdigit(), f'{persona} has no Steam ID: {steam_id}')
        self.assertEqual(host.value(f'DGRNet.HostLobby("{self.code}")'), 'true')
        lobby = wait_value(host, 'DGRNet.Lobby()', lambda v: v.isdigit(), 20, 'the lobby was not created')
        # a new lobby can take a few seconds to show up in searches
        wait_value(guest, f'table.concat(DGRNet.FindLobbies("{self.code}"), ",")', lambda v: lobby in v.split(','),
                   30, f'lobby {lobby} was not found by its code')
        self.assertEqual(guest.value(f'DGRNet.JoinLobby("{lobby}")'), 'true')
        wait_value(guest, 'DGRNet.Lobby()', lambda v: v == lobby, 20, f'did not enter lobby {lobby}')
        wait_value(host, 'DGRNet.Peer()', lambda v: v == ids[guest.persona], 20, 'the host does not see the guest')
        wait_value(guest, 'DGRNet.Peer()', lambda v: v == ids[host.persona], 20, 'the guest does not see the host')
        return lobby

    def receive(self, game, expected: str, timeout: float = 5):
        got, deadline = [], time.time() + timeout
        while time.time() < deadline and not got:
            got = poll(game)
            if not got:
                time.sleep(0.1)
        self.assertEqual(got, [expected], f'{game.persona} received {got} instead of {expected!r}')

    def test_host_and_join(self):
        self.connect()

    def test_ping_pong(self):
        self.connect()
        for n in range(1, 21):
            self.assertEqual(self.host.value(f'DGRNet.Send("ping:{n}")'), 'true')
            # the first message also opens the session, so it may take longer
            self.receive(self.guest, f'ping:{n}', 15 if n == 1 else 5)
            self.assertEqual(self.guest.value(f'DGRNet.Send("pong:{n}")'), 'true')
            self.receive(self.host, f'pong:{n}', 15 if n == 1 else 5)

    def test_poll_is_empty_without_traffic(self):
        self.connect()
        # let the sessions settle (DGRNet's own first messages never reach Lua)
        for _ in range(6):
            for g in (self.host, self.guest):
                poll(g)
            time.sleep(0.5)
        for g in (self.host, self.guest):
            self.assertEqual(poll(g), [], f'{g.persona} received messages nobody sent')


if __name__ == '__main__':
    unittest.main()

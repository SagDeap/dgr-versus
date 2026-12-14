import time
import unittest

from tests import harness

# Link.Tick() returns the peer's messages; the bridge keeps them in a global inbox the test can read.
INBOX = '''INBOX = {}
function LinkInbox()
    for _, m in ipairs(Link.Tick()) do INBOX[#INBOX + 1] = m.kind .. "|" .. table.concat(m.fields, "|") end
end'''


class LinkTest(unittest.TestCase):
    """Two copies meet by a 4-digit code and check each other's versions before anything else (0.0.1 lobby)."""

    def setUp(self):
        self.host, self.guest = harness.bench()
        for g in (self.host, self.guest):
            harness.load(g, 'proto')
            harness.load(g, 'link')
            g.lua(INBOX)
            self.addCleanup(g.lua, 'Link.Leave()')

    def connect(self):
        code = self.host.value('Link.Host()')
        self.assertRegex(code, r'^[1-9][0-9]{3}$')
        self.guest.lua(f'Link.Join("{code}")')
        harness.tick_until([self.host, self.guest], 'LinkInbox()', 'Link.State() == "ready"', 30)

    def test_join_by_code_reaches_ready(self):
        self.connect()
        self.assertEqual(self.host.value('Link.Peer()'), self.guest.value('DGRNet.MySteamId()'))
        self.assertEqual(self.guest.value('Link.Peer()'), self.host.value('DGRNet.MySteamId()'))

    def test_messages_arrive_in_order(self):
        self.connect()
        for i in range(1, 11):
            self.assertEqual(self.host.value(f'Link.Send("act", {i}, "glass 2")'), 'true')
        harness.tick_until([self.guest], 'LinkInbox()', '#INBOX >= 10', 15)
        self.assertEqual(self.guest.value('table.concat(INBOX, ";")'),
                         ';'.join(f'act|{i}|glass 2' for i in range(1, 11)))

    def test_wrong_code_is_not_found(self):
        self.guest.lua('Link.Join("0000")')
        harness.tick_until([self.guest], 'LinkInbox()', 'Link.State() == "notfound"', 20)
        self.assertIn('0000', self.guest.value('Link.Error()'))

    def test_version_mismatch_stops_both(self):
        self.guest.lua('Link.MOD_VERSION = "0.0.0-test"')
        code = self.host.value('Link.Host()')
        self.guest.lua(f'Link.Join("{code}")')
        harness.tick_until([self.host, self.guest], 'LinkInbox()', 'Link.State() == "mismatch"', 30)
        for g in (self.host, self.guest):
            error = g.value('Link.Error()')
            self.assertIn('0.0.1', error)
            self.assertIn('0.0.0-test', error)
            self.assertEqual(g.value('Link.Send("act", 1, "glass 2")'), 'false')

    def test_quiet_link_stays_ready(self):
        # no match messages for longer than the silence limit: the pings keep it alive and are never delivered
        self.connect()
        for g in (self.host, self.guest):
            g.lua('Link.LOST_AFTER_S = 4')
        deadline = time.time() + 7
        while time.time() < deadline:
            for g in (self.host, self.guest):
                g.lua('LinkInbox()')
            time.sleep(0.3)
        for g in (self.host, self.guest):
            self.assertEqual(g.value('Link.State()'), 'ready', g.persona)
            self.assertEqual(g.value('#INBOX'), '0', g.persona)

    def test_silent_peer_is_lost(self):
        # a frozen game or a cut connection leaves the lobby as it was; the silence tells
        self.connect()
        self.host.lua('Link.LOST_AFTER_S = 4')
        harness.tick_until([self.host], 'LinkInbox()', 'Link.State() == "lost"', 10)
        self.assertEqual(self.host.value('Link.Error()'), 'connection lost')

    def test_peer_leaving_is_lost(self):
        self.connect()
        self.guest.lua('Link.Leave()')
        harness.tick_until([self.host], 'LinkInbox()', 'Link.State() == "lost"', 10)


class ProtoTest(unittest.TestCase):
    """Message text: a kind and fields, tab-separated (fields keep their spaces)."""

    def setUp(self):
        _, self.g = harness.bench()
        harness.load(self.g, 'proto')

    def test_round_trip_keeps_fields(self):
        self.assertEqual(self.g.value('(function() local k, f = Proto.Decode(Proto.Encode("act", 3, "glass 2", "")) '
                                      'return k .. "|" .. #f .. "|" .. table.concat(f, "|") end)()'),
                         'act|3|3|glass 2|')

    def test_field_with_a_tab_is_refused(self):
        self.assertEqual(self.g.value('pcall(Proto.Encode, "act", "a\\tb")'), 'false')


if __name__ == '__main__':
    unittest.main()

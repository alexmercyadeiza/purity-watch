import importlib.util
from pathlib import Path
import unittest

path = Path(__file__).resolve().parent.parent / 'Scripts/configure-safe-search.py'
spec = importlib.util.spec_from_file_location('safe_hosts', path)
safe_hosts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(safe_hosts)

class HostsTests(unittest.TestCase):
    def test_preserves_unrelated_entries_and_is_idempotent(self):
        original = '# user comment\n127.0.0.1 localhost\n127.0.0.1 local.example\n'
        block, names = safe_hosts.render({'version':1,'groups':[{'hosts':['www.google.com'],'addresses':['216.239.38.120']}]})
        installed = safe_hosts.compose(original, block, names)
        self.assertTrue(installed.startswith(original))
        self.assertEqual(safe_hosts.compose(installed, block, names), installed)
        self.assertEqual(safe_hosts.without_managed(installed), original)
    def test_rejects_conflicts_and_partial_markers(self):
        with self.assertRaises(ValueError):safe_hosts.compose('1.2.3.4 www.google.com\n', '', {'www.google.com'})
        with self.assertRaises(ValueError):safe_hosts.without_managed(safe_hosts.BEGIN+'\n')
    def test_rejects_invalid_addresses_and_duplicate_names(self):
        with self.assertRaises(ValueError):safe_hosts.render({'version':1,'groups':[{'hosts':['www.google.com'],'addresses':['not-an-ip']}]})
        with self.assertRaises(ValueError):safe_hosts.render({'version':1,'groups':[{'hosts':['www.google.com','www.google.com'],'addresses':['216.239.38.120']}]})

if __name__ == '__main__':unittest.main()

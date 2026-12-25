import unittest
from check_upgrade import identity, verify


class UpgradeTests(unittest.TestCase):
    def test_signer_formats(self):
        for prefix in ('Signer #1', 'V3 Signer:'):
            self.assertEqual(identity("package: name='app' versionCode='11'",
                             f"{prefix} certificate SHA-256 digest: " + 'A'*64),
                             ('app', 11, 'a'*64))
        with self.assertRaises(ValueError):
            identity("package: name='app' versionCode='11'", "")

    def test_upgrade(self):
        old = ('app', 11, 'a')
        verify(old, ('app', 12, 'a'))
        for new in [old, ('app', 10, 'a'), ('other', 12, 'a'), ('app', 12, 'b')]:
            with self.assertRaises(ValueError):
                verify(old, new)

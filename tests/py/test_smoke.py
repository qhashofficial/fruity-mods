"""The test environment: Python 3.12, with the script's package (flmods) importable."""
import sys
import unittest


class SmokeTest(unittest.TestCase):
    def test_python_version_and_package(self):
        self.assertEqual(sys.version_info[:2], (3, 12))
        import flmods  # noqa: F401

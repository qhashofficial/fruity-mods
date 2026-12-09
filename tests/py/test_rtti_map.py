"""Checks tools/rtti_map.py against the installed FL Studio engine (skipped when FL is absent)."""
import os
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOOL = os.path.join(ROOT, "tools", "rtti_map.py")
ENGINE = "/Applications/FL Studio 2026.app/Contents/Libs/FLEngine_x64.dylib"
LICENSING = re.compile(r"(?i)unlock|licen|regist|activat|serial|sharewar|redeem|inappshop|shop|cloudaccount|buyprogram|purchas|subscri")

PLAYLIST = ["PLTrackMenuPopup", "EEPLTrackInsMenuClick", "EEPLTrackUpMenuClick",
            "EEPLTrackDelMenuClick", "EEPLTrackLinkMenuClick", "EEPLTrackModeFreeMenuClick"]
MIXER = ["MoveLeftMenuClick", "InsertMixerTrackMenuItemClick", "DeleteMixerTrackMenuClick",
         "AddTrackAfterSelectedBtnClick"]


@unittest.skipUnless(os.path.exists(ENGINE), "FL Studio 2026 not installed")
class RttiMapTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        cls.methods_tsv = os.path.join(cls.tmp, "methods.tsv")
        cls.fields_tsv = os.path.join(cls.tmp, "fields.tsv")
        subprocess.run([sys.executable, TOOL, ENGINE, "-o", cls.methods_tsv, "--fields", cls.fields_tsv],
                       check=True)
        with open(cls.methods_tsv) as f:
            lines = f.read().splitlines()
        cls.header = lines[0]
        cls.rows = [l.split("\t") for l in lines[1:]]
        with open(cls.fields_tsv) as f:
            cls.fields = [l.split("\t") for l in f.read().splitlines()[1:]]

    def classes_of(self, method):
        return {r[0] for r in self.rows if r[1] == method}

    def test_header_has_build_and_sha(self):
        self.assertRegex(self.header, r"^# build=\d+\.\d+\.\d+\.\d+ sha256=[0-9a-f]{64}$")

    def test_playlist_handlers_in_main_form(self):
        for name in PLAYLIST:
            self.assertIn("TFruityLoopsMainForm", self.classes_of(name), name)

    def test_mixer_handlers_in_fx_form(self):
        for name in MIXER:
            self.assertIn("TFXForm", self.classes_of(name), name)

    def test_offsets_are_in_the_right_segments(self):
        # The bound is FL 26.2.0.5708's end of __TEXT: code lies before it, method table entries (__DATA_CONST, __DATA)
        # after it.
        for cls_, method, code, entry in self.rows:
            self.assertLess(int(code, 16), 0x14BC000, method)
            self.assertGreaterEqual(int(entry, 16), 0x14BC000, method)

    def test_known_record(self):
        row = [r for r in self.rows if r[:2] == ["TFruityLoopsMainForm", "EEPLTrackUpMenuClick"]]
        self.assertEqual(row, [["TFruityLoopsMainForm", "EEPLTrackUpMenuClick", "0x3d0220", "0x162657c"]])

    def test_no_licensing_names(self):
        for cls_, method, *_ in self.rows:
            self.assertIsNone(LICENSING.search(cls_ + " " + method), (cls_, method))
        for cls_, field, _ in self.fields:
            self.assertIsNone(LICENSING.search(cls_ + " " + field), (cls_, field))

    def test_published_field(self):
        self.assertIn(["TFruityLoopsMainForm", "PLTrackMenu", "0x16e0"], self.fields)
        self.assertIn(["TFruityLoopsMainForm", "EEPLTrackLinkMenu", "0x1db8"], self.fields)


if __name__ == "__main__":
    unittest.main()

"""The SysEx wire format between the platform and the script (flmods.protocol): 7-bit JSON, foreign SysEx ignored, the
size limit."""
import unittest

from flmods.protocol import HEADER, MAX_SYSEX, decode, encode


class ProtocolTest(unittest.TestCase):
    def test_non_ascii_round_trip_is_7_bit(self):
        msg = {"id": 1, "cmd": "rename", "name": "Wokal główny 🎤"}
        data = encode(msg)
        self.assertEqual(data[:4], HEADER)
        self.assertEqual(data[-1:], b"\xF7")
        self.assertTrue(all(b < 0x80 for b in data[4:-1]))
        self.assertEqual(decode(data), msg)

    def test_foreign_or_broken_sysex_is_none(self):
        self.assertIsNone(decode(b"\xF0\x7E\x7F\x06\x01\xF7"))  # universal identity request
        self.assertIsNone(decode(HEADER + b"{bad json\xF7"))
        self.assertIsNone(decode(HEADER + b"[1,2]\xF7"))  # JSON, but not an object
        self.assertIsNone(decode(HEADER + b"{}"))  # no end byte
        self.assertIsNone(decode(HEADER + b'{"a":"\xc3\xbc"}\xF7'))  # 8-bit data

    def test_oversize_message_is_refused(self):
        with self.assertRaises(ValueError):
            encode({"id": 1, "names": [f"Track {i}" for i in range(500)]})

    def test_message_of_exactly_max_size_encodes(self):
        pad = MAX_SYSEX - len(encode({"pad": ""}))
        self.assertEqual(len(encode({"pad": "x" * pad})), MAX_SYSEX)
        with self.assertRaises(ValueError):
            encode({"pad": "x" * (pad + 1)})

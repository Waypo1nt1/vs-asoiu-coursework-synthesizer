import struct
import unittest

from tools.synthesizer import Keyboard, PCM_AMPLITUDE, SAMPLES, decode_frame


class SynthesizerHostTests(unittest.TestCase):
    def test_decodes_pwm_samples_in_time_order(self):
        frame = decode_frame("FRAME 0002 0039 " + "18" * 125)
        self.assertEqual((frame.mode, frame.divider), (2, 57))
        samples = struct.unpack(f"={SAMPLES}h", frame.pcm)
        self.assertEqual(samples, (0, -PCM_AMPLITUDE, PCM_AMPLITUDE, 0) * 125)

    def test_rejects_bad_frames(self):
        for line in ("", "FRAME 0000 0000 0", "FRAME 0004 0039 " + "00" * 125,
                     "FRAME 0000 0039 " + "FF" * 125, "ERROR processor halted"):
            with self.subTest(line=line[:20]), self.assertRaises(RuntimeError):
                decode_frame(line)

    def test_keyboard_hold_tap_and_focus_loss(self):
        keyboard = Keyboard({"a": 1, "k": 128, "r": 256})
        keyboard.press("unused")
        self.assertEqual(keyboard.sample(), 0)
        keyboard.press("a")
        keyboard.press("a")
        keyboard.press("r")
        keyboard.release("r")
        self.assertEqual(keyboard.sample(), 257)
        self.assertEqual(keyboard.sample(), 1)
        keyboard.press("k")
        keyboard.release("a")
        self.assertEqual(keyboard.sample(), 128)
        keyboard.clear()
        self.assertEqual(keyboard.sample(), 0)

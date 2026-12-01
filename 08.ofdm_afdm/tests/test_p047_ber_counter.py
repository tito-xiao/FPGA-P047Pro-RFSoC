"""A failed CRC must still contribute its raw payload bit errors to the BER denominator."""
import unittest

import numpy as np

from afdm_lab.core import add_cpp, idaft, qpsk
from afdm_lab.link import HEADER, build_frame, preamble, training
from afdm_lab.p047_ofdm import CFG
from hardware.p047_ofdm.coax_5200.analyze_ber import CoherentLoopbackReceiver, zero_upper


class PhysicalBerCounterTests(unittest.TestCase):
    def test_single_bad_payload_bit_is_counted_despite_crc(self):
        payload = "你好，P047Pro OFDM！".encode()
        manifest = {"config": CFG.to_dict(), "sequence": 21, "oversample": 4, "payload_hex": payload.hex()}
        receiver = CoherentLoopbackReceiver(manifest)
        wave, reference = build_frame(payload, 21, CFG)
        for flipped in (False, True):
            bits = reference.copy()
            if flipped:
                bits.reshape(-1)[8*HEADER.size+19] ^= 1
            data = add_cpp(idaft(qpsk(bits), 0, 0), CFG).ravel()
            base = np.r_[preamble(CFG), training(CFG), data, np.zeros(CFG.prefix)]
            self.assertEqual(base.size, wave.size)
            # The decoder sees an arbitrary start and a complex path gain, with no TX marker.
            capture = (0.57+0.73j)*np.roll(np.tile(np.repeat(base, 4), 3), 347)[:4096]
            frame = receiver.evaluate(capture)
            self.assertTrue(frame["synced"])
            self.assertEqual(frame["compared_bits"], 8*len(payload))
            self.assertEqual(frame["bit_errors"], int(flipped))
            self.assertEqual(frame["packet_ok"], not flipped)

    def test_zero_events_limit(self):
        self.assertAlmostEqual((1-zero_upper(1024))**1024, 0.05, places=12)


if __name__ == "__main__":
    unittest.main()


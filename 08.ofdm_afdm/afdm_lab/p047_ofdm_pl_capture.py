"""Check the P047Pro PL decoder's CRC and payload events in a Vivado ILA CSV."""
import argparse
import csv
import json
from pathlib import Path

from .p047_ofdm import probe_column


def read_flags(capture):
    with capture.open(encoding="utf-8-sig", newline="") as source:
        reader = csv.DictReader(source)
        name = probe_column(reader.fieldnames or [], "ofdm_probe_flags", 26)
        flags = []
        for row in reader:
            field = (row.get(name) or "").strip()
            if field.lower() in ("hex", "hexadecimal"):
                continue
            word = int(field, 16)
            if not 0 <= word < 1 << 26:
                raise ValueError(f"Probe exceeds 26 bits at CSV line {reader.line_num}")
            flags.append(word)
    return flags


def check_events(flags, expected):
    frames = []
    for index, word in enumerate(flags):
        if not word & (1 << 14):
            continue
        crc_ok = bool(word & (1 << 15))
        data = bytearray()
        cursor = index + 1
        while cursor < len(flags) and flags[cursor] & (1 << 5):
            data.append((flags[cursor] >> 6) & 0xff)
            cursor += 1
        # The falling byte-valid identifies the end, even for an empty payload.
        complete = cursor < len(flags)
        passed = crc_ok and not (word & (1 << 5)) and complete and data == expected
        frames.append(dict(done_sample=index, crc_ok=crc_ok, complete=complete,
                           rx_hex=data.hex(), match=bool(passed)))
    return dict(frames=frames, expected_hex=expected.hex(),
                passed=bool(frames) and all(frame["match"] for frame in frames))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path, help="ILA CSV exported in hexadecimal")
    parser.add_argument("--tx", type=Path, help="default: tx.json beside the capture")
    args = parser.parse_args()
    manifest = args.tx or args.capture.with_name("tx.json")
    try:
        expected = bytes.fromhex(json.loads(manifest.read_text(encoding="utf-8"))["payload_hex"])
        result = check_events(read_flags(args.capture), expected)
    except (OSError, ValueError, KeyError) as error:
        parser.exit(2, f"{parser.prog}: {error}\n")
    print(json.dumps(result, indent=2))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())

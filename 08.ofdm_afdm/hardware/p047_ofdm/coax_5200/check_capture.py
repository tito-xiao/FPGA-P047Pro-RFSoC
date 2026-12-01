"""Verify J22 to J14 using independent ADC decoding, FPGA output, ROM and spectrum."""
import argparse
import csv
import hashlib
import json
import sys
from pathlib import Path

import numpy as np

here = Path(__file__).resolve().parent
repo = next(folder for parent in here.parents for folder in (parent, parent / "08.ofdm_afdm")
            if (folder / "afdm_lab/p047_ofdm.py").is_file())
sys.path.insert(0, str(repo))
from afdm_lab.p047_ofdm import probe_column, read_capture, receive
from afdm_lab.p047_ofdm_pl_capture import check_events, read_flags


def write_json(path, data):
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def check_replay(path, flags, rom, enabled):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream)
        samples = probe_column(reader.fieldnames, "ofdm_probe_samples", 256)
        rows = [row for row in reader if row[samples].strip().lower() not in ("hex", "hexadecimal")]
    words = [int(row[samples], 16) >> 128 for row in rows]
    triggers = [i for i, row in enumerate(rows) if row["TRIGGER"] == "1"]
    transfers = [i for i, flag in enumerate(flags) if flag & 12 == 12]
    firsts = [i for i in transfers if flags[i] & 16]
    if enabled:
        match = (len(transfers) == len(words) and bool(firsts) and
                 all(word == rom[(i - firsts[0]) % len(rom)] for i, word in enumerate(words)))
    else:
        match = not transfers and not any(words)
    return dict(transfers=len(transfers), frame_starts=firsts, trigger=triggers, rom_match=match)


def estimate_spectrum(iq, fs):
    window = np.hanning(512)
    segments = np.lib.stride_tricks.sliding_window_view(iq, len(window))[::256]
    fft = np.fft.fft(segments * window, axis=1)
    return np.fft.fftshift(np.mean(np.abs(fft) ** 2, axis=0)) / (fs * np.sum(window ** 2))


def check(project, output):
    manifest = json.loads((output / "tx.json").read_text(encoding="utf-8"))
    expected = bytes.fromhex(manifest["payload_hex"])
    mem = project / "ofdm_tx.mem"
    if hashlib.sha256(mem.read_bytes()).hexdigest() != manifest["rom_sha256"]:
        raise ValueError("The project ROM does not match tx.json")
    rom = [int(line, 16) for line in mem.read_text().splitlines() if line.strip()]
    fs = manifest["stream_rate_hz"]
    center = manifest["rf_center_mhz"]
    spectra, checks = {}, {}
    for name in ("rx_off", "rx", "pl_bytes"):
        file = output / (name + ".csv")
        flags = read_flags(file)
        iq, acquisition = read_capture(file)
        adc = receive(iq, manifest)
        events = check_events(flags, expected)
        tx = check_replay(file, flags, rom, name != "rx_off")
        tag_ok = all(word >> 18 == manifest["capture_tag"] for word in flags)
        spectra[name] = estimate_spectrum(iq, fs)
        if name == "rx_off":
            decoded = not adc["frames"] and not events["frames"]
        else:
            decoded = adc["passed"]
        if name == "pl_bytes":
            decoded = decoded and events["passed"] and any(f["done_sample"] == 512 for f in events["frames"])
        passed = (decoded and tx["rom_match"] and tx["trigger"] == [512] and tag_ok and
                  acquisition["adc_samples"] == 4096 and acquisition["rows"] == 1024)
        checks[name] = dict(capture=acquisition, project_tag_ok=tag_ok, replay=tx,
                            adc=adc, pl=events, passed=bool(passed))
        write_json(output / (name + "_decoded.json"), checks[name])
    freq = center + np.fft.fftshift(np.fft.fftfreq(512, 1 / fs)) / 1e6
    band = np.abs(freq - center) <= 25
    background = spectra["rx_off"]
    with (output / "spectrum.csv").open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream)
        writer.writerow(["rf_MHz", "free_trigger_on_psd", "crc_trigger_on_psd", "off_psd"])
        writer.writerows(zip(freq, spectra["rx"], spectra["pl_bytes"], background))
    difference = {name: float(10 * np.log10(spectra[name][band].sum() / background[band].sum()))
                  for name in ("rx", "pl_bytes")}
    summary = dict(center_mhz=center, band_mhz=[center-25, center+25], fs_hz=fs,
                   nfft=512, window="symmetric Hann", overlap=256, on_off_db=difference,
                   capture_pass={k: result["passed"] for k, result in checks.items()},
                   passed=all(item["passed"] for item in checks.values()) and min(difference.values()) > 0)
    write_json(output / "result.json", summary)
    print(json.dumps(summary, indent=2))
    return summary["passed"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    project = here if (here / "ofdm_5200.xpr").is_file() else repo.parent / "07.test/ofdm_5200"
    parser.add_argument("--project", type=Path, default=project)
    args = parser.parse_args()
    raise SystemExit(0 if check(args.project.resolve(), args.data.resolve()) else 1)

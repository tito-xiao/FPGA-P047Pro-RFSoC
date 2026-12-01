"""Measure physical J22-to-J14 OFDM SNR, pre-CRC payload errors, EVM and FPGA packet decisions."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import sys

import numpy as np

repo = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(repo))
from afdm_lab.core import Config, decisions, qpsk
from afdm_lab.link import HEADER, frame_length, pack_payload, preamble, training, unpack_payload
from afdm_lab.p047_ofdm import read_capture
from afdm_lab.p047_ofdm_pl_capture import read_flags
from hardware.p047_ofdm.coax_5200.check_capture import check_replay, estimate_spectrum


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def save_json(path, value):
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False, allow_nan=False) + "\n", encoding="utf-8")


def write_rows(path, rows):
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)


def zero_upper(count):
    # One-sided 95% exact binomial upper limit for zero observed errors.
    return float(-np.expm1(np.log(0.05) / count))


class CoherentLoopbackReceiver:
    """Blind preamble timing and pilot-only one-tap LS equalization for a common-clock OFDM link."""

    def __init__(self, manifest):
        self.cfg = cfg = Config(**manifest["config"])
        if cfg.c1 or cfg.c2:
            raise ValueError("This measurement is for the zero-chirp OFDM format")
        self.factor = manifest["oversample"]
        self.payload = bytes.fromhex(manifest["payload_hex"])
        self.sequence = manifest["sequence"]
        self.frame_size = frame_length(cfg)
        self.ref = preamble(cfg)
        self.ref_energy = np.vdot(self.ref, self.ref).real
        pilots = training(cfg).reshape(cfg.training_blocks, cfg.block_length)[:, cfg.prefix:]
        self.pilots = np.fft.fft(pilots, axis=1, norm="ortho")
        self.pilot_energy = np.sum(abs(self.pilots) ** 2, axis=0)
        self.reference_symbols = qpsk(pack_payload(self.payload, self.sequence, cfg))
        self.payload_bits = np.unpackbits(np.frombuffer(self.payload, dtype=np.uint8))
        self.data_symbols = self.reference_symbols.size

    def time_sync(self, iq):
        # Examine exactly one possible frame period. Select solely by preamble correlation.
        best_score = -1.0
        for phase in range(self.factor):
            samples = iq[phase::self.factor]
            available = min(self.frame_size, len(samples)-self.frame_size+1)
            if available <= 0:
                raise ValueError("Too few contiguous samples for a complete frame")
            search = samples[:available+len(self.ref)-1]
            energy = np.r_[0.0, np.cumsum(abs(search)**2)]
            window_energy = energy[len(self.ref):] - energy[:-len(self.ref)]
            corr = np.correlate(search, self.ref, mode="valid")
            score = abs(corr)**2 / np.maximum(window_energy*self.ref_energy, 1e-30)
            k = int(np.argmax(score))
            if score[k] > best_score:
                best_score = float(score[k])
                pos = phase + self.factor*k
        return pos, best_score

    def evaluate(self, iq):
        cfg = self.cfg
        pos, score = self.time_sync(iq)
        frame = iq[pos:pos+self.frame_size*self.factor:self.factor]
        start = len(self.ref)
        end = start + (cfg.training_blocks+cfg.data_blocks)*cfg.block_length
        blocks = frame[start:end].reshape(-1, cfg.block_length)[:, cfg.prefix:]
        bins = np.fft.fft(blocks, axis=1, norm="ortho")
        h = np.sum(bins[:cfg.training_blocks] * self.pilots.conj(), axis=0) / self.pilot_energy
        aligned = bins[cfg.training_blocks:] * h.conj()
        bits = decisions(aligned)
        first_bit = HEADER.size*8
        received = bits.ravel()[first_bit:first_bit+self.payload_bits.size]
        errors = int(np.sum(received != self.payload_bits))
        equalized = aligned / np.maximum(abs(h)**2, 1e-30)
        error_energy = float(np.sum(abs(equalized - self.reference_symbols)**2))
        reference_energy = float(np.sum(abs(self.reference_symbols)**2))
        sync = score >= 0.35
        try:
            sequence, payload = unpack_payload(bits, cfg)
            header_crc_ok = True
            packet_ok = sync and sequence == self.sequence and payload == self.payload
        except ValueError:
            header_crc_ok = False
            packet_ok = False
        return dict(offset_adc=pos, sync_score=score, synced=bool(sync), bit_errors=errors,
                    compared_bits=int(self.payload_bits.size), hard_payload_hex=np.packbits(received).tobytes().hex(),
                    header_crc_ok=header_crc_ok, packet_ok=bool(packet_ok),
                    error_energy=error_energy, reference_energy=reference_energy)


def channel_weights(fs):
    f = np.fft.fftshift(np.fft.fftfreq(512, 1/fs))
    df = fs / len(f)
    return np.maximum(0, np.minimum(f+df/2, 32.5e6)-np.maximum(f-df/2, -32.5e6))


def checked_window(path, tag, rom, expected_on):
    flags = read_flags(path)
    if len(flags) != 1024 or any(word >> 18 != tag for word in flags):
        raise ValueError(f"Unexpected ILA length or project tag in {path}")
    replay = check_replay(path, flags, rom, expected_on)
    if not replay["rom_match"]:
        raise ValueError(f"DAC samples or validity disagree with the gate in {path}")
    iq, meta = read_capture(path)
    if meta["initial_invalid_rows"] or iq.size != 4096:
        raise ValueError(f"Incomplete ADC capture in {path}")
    return iq


def summarize_level(folder, rx, config, rom):
    atten, n_off, n_on, stamp = (folder/"capture_complete.txt").read_text().split()
    fs = config["stream_rate_hz"]
    weights = channel_weights(fs)
    records, noise_power, on_power, hashes = [], [], [], {}
    tag = config["capture_tag"]
    for gate, count in (("off", int(n_off)), ("on", int(n_on))):
        paths = sorted(folder.glob(gate+"_*.csv"))
        if len(paths) != count:
            raise ValueError(f"Missing raw {gate} snapshots in {folder}")
        for path in paths:
            hashes[path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
            iq = checked_window(path, tag, rom, gate == "on")
            power = float(weights @ estimate_spectrum(iq, fs))
            if gate == "off":
                noise_power.append(power)
            else:
                on_power.append(power)
                records.append(dict(capture=path.name, power_65mhz=power, **rx.evaluate(iq)))
    noise = float(np.mean(noise_power))
    on = float(np.mean(on_power))
    if on <= noise:
        raise ValueError(f"No separable signal at {folder.name}: Pon={on}, Poff={noise}")

    pl = folder/"pl_decisions.csv"
    hashes[pl.name] = hashlib.sha256(pl.read_bytes()).hexdigest()
    flags = np.asarray(read_flags(pl))
    if len(flags) != 1024 or not np.all(flags >> 18 == tag) or not np.all(flags & (1 << 14)):
        raise ValueError(f"Invalid frame-done-qualified PL data at {folder}")
    pl_failures = int(np.count_nonzero((flags & (1 << 15)) == 0))
    locked = [v for v in records if v["synced"]]
    errors = sum(v["bit_errors"] for v in records)
    nbits = sum(v["compared_bits"] for v in records)
    failures = sum(not v["packet_ok"] for v in records)
    lock_bits = sum(v["compared_bits"] for v in locked)
    evm = None
    if locked:
        evm = float(100*np.sqrt(sum(v["error_energy"] for v in locked)/sum(v["reference_energy"] for v in locked)))
    result = dict(dsa_db=int(atten), completed=stamp, snr_db=float(10*np.log10((on-noise)/noise)),
                  on_65mhz_linear=on, off_65mhz_linear=noise, off_windows=len(noise_power),
                  frames=len(records), synced=len(locked), compared_bits=nbits, bit_errors=errors,
                  ber=errors/nbits, zero_ber_upper95=zero_upper(nbits) if not errors else None,
                  synced_bits=lock_bits, synced_bit_errors=sum(v["bit_errors"] for v in locked),
                  rx_packet_errors=failures, rx_per=failures/len(records), evm_rms_percent=evm,
                  pl_decisions=len(flags), pl_crc_errors=pl_failures, pl_per=pl_failures/len(flags),
                  zero_pl_per_upper95=zero_upper(len(flags)) if not pl_failures else None)
    write_rows(folder/"frame_metrics.csv", records)
    save_json(folder/"raw_hashes.json", hashes)
    save_json(folder/"CommunicationMetrics.json", result)
    return result


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("run", type=Path)
    cli.add_argument("--level", help="Process only this named capture directory")
    cli.add_argument("--project", type=Path, default=repo.parent/"07.test/ofdm_5200")
    args = cli.parse_args()
    cfg = read_json(args.project/"tx.json")
    rom_path = args.project/"ofdm_tx.mem"
    if hashlib.sha256(rom_path.read_bytes()).hexdigest() != cfg["rom_sha256"]:
        raise ValueError("TX ROM does not match the project metadata")
    rom = [int(row, 16) for row in rom_path.read_text().splitlines() if row.strip()]
    rx = CoherentLoopbackReceiver(cfg)
    folders = [args.run/args.level] if args.level else sorted(p.parent for p in args.run.glob("dsa*/capture_complete.txt"))
    if not folders:
        raise ValueError("No completed DSA captures")
    rows = []
    for folder in folders:
        rows.append(summarize_level(folder, rx, cfg, rom))
        print(json.dumps(rows[-1]), flush=True)
    if not args.level:
        write_rows(args.run/"ber_curve.csv", rows)
        save_json(args.run/"ber_curve.json", rows)


if __name__ == "__main__":
    main()


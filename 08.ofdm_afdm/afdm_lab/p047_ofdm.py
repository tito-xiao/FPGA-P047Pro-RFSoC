"""Prepare a known-data OFDM loopback for the P047Pro bare-metal RF example."""
import argparse
import csv
import json
from pathlib import Path
import shutil

import numpy as np

from .core import Config
from .iqio import sha256
from .link import build_frame, capacity, decode_capture
from .vivado_project import copy_project_sources


STREAM_RATE_HZ = 245_760_000
OVERSAMPLE = 4
CFG = Config(n=32, prefix=8, c1=0, c2=0, training_blocks=2, data_blocks=8,
             sample_rate_hz=STREAM_RATE_HZ / OVERSAMPLE)
BOARD_FILES = Path(__file__).resolve().parents[1] / 'hardware' / 'p047_ofdm'
VENDOR_PROJECT = 'PZ_RF47DR'
PROJECT = 'ofdm_1000'


def pack_waveform(payload, sequence, peak):
    wave, _ = build_frame(payload, sequence, CFG)
    # Fourier interpolation of the periodic record. The ROM replays the same
    # period without a gap. Original samples occur every OVERSAMPLE positions.
    spectrum = np.fft.fftshift(np.fft.fft(wave))
    pad = wave.size * (OVERSAMPLE - 1) // 2
    samples = OVERSAMPLE * np.fft.ifft(np.fft.ifftshift(np.pad(spectrum, (pad, pad))))
    iq = np.column_stack([samples.real, samples.imag])
    scale = 32767 * peak / np.max(np.abs(iq))
    lanes = np.rint(iq * scale).astype('<i2').view('<u2').reshape(-1, 8)
    # Lane 0 is the least significant 16-bit field of each 128-bit DAC word.
    return [''.join(f'{value:04X}' for value in row[::-1]) for row in lanes], scale


def make_vectors(directory, payload, sequence, peak):
    words, scale = pack_waveform(payload, sequence, peak)
    directory.mkdir(parents=True)
    mem = directory / 'ofdm_tx.mem'
    mem.write_text('\n'.join(words) + '\n', encoding='ascii')
    metadata = dict(config=CFG.to_dict(), stream_rate_hz=STREAM_RATE_HZ,
                    oversample=OVERSAMPLE, words=len(words), sequence=sequence,
                    payload_hex=payload.hex(), counts_per_unit=scale,
                    peak_fraction=peak, rom_sha256=sha256(mem))
    (directory / 'tx.json').write_text(json.dumps(metadata, indent=2), encoding='utf-8')
    # Testbench reference is the original payload, independent of RX decisions.
    expected = bytes([len(payload)]) + payload.ljust(capacity(CFG), b'\0')
    (directory / 'ofdm_expected.mem').write_text(
        ''.join(f'{byte:02X}\n' for byte in expected), encoding='ascii')
    return len(words)


def prepare_project(vendor, output, payload, sequence, peak):
    top = Path('sources_1/new/rfsoc_top.v')
    source_xpr = vendor / (VENDOR_PROJECT + '.xpr')
    destination_xpr = output / (PROJECT + '.xpr')
    original = (source_xpr.with_suffix('.srcs') / top).read_text(encoding='utf-8')
    begin, tail = original.split('//tx dds\n', 1)
    if 'dds_compiler_0 dds_compiler_0' not in tail or 'ila_0 ila_0 (' not in tail:
        raise ValueError('Unexpected vendor top; verify the PZ_RF47DR revision')
    # Only GPIO 1:0 reach package pins (LMK reset/sync). The stock seven-bit
    # bidirectional buffer pads five pins with constants and creates drivers on them.
    gpio_start = begin.index('ad_iobuf #(.DATA_WIDTH(7))')
    gpio_end = begin.index('}));', gpio_start) + len('}));')
    gpio = ("assign gpio_tri_i[15:2] = 14'b0;\n"
            "ad_iobuf #(.DATA_WIDTH(2)) i_iobuf (\n"
            "    .dio_t(gpio_tri_t[1:0]), .dio_i(gpio_tri_o[1:0]),\n"
            "    .dio_o(gpio_tri_i[1:0]), .dio_p({lmk_reset, lmk_sync})\n"
            ");")
    begin = begin[:gpio_start] + gpio + begin[gpio_end:]
    if output.resolve().is_relative_to(vendor.resolve()):
        raise ValueError('Place the derived project outside the vendor tree')

    count = make_vectors(output, payload, sequence, peak)
    copy_project_sources(source_xpr, destination_xpr)
    fragment = (BOARD_FILES / 'top_replay.vh').read_text(encoding='ascii')
    (destination_xpr.with_suffix('.srcs') / top).write_text(begin + fragment.replace('@WORDS@', str(count)), encoding='utf-8')
    for name in ('p047_ofdm_replay.v', 'p047_ofdm_rx.v', 'tb_p047_ofdm_rx.sv', 'build.tcl'):
        shutil.copy2(BOARD_FILES / name, output / name)


def install_tcl_controls(vendor, project, muted_elf):
    """Install project-local controls and the two field-tested 1 GHz boot images."""
    has_project = any((project / (name + '.xpr')).is_file() for name in (PROJECT, VENDOR_PROJECT))
    if not has_project or not (project / 'p047_ofdm_replay.v').is_file():
        raise ValueError(f'Missing the 1 GHz OFDM project in {project}')
    fsbl = vendor / 'Vitis/rfsoc_top/export/rfsoc_top/sw/rfsoc_top/boot/fsbl.elf'
    firmware = (
        (fsbl, 'fsbl.elf', '3c568daf0e9b30208d546ca5a84e3422021b12db9c1e908e2a20739c8afa222a'),
        (muted_elf, 'p047_1g_muted.elf', '6c9cfb2416bb18774355103f14fefa3444324902b41c0bfdb5e88e171273c274'),
    )
    for source, _, digest in firmware:
        if sha256(source) != digest:
            raise ValueError(f'Unrecognized 1 GHz firmware: {source}')
    (project / 'firmware').mkdir(exist_ok=True)
    for source, name, _ in firmware:
        destination = project / 'firmware' / name
        if source.resolve() != destination.resolve():
            shutil.copy2(source, destination)
    controls = BOARD_FILES / 'coax_1000'
    shutil.copy2(controls / 'control.tcl', project / 'control.tcl')
    wrappers = project / 'vivado_tx'
    wrappers.mkdir(exist_ok=True)
    shutil.copy2(controls / 'run_action.tcl', wrappers)
    # The four Vivado menu entry points dispatch the same actions for both carriers.
    for name in ('configure.tcl', 'start.tcl', 'stop.tcl', 'status.tcl'):
        shutil.copy2(BOARD_FILES / 'coax_5200' / 'vivado_tx' / name, wrappers)


def probe_column(headers, name, width):
    suffix = f'{name}[{width - 1}:0]'
    matches = [key for key in headers if key in (name, suffix)
               or key.endswith(('/' + name, '/' + suffix))]
    if len(matches) != 1:
        raise ValueError(f'Expected one {name} column. Export complete ILA data in hex.')
    return matches[0]


def read_capture(path):
    words = []
    rows = 0
    first_beats = 0
    missing_adc = 0
    started = False
    with path.open(encoding='utf-8-sig', newline='') as stream:
        reader = csv.DictReader(stream)
        samples = probe_column(reader.fieldnames or [], 'ofdm_probe_samples', 256)
        flags = probe_column(reader.fieldnames or [], 'ofdm_probe_flags', 26)
        for row in reader:
            if (row[flags] or '').strip().lower() in ('hex', 'hexadecimal'):
                continue
            rows += 1
            flag = int(row[flags], 16)
            first_beats += int((flag & 0x1c) == 0x1c)
            valid = flag & 3
            if valid in (1, 2):
                raise ValueError(f'ADC I/Q valid mismatch in capture row {rows}')
            if not valid:
                missing_adc += 1
                if started:
                    raise ValueError(f'ADC valid gap in capture row {rows}')
                continue
            started = True
            word = int(row[samples], 16)
            if not 0 <= word < 1 << 256:
                raise ValueError(f'Invalid sample width in capture row {rows}')
            words.append([(word >> (16 * lane)) & 0xffff for lane in range(8)])
    if not words:
        raise ValueError('No simultaneous I/Q valid samples captured')
    lanes = np.asarray(words, dtype=np.uint16).view(np.int16).astype(float) / 32768
    iq = (lanes[:, :4] + 1j * lanes[:, 4:]).reshape(-1)
    return iq, dict(rows=rows, adc_samples=int(iq.size), initial_invalid_rows=missing_adc,
                    observed_tx_frame_starts=first_beats)


def receive(iq, metadata):
    expected = bytes.fromhex(metadata['payload_hex'])
    cfg = Config(**metadata['config'])
    factor = metadata['oversample']
    phases = [decode_capture(iq[phase::factor], cfg) for phase in range(factor)]
    phase, result = max(enumerate(phases), key=lambda item:
                        (len(item[1]['frames']),
                         sum(f['sync_score'] for f in item[1]['frames'])))
    frames = []
    for frame in result['frames']:
        payload = frame['payload']
        aligned = frame['sequence'] == metadata['sequence'] and len(payload) == len(expected)
        errors = sum((a ^ b).bit_count() for a, b in zip(payload, expected)) if aligned else None
        frames.append(dict(sequence=frame['sequence'], crc_ok=True, rx_hex=payload.hex(),
                           text=payload.decode('utf-8', errors='replace'),
                           sample_offset=frame['offset'] * factor + phase,
                           sync_score=frame['sync_score'], bit_errors=errors,
                           compared_bits=len(expected) * 8 if aligned else 0,
                           match=aligned and payload == expected))
    return dict(phase=phase, frames=frames, rejected=result['rejected'],
                passed=bool(frames) and all(frame['match'] for frame in frames))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    for command in ('generate', 'prepare'):
        cmd = commands.add_parser(command)
        source = cmd.add_mutually_exclusive_group(required=True)
        source.add_argument('--text', help=f'UTF-8 message, max {capacity(CFG)} bytes')
        source.add_argument('--payload-file', type=Path)
        cmd.add_argument('--sequence', type=int, default=1)
        cmd.add_argument('--peak-fraction', type=float, default=0.12)
        cmd.add_argument('--output', type=Path, required=True, help='New output directory')
        if command == 'prepare':
            cmd.add_argument('--vendor', type=Path, required=True)
            cmd.add_argument('--muted-elf', type=Path, help='Install 1 GHz manual board controls with this verified ELF')
    controls = commands.add_parser('controls', help='Install manual Tcl controls in an existing 1 GHz project')
    controls.add_argument('--vendor', type=Path, required=True)
    controls.add_argument('--output', type=Path, required=True, help='Existing 1 GHz OFDM project directory')
    controls.add_argument('--muted-elf', type=Path, required=True)
    decode = commands.add_parser('decode')
    decode.add_argument('--capture', type=Path, required=True, help='ILA CSV exported in hex')
    decode.add_argument('--tx', type=Path, required=True, help='tx.json from the programmed build')
    args = parser.parse_args()
    try:
        if args.command == 'controls':
            install_tcl_controls(args.vendor, args.output, args.muted_elf)
            print(f'Installed 1 GHz Tcl controls in {args.output}')
            return 0
        if args.command == 'decode':
            iq, capture = read_capture(args.capture)
            result = receive(iq, json.loads(args.tx.read_text(encoding='utf-8')))
            print(json.dumps(dict(capture=capture, **result), indent=2, ensure_ascii=True))
            return int(not result['passed'])

        if not 0 < args.peak_fraction < 1:
            raise ValueError('Peak fraction must be greater than 0 and less than 1')
        payload = args.text.encode('utf-8') if args.text is not None else args.payload_file.read_bytes()
        if args.command == 'prepare':
            prepare_project(args.vendor, args.output, payload, args.sequence, args.peak_fraction)
            if args.muted_elf is not None:
                install_tcl_controls(args.vendor, args.output, args.muted_elf)
        else:
            make_vectors(args.output, payload, args.sequence, args.peak_fraction)
        print(f'Prepared {len(payload)} payload bytes (sequence {args.sequence}) in {args.output}')
    except (ValueError, OSError) as error:
        parser.exit(2, f'{error}\n')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

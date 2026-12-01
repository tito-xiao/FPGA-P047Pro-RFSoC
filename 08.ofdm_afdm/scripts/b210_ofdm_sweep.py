# -*- coding: utf-8 -*-
"""5.2 GHz RX-only swept spectrum for the Windows GNU Radio 3.7 installation."""
from __future__ import division, print_function, unicode_literals

import argparse
import datetime
import json
import sys
import threading
import time

import numpy as np
from b210_rx_stream import BurstReceiver, IncompleteBurst


SERIAL = "193958"
CENTER = 5200e6
RATE = 10e6
GAIN = 25.0
BIN = 0.5e6
FFT_SIZE = 2000
FRAMES = 24
DISCARD = 4096
RF = np.arange(CENTER - 50e6 + BIN / 2, CENTER + 50e6, BIN)
CHANNEL = np.abs(RF - CENTER) < 32.5e6
WINDOW = np.hanning(FFT_SIZE)
OFFSETS = range(-48, 49, 3)


def db(power):
    return 10 * np.log10(np.maximum(power, 1e-30))


def collect_bins(samples, center, rate):
    """Integrate window-normalized FFT power into equal-width RF bands."""
    frames = samples.reshape(FRAMES, FFT_SIZE)
    spectra = np.fft.fft(frames * WINDOW, axis=1)
    power = np.mean(np.abs(spectra) ** 2, axis=0) / (FFT_SIZE * np.sum(WINDOW ** 2))
    freq = center + np.fft.fftfreq(FFT_SIZE, 1 / rate)
    edges = RF[0] - BIN / 2 + np.arange(RF.size + 1) * BIN
    total = np.histogram(freq, bins=edges, weights=power)[0]
    counts = np.histogram(freq, bins=edges)[0]
    # Use complete bands away from both the zero-IF spur and the filter edges.
    distance = np.abs(RF - center)
    keep = (distance >= 0.74e6) & (distance <= 3.76e6) & (counts > 0)
    total[keep] *= BIN / (counts[keep] * (rate / FFT_SIZE))
    return keep, total[keep]


def make_receiver():
    source = BurstReceiver(SERIAL, RATE, GAIN)
    rate, gain, bw, antenna = source.rate, source.gain, source.bandwidth, source.antenna
    if abs(rate - RATE) > 10 or abs(gain - GAIN) > 0.1 or antenna != "RX2" or bw < 8e6:
        source.close()
        raise RuntimeError("Unexpected RX settings: rate=%s gain=%s antenna=%s BW=%s" %
                           (rate, gain, antenna, bw))
    return source, dict(rate_hz=rate, gain_db=gain, analog_bw_hz=bw, antenna=antenna,
                        channel=0, serial=SERIAL, center_hz=CENTER)


def sweep(source, settings, cancel):
    sums = np.zeros(RF.size)
    hits = np.zeros(RF.size, dtype=int)
    actual_centers = []
    peak_iq = 0.0
    correlations = {}
    started = time.time()
    rate = settings["rate_hz"]
    for offset in OFFSETS:
        if cancel.is_set():
            return None
        target = CENTER + offset * 1e6
        center = source.tune(target)
        if abs(center - target) > 1e3:
            raise RuntimeError("Retune failed at %.3f MHz" % (target / 1e6))
        time.sleep(0.012)
        n = DISCARD + FFT_SIZE * FRAMES
        samples = source.capture(n)
        if samples.size != n or not np.isfinite(samples).all():
            raise RuntimeError("Invalid I/Q capture at %.3f MHz" % (center / 1e6))
        samples = samples[DISCARD:]
        peak_iq = max(peak_iq, float(np.abs(samples.view(np.float32)).max()))
        keep, powers = collect_bins(samples, center, rate)
        sums[keep] += powers
        hits[keep] += 1
        actual_centers.append(center)
        if offset in (-45, 0, 45):
            ac = samples.astype(np.complex128) - samples.mean(dtype=np.complex128)
            lag = int(round(rate * 504 / 61.44e6))
            a, b = ac[:-lag], ac[lag:]
            correlations[str(offset)] = float(abs(np.vdot(a, b)) /
                                               max(np.linalg.norm(a) * np.linalg.norm(b), 1e-30))
    if np.any(hits == 0):
        raise RuntimeError("Incomplete coverage: %d missing bands" % np.sum(hits == 0))
    powers = sums / hits
    inband = np.abs(RF - CENTER) <= 25e6
    left = RF < CENTER - 38e6
    right = RF > CENTER + 38e6
    levels = db(powers)
    median = float(np.median(levels[inband]))
    result = dict(settings=settings, time_local=datetime.datetime.now().isoformat(),
                  elapsed_s=time.time() - started, bin_hz=BIN, rf_mhz=(RF / 1e6).tolist(),
                  power_per_bin_fs2=powers.tolist(), actual_centers_hz=actual_centers,
                  channel_65mhz_dbfs=float(db(powers[CHANNEL].sum())),
                  inband_median_dbfs=median, inband_minus_left_db=median - float(np.median(levels[left])),
                  inband_minus_right_db=median - float(np.median(levels[right])),
                  replay_lag_correlation=correlations, peak_abs_i_or_q=peak_iq)
    return result


def save_record(path, result):
    with open(path, "w") as stream:
        json.dump(result, stream, indent=2)


def run_window(record):
    from PyQt4 import QtCore, QtGui
    from matplotlib import rcParams
    from matplotlib.backends.backend_qt4agg import FigureCanvasQTAgg
    from matplotlib.figure import Figure
    rcParams["font.sans-serif"] = ["Microsoft YaHei", "SimHei", "DejaVu Sans"]
    rcParams["axes.unicode_minus"] = False

    class ReceiverThread(QtCore.QThread):
        measured = QtCore.pyqtSignal(object)
        failed = QtCore.pyqtSignal(object)

        def __init__(self, parent):
            QtCore.QThread.__init__(self, parent)
            self.cancel = threading.Event()

        def run(self):
            source = None
            interrupted = 0
            try:
                while not self.cancel.is_set():
                    if source is None:
                        source, settings = make_receiver()
                    try:
                        result = sweep(source, settings, self.cancel)
                    except IncompleteBurst as exc:
                        source.close()
                        source = None
                        interrupted += 1
                        if interrupted >= 3:
                            raise
                        print("Discarding incomplete sweep: %s" % exc, file=sys.stderr)
                        continue
                    if result is not None:
                        interrupted = 0
                        self.measured.emit(result)
            except Exception as exc:
                self.failed.emit(str(exc))
            finally:
                if source is not None:
                    source.close()

    class Spectrum(QtGui.QWidget):
        def __init__(self):
            QtGui.QWidget.__init__(self)
            self.setWindowTitle("B210 5.2 GHz OFDM")
            self.resize(1000, 640)
            self.latest = None
            self.reference = None
            self.offset = None
            self.record = record
            self.bounds = None
            self.figure = Figure(figsize=(9, 5))
            self.figure.subplots_adjust(left=0.12, right=0.97, bottom=0.15, top=0.92)
            self.axes = self.figure.add_subplot(111)
            self.axes.set_xlim(5150, 5250)
            self.axes.ticklabel_format(axis="x", useOffset=False)
            self.axes.set_xlabel("射频频率 (MHz)")
            self.axes.set_title("B210 RX2    5.2 GHz OFDM")
            self.axes.set_ylabel("相对满量程功率 (dBFS / 500 kHz)")
            self.axes.grid(True, alpha=0.27)
            self.trace, = self.axes.plot([], [], color="#175f99", lw=1.6, label="当前扫频")
            self.overlay, = self.axes.plot([], [], color="#a7621b", lw=1.15, label="保留的对照")
            self.canvas = FigureCanvasQTAgg(self.figure)
            self.status = QtGui.QLabel("正在打开 RX2 并扫描 5150–5250 MHz…")
            self.status.setWordWrap(True)
            root = QtGui.QVBoxLayout(self)
            root.addWidget(self.canvas, 1)
            root.addWidget(self.status)
            row = QtGui.QHBoxLayout()
            root.addLayout(row)
            for title, action in (("保留当前作对照", self.keep), ("适配纵轴", self.fit),
                                  ("校准 dBm…", self.calibrate), ("显示 dBFS", self.relative)):
                button = QtGui.QPushButton(title)
                button.clicked.connect(action)
                row.addWidget(button)
            self.worker = ReceiverThread(self)
            self.worker.measured.connect(self.received)
            self.worker.failed.connect(self.report_error)
            self.worker.start()

        def report_error(self, message):
            self.status.setText("采集已停止。%s" % message)
            print("RX error: %s" % message, file=sys.stderr)

        def received(self, result):
            self.latest = result
            if self.record:
                try:
                    save_record(self.record, result)
                except IOError as exc:
                    print("Could not save sweep: %s" % exc, file=sys.stderr)
                self.record = None
            self.render()

        def keep(self):
            if self.latest is not None:
                self.reference = self.latest
                self.fit()

        def fit(self):
            self.bounds = None
            self.render()

        def calibrate(self):
            if self.latest is None:
                return
            anchor = self.latest
            if anchor["peak_abs_i_or_q"] >= 0.98:
                QtGui.QMessageBox.warning(self, "校准", "接收样点接近满量程，当前扫频无法作为功率参考。")
                return
            value, ok = QtGui.QInputDialog.getText(
                self, "校准本次接收",
                "保持发射、线缆和接收设置一致。输入在 RX2 接口位置测得的\n"
                "以 5200 MHz 为中心、带宽 65 MHz 的信道总功率 (dBm)。")
            if not ok:
                return
            try:
                known = float(str(value).strip())
                if not np.isfinite(known):
                    raise ValueError()
            except (TypeError, ValueError):
                QtGui.QMessageBox.warning(self, "校准", "请输入有效的 dBm 数值。")
                return
            self.offset = known - anchor["channel_65mhz_dbfs"]
            self.axes.set_ylabel("估算输入功率 (dBm / 500 kHz)")
            self.fit()

        def relative(self):
            self.offset = None
            self.axes.set_ylabel("相对满量程功率 (dBFS / 500 kHz)")
            self.fit()

        def render(self):
            if self.latest is None:
                return
            result = self.latest
            shift = 0 if self.offset is None else self.offset
            y = db(result["power_per_bin_fs2"]) + shift
            self.trace.set_data(RF / 1e6, y)
            values = y
            if self.reference is not None:
                baseline = db(self.reference["power_per_bin_fs2"]) + shift
                self.overlay.set_data(RF / 1e6, baseline)
                values = np.r_[y, baseline]
                if self.axes.get_legend() is None:
                    self.axes.legend(loc="upper right", fontsize=9)
            if self.bounds is None or values.min() < self.bounds[0] or values.max() > self.bounds[1]:
                low = 5 * np.floor((values.min() - 4) / 5)
                high = max(low + 25, 5 * np.ceil((values.max() + 4) / 5))
                if self.bounds is not None:
                    low, high = min(low, self.bounds[0]), max(high, self.bounds[1])
                self.bounds = (low, high)
                self.axes.set_ylim(low, high)
            unit = "dBFS" if self.offset is None else "dBm (单点校准估算)"
            status = ("RX2  ·  实际 %.1f MS/s  ·  增益 %.0f dB  ·  一轮 %.1f s  ·  "
                      "65 MHz 信道总功率 %.1f %s" %
                      (result["settings"]["rate_hz"] / 1e6, result["settings"]["gain_db"],
                       result["elapsed_s"], result["channel_65mhz_dbfs"] + shift, unit))
            if self.reference is not None:
                status += "  ·  较对照 %+.1f dB" % (result["channel_65mhz_dbfs"] -
                                                    self.reference["channel_65mhz_dbfs"])
            if result["peak_abs_i_or_q"] >= 0.98:
                status += "  ·  样点接近满量程"
            self.status.setText(status)
            self.canvas.draw_idle()

        def closeEvent(self, event):
            self.worker.cancel.set()
            self.worker.wait()
            event.accept()

    app = QtGui.QApplication(sys.argv[:1])
    window = Spectrum()
    window.show()
    return app.exec_()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="B210 RX2 swept spectrum around 5200 MHz")
    parser.add_argument("--record-first", help="save the first complete sweep as JSON")
    parser.add_argument("--once", metavar="JSON", help="measure one sweep without a window")
    options = parser.parse_args()
    if options.once:
        usrp, configuration = make_receiver()
        try:
            save_record(options.once, sweep(usrp, configuration, threading.Event()))
        finally:
            usrp.close()
    else:
        sys.exit(run_window(options.record_first))

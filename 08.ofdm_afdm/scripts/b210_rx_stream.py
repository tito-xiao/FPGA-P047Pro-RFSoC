"""Receive complete finite bursts through the UHD 3.14 C API on Windows."""
import ctypes as ct
import time

import numpy as np


class IncompleteBurst(RuntimeError):
    pass


class StreamArgs(ct.Structure):
    _fields_ = [("cpu_format", ct.c_char_p), ("wire_format", ct.c_char_p),
                ("args", ct.c_char_p), ("channels", ct.POINTER(ct.c_size_t)), ("count", ct.c_int)]


class TuneRequest(ct.Structure):
    _fields_ = [("frequency", ct.c_double), ("rf_policy", ct.c_int), ("rf", ct.c_double),
                ("dsp_policy", ct.c_int), ("dsp", ct.c_double), ("args", ct.c_char_p)]


class StreamCommand(ct.Structure):
    _fields_ = [("mode", ct.c_int), ("count", ct.c_size_t), ("now", ct.c_bool),
                ("seconds", ct.c_int64), ("fraction", ct.c_double)]


class BurstReceiver(object):
    def __init__(self, serial, rate, gain):
        h, size, real, string = ct.c_void_p, ct.c_size_t, ct.c_double, ct.c_char_p
        ptr = ct.POINTER
        self.lib = ct.CDLL("uhd.dll")
        signatures = {
            "usrp_make": [ptr(h), string], "usrp_free": [ptr(h)],
            "rx_streamer_make": [ptr(h)], "rx_streamer_free": [ptr(h)],
            "rx_metadata_make": [ptr(h)], "rx_metadata_free": [ptr(h)],
            "sensor_value_make": [ptr(h)], "sensor_value_free": [ptr(h)],
            "usrp_set_rx_rate": [h, real, size], "usrp_get_rx_rate": [h, size, ptr(real)],
            "usrp_set_rx_gain": [h, real, size, string], "usrp_get_rx_gain": [h, size, string, ptr(real)],
            "usrp_set_rx_bandwidth": [h, real, size], "usrp_get_rx_bandwidth": [h, size, ptr(real)],
            "usrp_set_rx_antenna": [h, string, size], "usrp_get_rx_antenna": [h, size, string, size],
            "usrp_set_rx_freq": [h, ptr(TuneRequest), size, ptr(real)],
            "usrp_get_rx_freq": [h, size, ptr(real)],
            "usrp_get_rx_sensor": [h, string, size, ptr(h)], "sensor_value_to_bool": [h, ptr(ct.c_bool)],
            "usrp_get_rx_stream": [h, ptr(StreamArgs), h],
            "rx_streamer_issue_stream_cmd": [h, ptr(StreamCommand)],
            "rx_streamer_recv": [h, ptr(h), size, ptr(h), real, ct.c_bool, ptr(size)],
            "rx_metadata_error_code": [h, ptr(ct.c_int)], "get_last_error": [string, size],
        }
        for name, types in signatures.items():
            getattr(self.lib, "uhd_" + name).argtypes = types
        self.handles = []
        try:
            self.device = self.handle("usrp", ("type=b200,serial=" + serial).encode("ascii"))
            self.streamer = self.handle("rx_streamer")
            self.metadata = self.handle("rx_metadata")
            self.sensor = self.handle("sensor_value")
            self.call("usrp_set_rx_rate", self.device, rate, 0)
            self.call("usrp_set_rx_antenna", self.device, b"RX2", 0)
            self.call("usrp_set_rx_gain", self.device, gain, 0, b"")
            self.call("usrp_set_rx_bandwidth", self.device, rate, 0)
            self.rate = self.number("usrp_get_rx_rate")
            self.gain = self.number("usrp_get_rx_gain", b"")
            self.bandwidth = self.number("usrp_get_rx_bandwidth")
            ant = ct.create_string_buffer(32)
            self.call("usrp_get_rx_antenna", self.device, 0, ant, len(ant))
            self.antenna = ant.value.decode("ascii")
            channel = size(0)
            args = StreamArgs(b"fc32", b"sc16", b"", ct.pointer(channel), 1)
            self.call("usrp_get_rx_stream", self.device, ct.byref(args), self.streamer)
        except Exception:
            self.close()
            raise

    def call(self, name, *args):
        code = getattr(self.lib, "uhd_" + name)(*args)
        if code:
            msg = ct.create_string_buffer(512)
            self.lib.uhd_get_last_error(msg, len(msg))
            raise RuntimeError("%s: %s (%d)" % (name, msg.value, code))

    def handle(self, name, *args):
        obj = ct.c_void_p()
        self.call(name + "_make", ct.byref(obj), *args)
        self.handles.append((name, obj))
        return obj

    def number(self, name, *extra):
        value = ct.c_double()
        self.call(name, self.device, 0, *(extra + (ct.byref(value),)))
        return value.value

    def tune(self, target):
        # UHD_TUNE_REQUEST_POLICY_AUTO for RF and DSP; result contains five doubles.
        request = TuneRequest(target, 65, 0, 65, 0, b"")
        self.call("usrp_set_rx_freq", self.device, ct.byref(request), 0, (ct.c_double * 5)())
        center = self.number("usrp_get_rx_freq")
        deadline = time.time() + 1.2
        locked = ct.c_bool()
        while True:
            self.call("usrp_get_rx_sensor", self.device, b"lo_locked", 0, ct.byref(self.sensor))
            self.call("sensor_value_to_bool", self.sensor, ct.byref(locked))
            if locked.value:
                return center
            if time.time() >= deadline:
                raise RuntimeError("RX LO not locked at %.3f MHz" % (center / 1e6))
            time.sleep(0.01)

    def capture(self, count):
        samples = np.empty(count, dtype=np.complex64)
        command = StreamCommand(100, count, True, 0, 0)  # NUM_SAMPS_AND_DONE
        self.call("rx_streamer_issue_stream_cmd", self.streamer, ct.byref(command))
        received = 0
        while received < count:
            ptr = ct.c_void_p(samples.ctypes.data + received * samples.itemsize)
            got = ct.c_size_t()
            error = ct.c_int()
            self.call("rx_streamer_recv", self.streamer, ct.byref(ptr), count - received,
                      ct.byref(self.metadata), 1.0, False, ct.byref(got))
            self.call("rx_metadata_error_code", self.metadata, ct.byref(error))
            if error.value or not 0 < got.value <= count - received:
                raise IncompleteBurst("RX burst interrupted: metadata=%d samples=%d/%d" %
                                      (error.value, received, count))
            received += got.value
        return samples

    def close(self):
        while self.handles:
            name, obj = self.handles.pop()
            getattr(self.lib, "uhd_" + name + "_free")(ct.byref(obj))

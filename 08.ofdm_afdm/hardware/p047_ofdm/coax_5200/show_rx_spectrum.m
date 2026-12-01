function deltaDb = show_rx_spectrum(onName, dataFolder)
% Draw the time trace and spectrum directly from a P047Pro ILA capture and its companion manifest.
% Run this file for the CRC-triggered capture shown in Vivado.
% show_rx_spectrum("rx.csv") reproduces the original free-triggered spectrum.
if nargin < 1, onName = "pl_bytes.csv"; end
if nargin < 2, dataFolder = fileparts(mfilename('fullpath')); end
manifest = jsondecode(fileread(fullfile(dataFolder, 'tx.json')));
fs = manifest.stream_rate_hz;
centerMHz = manifest.rf_center_mhz;
n = 512;
[iq, trigger] = readIQ(fullfile(dataFolder, onName));
background = readIQ(fullfile(dataFolder, "rx_off.csv"));

on = averagedSpectrum(iq, fs, n);
off = averagedSpectrum(background, fs, n);
frequency = centerMHz + (-n/2:n/2-1)' * fs / n / 1e6;
band = abs(frequency - centerMHz) <= 25;
deltaDb = 10 * log10(sum(on(band)) / sum(off(band)));
reference = max(on);

figure('Name', 'P047Pro 板载 ADC 接收波形', 'NumberTitle', 'off');
tiledlayout(2, 1, 'TileSpacing', 'compact');
nexttile;
samples = max(1, trigger-64):min(numel(iq), trigger+64);
timeUs = (samples-trigger) * 1e6 / fs;
plot(timeUs, real(iq(samples)), timeUs, imag(iq(samples)));
grid on; axis tight;
xline(0, ':', 'ILA 触发', 'HandleVisibility', 'off');
xlabel('相对触发时间 (µs)'); ylabel('ADC 计数');
title("接收 I/Q · " + string(onName), 'Interpreter', 'none');
legend('I', 'Q', 'Location', 'best');

nexttile;
plot(frequency, 10*log10(on/reference), frequency, 10*log10(off/reference), 'LineWidth', 1.2);
grid on; xlim(centerMHz + [-50 50]);
xlabel('折算射频频率 (MHz)'); ylabel('相对频谱功率 (dB)');
title(sprintf('P047Pro 同轴回环 · %.0f–%.0f MHz 带内功率开关差 %.2f dB', centerMHz-25, centerMHz+25, deltaDb));
legend('开播', '停发背景', 'Location', 'best');
fprintf('%s · %d 个开播复样点 · %.0f MHz 中心 · 开关差 %.2f dB\n', onName, numel(iq), centerMHz, deltaDb);
end

function [iq, trigger] = readIQ(path)
% Preserve 256-bit hexadecimal words as text, including their leading zeros.
opts = detectImportOptions(path, 'VariableNamingRule', 'preserve');
opts.VariableNamesLine = 1;
opts.DataLines = [3 Inf];
opts = setvartype(opts, opts.VariableNames, 'string');
t = readtable(path, opts);
names = regexprep(string(t.Properties.VariableNames), '^.*/|\[\d+:\d+\]$', '');
sampleColumn = names == "ofdm_probe_samples";
flagColumn = names == "ofdm_probe_flags";
assert(nnz(sampleColumn)==1 && nnz(flagColumn)==1, '请用十六进制导出完整 samples 和 flags 总线。');
valid = bitand(hex2dec(t{:,flagColumn}), 3);
first = find(valid == 3, 1);
assert(~isempty(first) && all(valid(1:first-1)==0) && all(valid(first:end)==3), ...
    '采样中缺少连续、同时有效的 I/Q。');
packed = char(pad(t{first:end,sampleColumn}, 64, 'left', '0'));
values = zeros(8, size(packed,1));
for k = 0:7
    word = hex2dec(packed(:, (61:64)-4*k));
    word(word >= 32768) = word(word >= 32768) - 65536;
    values(k+1,:) = word.';
end
iq = reshape(complex(values(1:4,:), values(5:8,:)), [], 1);
if nargout > 1
    triggerBeat = find(t{first:end, "TRIGGER"} == "1", 1);
    assert(~isempty(triggerBeat), '采样文件中缺少 ILA 触发点。');
    trigger = 4*(triggerBeat-1) + 1;
end
end

function power = averagedSpectrum(iq, fs, n)
assert(numel(iq) >= n, '每次采集至少需要 512 个有效复样点。');
window = (1 - cos(2*pi*(0:n-1)'/(n-1))) / 2;
segments = (1:n)' + (0:n/2:numel(iq)-n);
transformed = fft(iq(segments) .* window, n, 1);
power = fftshift(mean(abs(transformed).^2, 2)) / (fs*sum(window.^2));
end

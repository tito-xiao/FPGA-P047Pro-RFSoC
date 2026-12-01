function plot_ber(captureDir)
% Plot counts from measured J14 waveforms and from FPGA frame-done decisions.
T = readtable(fullfile(captureDir,'ber_curve.csv'));
T = sortrows(T,'snr_db');
fig = figure('Visible','off','Color','white','Units','pixels','Position',[0 0 1120 530]);
chart = tiledlayout(fig,1,2,'TileSpacing','compact','Padding','compact');
set(chart,'Units','normalized','OuterPosition',[0.02 0.115 0.964 0.86]);
blue = [0.03 0.34 0.56];
orange = [0.69 0.27 0.05];
plot_count(nexttile(chart), T.snr_db,T.bit_errors,T.compared_bits,'载荷 BER', ...
    '接收 I/Q 解调',blue,1e-5);
plot_count(nexttile(chart), T.snr_db,T.pl_crc_errors,T.pl_decisions,'误包率（PER）', ...
    'FPGA 的 CRC 判决',orange,1e-3);
title(chart,'5.2 GHz OFDM 同轴回环的误码率与误包率', ...
    'FontName','Microsoft YaHei','FontSize',17,'FontWeight','bold');
subtitle(chart,sprintf('P047Pro J22 → J14     |     每档 %s 个载荷位、%d 次 FPGA 判决', ...
    sprintf('%d',T.compared_bits(1)),T.pl_decisions(1)), ...
    'FontName','Microsoft YaHei','FontSize',11);
annotation(fig,'textbox',[0.08 0.005 0.85 0.07], ...
    'String','倒三角表示该档观测到 0 次错误，纵坐标为单侧 95% 二项统计上限（独立试次假设）。', ...
    'EdgeColor','none','HorizontalAlignment','center','FontName','Microsoft YaHei', ...
    'FontSize',10,'Color',[0.23 0.27 0.32]);
exportgraphics(fig,fullfile(captureDir,'ber_curve.png'),'Resolution',145,'BackgroundColor','white');
close(fig);
end

function plot_count(ax,x,nerr,ntotal,ylab,heading,clr,floorRate)
hold(ax,'on');
ax.YScale = 'log';
r = nerr./ntotal;
zero = nerr == 0;
r(zero) = NaN;  % Do not draw a measured rate at the confidence limit.
plot(ax,x,r,'-o','Color',clr,'MarkerFaceColor',clr,'LineWidth',1.6,'MarkerSize',6);
if any(zero)
    bound = -expm1(log(0.05)./ntotal(zero));
    plot(ax,x(zero),bound,'v','Color',clr,'MarkerFaceColor','white','LineWidth',1.6,'MarkerSize',8);
end
xlim(ax,[min(0,5*floor(min(x)/5)) 5*ceil(max(x)/5)]);
ylim(ax,[floorRate 1.55]);
ax.FontName = 'Microsoft YaHei';
ax.FontSize = 10.5;
ax.Box = 'off';
ax.XGrid = 'on';
ax.YGrid = 'on';
ax.YMinorGrid = 'off';
ax.GridAlpha = 0.16;
xlabel(ax,'J14 接收带内 SNR（dB，65 MHz）');
ylabel(ax,ylab);
title(ax,heading,'FontWeight','normal','FontSize',12);
end


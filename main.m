% ===================================================
% モジュール化: フレーム同期画像復元
% ===================================================
clear; clc;

% --- 1. 設定の読み込み ---
cfg = config.getDefaultConfig();

% --- 2. データの読み込み ＆ 時間単位の自動補正 ---
[t_raw, y_raw, Fs_meas] = io.loadWaveformData(cfg);

% --- 3. 参照波形の構築 ---
% スーパープレアンブル (Order 13)
[sp_ref, E_sp_r] = signal.generatePreambleRef(...
    cfg.preamble.super.order, cfg.preamble.super.taps, false, Fs_meas, cfg);

% フレームプレアンブル (Order 8, ダミービットあり)
[fp_ref, E_fp_r] = signal.generatePreambleRef(...
    cfg.preamble.frame.order, cfg.preamble.frame.taps, true, Fs_meas, cfg);

% --- 4. スーパープレアンブル探索 (ZNCC) ---
t_super_start = signal.detectSuperPreamble(y_raw, t_raw, Fs_meas, sp_ref, E_sp_r, cfg);

% --- 5. フレーム同期・画像データ切り出し ＆ 再構成 ---
[recoveredImages, frameBoundaries] = reconstruct.extractFrames(...
    t_raw, y_raw, t_super_start, fp_ref, E_fp_r, cfg);

% --- 5.5 評価指標の計算 (Evaluation) ---
% ビット深度に応じたフォルダパスを自動生成
dataFolderName = sprintf('%dbit_reconstruct', cfg.bit_depth);
idealPath = fullfile('data', dataFolderName, 'ideal_images.mat');

if isfile(idealPath)
    load(idealPath, 'idealImages');
    metrics = evaluate.calculateMetrics(recoveredImages, idealImages, cfg);
else
    warning('正解データ (%s) が見つかりません。評価をスキップします。', idealPath);
end

% --- 6. プロット表示 ---
vis.plotTimeline(t_raw, y_raw, t_super_start, frameBoundaries, cfg);
vis.showImages(recoveredImages, cfg);

% 最後の画像（1000枚目）を単独のウィンドウで表示
figure('Name', 'Last Recovered Image', 'Color', [0.1 0.1 0.1]);
imshow(recoveredImages{end}, []);
title(sprintf('Frame %d (Last)', length(recoveredImages)), 'Color', 'w', 'FontSize', 14);

fprintf('\n========================================\n');
fprintf('【処理完了】モジュール化された処理が正常完了しました。\n');
fprintf('========================================\n');
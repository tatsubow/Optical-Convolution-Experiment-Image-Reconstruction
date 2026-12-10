function cfg = getDefaultConfig()
    % GETDEFAULTCONFIG - 信号復元処理のための全パラメータを一元管理
    cfg = struct();
    
    % --- 1. 入出力・ファイル設定 (IO) ---
    cfg.io.csvPathPrimary  = "D:\jikken\2bit\2_1kernel_2Gbaud.csv";
    cfg.io.csvPathFallback  = "C:\Users\tatsu\tanabelab\conv_reconstruct\data\2bit_reconstruct\convolved_waveform_10GSas.csv";
    % cfg.io.csvPathPrimary  = fullfile('data/2bit_reconstruct', 'output_waveform_jikken.csv');
    % cfg.io.csvPathFallback = fullfile('data/2bit_reconstruct', 'output_waveform_jikken.csv');
    
    % --- 2. ハードウェア・サンプリング設定 (Hardware) ---
    cfg.hw.currAwgRate         = 10.0e9;             % 10.0 GSa/s
    cfg.hw.effectiveSymbolRate = 2.0e9;              % 2 Gbaud
    cfg.hw.T_sym               = 1 / cfg.hw.effectiveSymbolRate;    
    cfg.bit_depth              = 8;                  % 画像のビット深度を設定 (1, 2, 3, ..., 8)

    % --- 3. プレアンブル設定 (Preamble) ---
    % スーパープレアンブル (Order 13)
    cfg.preamble.super.order = 13;
    cfg.preamble.super.taps  = [13 12 11 8];
    cfg.preamble.super.N_sym = 8191;  % 2^13 - 1
    cfg.preamble.super.sps   = 5;
    
    % フレームプレアンブル (Order 8)
    cfg.preamble.frame.order = 8;
    cfg.preamble.frame.taps  = [8 6 5 4];
    cfg.preamble.frame.N_sym = 256;   % 2^8 - 1 + 1 (dummy)
    cfg.preamble.frame.sps   = 5;
    
    % --- 4. フレーム構成設定 (Frame Structure) ---
    cfg.frame.N_pay_sym = 1512; % 1フレームあたりのペイロードシンボル数
    cfg.frame.numImages = 100;    % 処理する総フレーム（画像）数
    cfg.frame.skipFirstFrames = 40;
    
    % --- 5. 可視化設定 (Visualization) ---
    cfg.vis.numFramesToPlot = 100; % 波形グラフに描画するフレーム数
    cfg.vis.numImagesToShow = 100; % 画像として表示するフレーム数

    % --- 6. 画像復元・カーネル設定 (Reconstruction) ---
    cfg.recon.imageHeight  = 28;
    cfg.recon.imageWidth   = 28;
    cfg.recon.kernelHeight = 2;
    cfg.recon.kernelWidth  = 1;
    cfg.recon.kernel_weights = [1; 1]; % 畳み込みなし:[1; 0] 
    cfg.recon.samplePhaseOffset = -0.35; % シンボル中心からのサンプリング位相オフセット [T_sym] (通常は0)
    
    % --- 7. ZNCC相関・探索設定 (Search Algorithm) ---
    cfg.search.maxBlockSize      = 60000000;
    cfg.search.spSearchOffset    = 400e-9; % SPピークからのエッジ探索開始幅
    cfg.search.spBgNoiseWindow   = 1e-6;   % SPエッジ閾値用の背景ノイズ計算幅
    cfg.search.fpWindowMargin    = 0.3e-6; % 各フレームのローカル探索ウィンドウ幅
    
    % スーパープレアンブルのエッジ探索フラグ
    cfg.search.enableSpEdgeSearch = false; 
end
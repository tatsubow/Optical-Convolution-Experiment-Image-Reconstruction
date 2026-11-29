function [idealImages, infoMsg, idealBaudRate] = loadOrBuildIdeal(idealPath, cfg)
    % LOADORBUILDIDEAL - 正解データ(.mat または シミュレーション.csv)を読み込み/自動生成
    
    idealPath = char(idealPath);
    [folder, name, ext] = fileparts(idealPath);
    idealBaudRate = NaN;
    
    % --- パターンA: .mat ファイルが直接選ばれた場合 ---
    if strcmpi(ext, '.mat')
        S = load(idealPath);
        if ~isfield(S, 'idealImages')
            error('選択された .mat ファイル内に変数 idealImages が見つかりません。');
        end
        idealImages = S.idealImages;
        if isfield(S, 'cacheBaudRate')
            idealBaudRate = S.cacheBaudRate;
        end
        infoMsg = sprintf('正解MATを読み込みました (%d枚)', length(idealImages));
        return;
    end
    
    % --- パターンB: シミュレーション .csv が選ばれた場合 ---
    srcInfo = dir(idealPath);
    if isempty(srcInfo)
        error('正解CSVファイルが見つかりません: %s', idealPath);
    end
    srcDatenum = srcInfo.datenum;
    
    cachePath = fullfile(folder, [name, '_ideal_cache.mat']);
    
    % 有効なキャッシュがあれば一瞬で読み込む（ボーレート情報も含む）
    if isfile(cachePath)
        try
            C = load(cachePath, 'idealImages', 'cacheBitDepth', 'cacheNumImages', ...
                'cacheDatenum', 'cacheBaudRate');
            isSameFile = abs(C.cacheDatenum - srcDatenum) < 1e-6;
            isSameBit  = (C.cacheBitDepth == cfg.bit_depth);
            hasEnough  = (C.cacheNumImages >= cfg.frame.numImages);
            if isSameFile && isSameBit && hasEnough
                idealImages   = C.idealImages;
                idealBaudRate = C.cacheBaudRate;
                infoMsg = sprintf('キャッシュから正解画像を読み込みました (%.2f Gbaud, %d枚 / 高速モード)', ...
                    idealBaudRate/1e9, length(idealImages));
                return;
            end
        catch
            % 旧キャッシュや破損キャッシュは作り直す
        end
    end
    
    % キャッシュがない場合のみCSVから再構成
    cfg_sim = cfg;
    cfg_sim.io.csvPathPrimary = string(idealPath);
    
    [t_sim, y_sim, Fs_sim] = io.loadWaveformData(cfg_sim);
    
    est_sim = auto.estimateParams(t_sim, y_sim, Fs_sim, cfg_sim);
    idealBaudRate = est_sim.effectiveSymbolRate;
    
    cfg_sim.hw.effectiveSymbolRate  = est_sim.effectiveSymbolRate;
    cfg_sim.hw.T_sym                = 1 / est_sim.effectiveSymbolRate;
    cfg_sim.hw.currAwgRate          = est_sim.currAwgRate;
    cfg_sim.frame.numImages         = min(cfg.frame.numImages, est_sim.maxFrames);
    cfg_sim.frame.skipFirstFrames   = 0;
    cfg_sim.recon.samplePhaseOffset = 0;
    
    [sp_ref, E_sp_r] = signal.generatePreambleRef(...
        cfg_sim.preamble.super.order, cfg_sim.preamble.super.taps, false, Fs_sim, cfg_sim);
    [fp_ref, E_fp_r] = signal.generatePreambleRef(...
        cfg_sim.preamble.frame.order, cfg_sim.preamble.frame.taps, true, Fs_sim, cfg_sim);
    
    t_sp = signal.detectSuperPreamble(y_sim, t_sim, Fs_sim, sp_ref, E_sp_r, cfg_sim);
    [idealImages, ~] = reconstruct.extractFrames(t_sim, y_sim, t_sp, fp_ref, E_fp_r, cfg_sim);
    
    % 次回以降を高速化するためキャッシュ保存
    cacheBitDepth  = cfg_sim.bit_depth;
    cacheNumImages = length(idealImages);
    cacheDatenum   = srcDatenum;
    cacheBaudRate  = idealBaudRate;
    try
        save(cachePath, 'idealImages', 'cacheBitDepth', 'cacheNumImages', ...
            'cacheDatenum', 'cacheBaudRate');
        cacheNote = 'キャッシュ保存済';
    catch
        cacheNote = 'キャッシュ保存スキップ';
    end
    
    infoMsg = sprintf('正解CSVを再構成しました (%.2f Gbaud, %d枚 / %s)', ...
        idealBaudRate/1e9, length(idealImages), cacheNote);
end
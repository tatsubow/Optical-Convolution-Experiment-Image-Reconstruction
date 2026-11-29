function res = runPipeline(cfg, t_raw, y_raw, Fs_meas, idealImages)
    % RUNPIPELINE - 既存パッケージを使って再構成・評価を実行する関数
    
    if nargin < 4 || isempty(t_raw)
        [t_raw, y_raw, Fs_meas] = io.loadWaveformData(cfg);
    end
    if nargin < 5
        idealImages = [];
    end
    
    % 1. 参照波形の構築
    [sp_ref, E_sp_r] = signal.generatePreambleRef(...
        cfg.preamble.super.order, cfg.preamble.super.taps, false, Fs_meas, cfg);
    [fp_ref, E_fp_r] = signal.generatePreambleRef(...
        cfg.preamble.frame.order, cfg.preamble.frame.taps, true, Fs_meas, cfg);
    
    % 2. スーパープレアンブル探索
    t_super_start = signal.detectSuperPreamble(y_raw, t_raw, Fs_meas, sp_ref, E_sp_r, cfg);
    
    % 3. フレーム同期・画像再構成
    [recoveredImages, frameBoundaries] = reconstruct.extractFrames(...
        t_raw, y_raw, t_super_start, fp_ref, E_fp_r, cfg);
    
    % 4. 評価指標の計算（渡された idealImages を優先。なければ既定パスを探す）
    dataFolderName = sprintf('%dbit_reconstruct', cfg.bit_depth);
    idealPath = fullfile('data', dataFolderName, 'ideal_images.mat');
    
    metrics = [];
    idealFound = false;
    
    if ~isempty(idealImages)
        idealFound = true;
    elseif isfile(idealPath)
        S = load(idealPath, 'idealImages');
        idealImages = S.idealImages;
        idealFound = true;
    end
    
    if idealFound
        % 既存の calculateMetrics で全体平均（スキップ除外）と安定フレーム個別値を算出
        metrics = evaluate.calculateMetrics(recoveredImages, idealImages, cfg);
        
        % スピナー確認用：スキップ対象フレームにも参考値を入れる（mean_* は変更しない）
        nEvalTotal = length(metrics.mse);
        metrics.isSkipped = false(nEvalTotal, 1);
        if isfield(metrics, 'evalIdx') && ~isempty(metrics.evalIdx)
            skipEnd = metrics.evalIdx(1) - 1;
            if skipEnd >= 1
                metrics.isSkipped(1:skipEnd) = true;
                max_pix = (2^cfg.bit_depth) - 1;
                peakVal = double(max_pix * sum(cfg.recon.kernel_weights(:)));
                for k = 1:skipEnd
                    img_r = double(recoveredImages{k});
                    img_i = double(idealImages{k});
                    if all(size(img_r) == size(img_i))
                        metrics.mse(k) = mean((img_r(:) - img_i(:)).^2);
                        try
                            metrics.psnr(k) = psnr(img_r, img_i, peakVal);
                            metrics.ssim(k) = ssim(img_r, img_i, 'DynamicRange', peakVal);
                        catch
                            metrics.psnr(k) = NaN;
                            metrics.ssim(k) = NaN;
                        end
                    end
                end
            end
        end
    end
    
    % 結果を構造体にまとめて返す
    res = struct();
    res.t_super_start   = t_super_start;
    res.recoveredImages = recoveredImages;
    res.frameBoundaries = frameBoundaries;
    res.metrics         = metrics;
    res.idealFound      = idealFound;
    res.idealPath       = idealPath;
    res.idealImages     = idealImages;
end
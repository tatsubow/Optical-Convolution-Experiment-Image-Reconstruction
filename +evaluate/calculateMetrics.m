function metrics = calculateMetrics(recoveredImages, idealImages, cfg)
    % CALCULATEMETRICS - 復元画像と正解画像の評価指標(MSE, PSNR, SSIM)を計算
    
    if length(recoveredImages) ~= length(idealImages)
        warning('評価警告: 復元画像（%d枚）と正解画像（%d枚）の数が異なります。少ない方に合わせて評価します。', ...
            length(recoveredImages), length(idealImages));
    end
    
    numImages = min(length(recoveredImages), length(idealImages));
    
    % 除外フレーム設定の取得
    skipFrames = 0;
    if nargin >= 3 && isfield(cfg, 'frame') && isfield(cfg.frame, 'skipFirstFrames')
        skipFrames = max(0, min(cfg.frame.skipFirstFrames, numImages - 1));
    end
    evalIdx = (skipFrames + 1) : numImages;
    
    % ダイナミックレンジ (Peakval) の自動決定
    if nargin >= 3 && isfield(cfg, 'bit_depth') && isfield(cfg.recon, 'kernel_weights')
        max_pixel_val = (2^cfg.bit_depth) - 1;
        kernel_sum    = sum(cfg.recon.kernel_weights(:));
        peakVal       = double(max_pixel_val * kernel_sum);
    else
        % cfg が渡されない場合は正解画像の最大値から推定 (1.0以下なら1.0)
        all_ideal = cell2mat(cellfun(@(x) double(x(:)), idealImages(evalIdx), 'UniformOutput', false));
        peakVal   = max(1.0, max(all_ideal));
    end
    
    % 結果を格納する構造体の初期化（除外フレームはNaN）
    metrics.evalIdx = evalIdx;
    metrics.mse     = nan(numImages, 1);
    metrics.psnr    = nan(numImages, 1);
    metrics.ssim    = nan(numImages, 1);
    
    fprintf('\n評価指標 (MSE / PSNR / SSIM) を計算中... (Frame %d〜%d, DynamicRange = %.1f)\n', ...
        evalIdx(1), evalIdx(end), peakVal);
    
    for k = evalIdx
        img_rec   = double(recoveredImages{k});
        img_ideal = double(idealImages{k});
        
        % サイズが一致しない場合の安全対策
        if any(size(img_rec) ~= size(img_ideal))
            error('評価エラー: 復元画像と正解画像のサイズが一致しません (Frame %d)', k);
        end
        
        % 1. MSE (平均二乗誤差)
        metrics.mse(k) = mean((img_rec(:) - img_ideal(:)).^2);
        
        % 2. PSNR & SSIM (Image Processing Toolboxが必要)
        try
            metrics.psnr(k) = psnr(img_rec, img_ideal, peakVal);
            metrics.ssim(k) = ssim(img_rec, img_ideal, 'DynamicRange', peakVal);
        catch
            % ツールボックスがない場合は NaN を返す
            metrics.psnr(k) = NaN;
            metrics.ssim(k) = NaN;
        end
    end
    
    % 評価対象範囲の平均値を計算
    metrics.mean_mse  = mean(metrics.mse(evalIdx), 'omitnan');
    metrics.mean_psnr = mean(metrics.psnr(evalIdx), 'omitnan');
    metrics.mean_ssim = mean(metrics.ssim(evalIdx), 'omitnan');
    
    fprintf('【評価結果平均 (Frame %d〜%d)】 MSE: %.4f | PSNR: %.2f dB | SSIM: %.4f\n', ...
        evalIdx(1), evalIdx(end), metrics.mean_mse, metrics.mean_psnr, metrics.mean_ssim);
end
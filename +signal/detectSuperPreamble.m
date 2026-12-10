function [t_super_start, t_super_start_idx] = detectSuperPreamble(y_raw, t_raw, Fs_meas, sp_ref, E_sp_r, cfg)
    % DETECTSUPERPREAMBLE - ZNCC相関によるスーパープレアンブルの同期位置検出
    
    fprintf('スーパープレアンブル探索中...\n');
    
    N_sp_ref = length(sp_ref);
    N_y = length(y_raw);
    evalLen = min(N_y, cfg.search.maxBlockSize);
    
    y_eval = y_raw(1:evalLen); y_eval = y_eval(:);
    
    % 同期探索専用：低周波ベースラインうねり除去
    if isfield(cfg.search, 'hpWindowSec') && cfg.search.hpWindowSec > 0
        winLen = max(3, round(Fs_meas * cfg.search.hpWindowSec));
        y_eval = y_eval - movmean(y_eval, winLen);
    end
    
    % 累積和による高速エネルギー計算
    cs_y   = [0; cumsum(y_eval)]; 
    cs_y2  = [0; cumsum(y_eval.^2)];
    
    % FFTベースの相関計算
    nFFT_sp  = evalLen + N_sp_ref - 1;
    fft_y_sp = fft(y_eval, nFFT_sp); fft_y_sp = fft_y_sp(:);
    fft_sp   = fft(flipud(sp_ref), nFFT_sp); fft_sp   = fft_sp(:);
    
    conv_sp  = real(ifft(fft_y_sp .* fft_sp)); 
    conv_sp  = conv_sp(N_sp_ref : evalLen);
    
    % ZNCCの算出とピーク検出
    sum_y   = cs_y(N_sp_ref + 1 : evalLen + 1) - cs_y(1 : evalLen - N_sp_ref + 1);
    sum_y2  = cs_y2(N_sp_ref + 1 : evalLen + 1) - cs_y2(1 : evalLen - N_sp_ref + 1);
    E_y_sp  = max(sum_y2 - (sum_y.^2) / N_sp_ref, 1e-12);
    zncc_sp = conv_sp ./ (sqrt(E_y_sp * E_sp_r) + 1e-12);
    % 全体の最大値を基準に閾値を設定（例：最大値の80%）
    global_max = max(zncc_sp);
    peak_thresh = global_max * 0.8;

    % 最初に閾値を超えた位置を見つける
    first_above_idx = find(zncc_sp >= peak_thresh, 1, 'first');

    % その近傍（1つのSPピーク幅内）での局所最大値を「最初のSPピーク」として採用
    local_end = min(length(zncc_sp), first_above_idx + round(N_sp_ref * 0.5));
    [max_sp_zncc, local_offset] = max(zncc_sp(first_above_idx : local_end));
    znccPeakIdx = first_above_idx + local_offset - 1;
    
    % フラグによる処理の分岐
    if isfield(cfg.search, 'enableSpEdgeSearch') && cfg.search.enableSpEdgeSearch
        % 実験データ用：波形のなまりを補正するため巻き戻してエッジ探索
        searchStartIdx = max(1, znccPeakIdx - round(Fs_meas * cfg.search.spSearchOffset));
        y_search = y_raw(searchStartIdx : znccPeakIdx);
        
        bg_noise = mean(y_raw(max(1, searchStartIdx - round(Fs_meas * cfg.search.spBgNoiseWindow)) : searchStartIdx));
        edgeThresh = bg_noise + 0.25 * (max(y_search) - bg_noise);
        firstEdgeOffset = find(y_search >= edgeThresh, 1, 'first');
        
        if ~isempty(firstEdgeOffset)
            t_super_start_idx = searchStartIdx + firstEdgeOffset - 1;
        else
            t_super_start_idx = znccPeakIdx;
        end
    else
        % シミュレーション・通常用：ZNCCのピーク位置をそのまま開始位置とする
        t_super_start_idx = znccPeakIdx;
    end
    
    t_super_start = t_raw(t_super_start_idx);
    fprintf('  -> Super Preamble ZNCC Peak: %.4f (t_start = %.3f us)\n', ...
        max_sp_zncc, t_super_start * 1e6);
end
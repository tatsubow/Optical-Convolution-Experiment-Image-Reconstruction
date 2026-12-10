function [recoveredImages, frameBoundaries] = extractFrames(t_raw, y_raw, t_super_start, fp_ref, E_fp_r, cfg)
    % EXTRACTFRAMES - 各フレームの同期検出と画像データの切り出し・再構成
    
    fprintf('各フレーム同期・画像データ切り出し中...\n');
    
    numImages   = cfg.frame.numImages;
    N_super_sym = cfg.preamble.super.N_sym;
    N_fp_sym    = cfg.preamble.frame.N_sym;
    N_pay_sym   = cfg.frame.N_pay_sym;
    T_sym       = cfg.hw.T_sym;
    N_fp_ref    = length(fp_ref);
    T_frame     = (N_fp_sym + N_pay_sym) * T_sym;
    
    % 安定フレーム範囲の決定
    skipFrames = 0;
    if isfield(cfg.frame, 'skipFirstFrames')
        skipFrames = max(0, min(cfg.frame.skipFirstFrames, numImages - 1));
    end
    valid_idx = (skipFrames + 1) : numImages;
    
    % 同期探索専用：低周波ベースラインうねり除去波形を生成
    Fs_est = 1 / median(diff(t_raw(1:min(1000, length(t_raw)))));
    if isfield(cfg.search, 'hpWindowSec') && cfg.search.hpWindowSec > 0
        winLen = max(3, round(Fs_est * cfg.search.hpWindowSec));
        y_sync = y_raw(:) - movmean(y_raw(:), winLen);
    else
        y_sync = y_raw(:);
    end
    
    frameBoundaries = struct();
    rawImages       = cell(numImages, 1);
    recoveredImages = cell(numImages, 1);
    
    t_super_end = t_super_start + N_super_sym * T_sym;
    
    % --- 1. 全フレームを独立に仮検出（ZNCC・うねり除去波形を使用） ---
    fp_starts = zeros(numImages, 1);
    fp_scores = zeros(numImages, 1);
    
    for k = 1:numImages
        expected_fp_start_t = t_super_end + (k - 1) * T_frame;
        
        % Frame 1 は直前のスーパープリアンブルへの誤ロックを防ぐため前方マージンを制限
        if k == 1
            front_margin = min(cfg.search.fpWindowMargin, 2 * T_sym);
        else
            front_margin = cfg.search.fpWindowMargin;
        end
        
        win_start_t = expected_fp_start_t - front_margin;
        win_end_t   = expected_fp_start_t + (N_fp_sym * T_sym) + cfg.search.fpWindowMargin;
        
        sub_idx = find(t_raw >= win_start_t & t_raw <= win_end_t);
        
        if isempty(sub_idx) || length(sub_idx) < N_fp_ref
            % フォールバック処理
            fp_starts(k) = expected_fp_start_t;
            fp_scores(k) = 0;
        else
            y_sub   = y_sync(sub_idx); y_sub = y_sub(:);
            N_sub   = length(y_sub);
            
            cs_sub  = [0; cumsum(y_sub)];
            cs_sub2 = [0; cumsum(y_sub.^2)];
            
            nFFT_sub = N_sub + N_fp_ref - 1;
            fft_sub  = fft(y_sub, nFFT_sub); fft_sub = fft_sub(:);
            fft_fp   = fft(flipud(fp_ref), nFFT_sub); fft_fp  = fft_fp(:);
            conv_sub = real(ifft(fft_sub .* fft_fp));
            conv_sub = conv_sub(N_fp_ref : N_sub);
            
            % 平均値除去（ZNCC）
            sum_y_sub  = cs_sub(N_fp_ref + 1 : N_sub + 1) - cs_sub(1 : N_sub - N_fp_ref + 1);
            sum_y2_sub = cs_sub2(N_fp_ref + 1 : N_sub + 1) - cs_sub2(1 : N_sub - N_fp_ref + 1);
            E_y_sub    = max(sum_y2_sub - (sum_y_sub.^2) / N_fp_ref, 1e-12);
            zncc_fp    = conv_sub ./ (sqrt(E_y_sub * E_fp_r) + 1e-12);
            
            [max_val, best_local_idx] = max(zncc_fp);
            fp_starts(k) = t_raw(sub_idx(best_local_idx(1)));
            fp_scores(k) = max(max_val, 0);
        end
    end
    
    % --- 2. ロバスト周期グリッド推定（安定フレームのみで基準決定） ---
    k_vec       = (0 : numImages - 1)';
    offsets     = fp_starts - k_vec * T_frame;
    outlier_tol = 2 * T_sym;
    
    best_score_sum = -inf;
    best_inliers   = false(numImages, 1);
    best_inliers(valid_idx) = true;
    
    for i = valid_idx
        inliers_valid = false(numImages, 1);
        inliers_valid(valid_idx) = abs(offsets(valid_idx) - offsets(i)) <= outlier_tol;
        score_sum = sum(fp_scores(inliers_valid));
        if score_sum > best_score_sum
            best_score_sum = score_sum;
            best_inliers   = inliers_valid;
        end
    end
    
    t0_robust  = median(offsets(best_inliers));
    t_grid     = t0_robust + k_vec * T_frame;
    is_outlier = abs(fp_starts - t_grid) > outlier_tol;
    
    fprintf('  -> 安定フレーム(%d〜%d)の平均FP-ZNCC: %.4f | SP基準からのグリッドズレ: %.2f ns\n', ...
        valid_idx(1), valid_idx(end), mean(fp_scores(valid_idx)), (t0_robust - t_super_end) * 1e9);
    
    if any(is_outlier)
        fprintf('  -> 同期外れ値フレーム（計%d枚）を周期グリッドで自動補正しました。\n', sum(is_outlier));
        fp_starts(is_outlier) = t_grid(is_outlier);
    end

    % ループの直前に1回だけ取得
    phaseOffset = 0;
    if isfield(cfg.recon, 'samplePhaseOffset')
        phaseOffset = cfg.recon.samplePhaseOffset;
    end

    % --- 3. 確定したフレーム境界からペイロード ＆ プリアンブルを切り出し ---
    % 理想フレームプリアンブルのレベル列を生成（Low/High位置の特定用）
    ord  = cfg.preamble.frame.order;
    taps = cfg.preamble.frame.taps;
    reg  = ones(1, ord);
    bits = zeros(2^ord - 1, 1);
    for ii = 1:length(bits)
        bits(ii) = reg(end);
        fb = 0;
        for kk = 1:length(taps)
            fb = xor(fb, reg(ord - taps(kk) + 1));
        end
        reg = [fb, reg(1:end-1)];
    end
    sym = ([bits; 0] * 2) - 1;
    w = cfg.recon.kernel_weights(:);
    if length(w) >= 2 && w(2) ~= 0
        ideal_fp = w(1) * sym + w(2) * [-1; sym(1:end-1)];
    else
        ideal_fp = sym;
    end
    
    % 先頭1シンボル目は直前フレームの影響を避けるため除外
    tol = 1e-6;
    idx_fp_low  = find(abs(ideal_fp - min(ideal_fp)) < tol);
    idx_fp_high = find(abs(ideal_fp - max(ideal_fp)) < tol);
    idx_fp_low(idx_fp_low == 1)   = [];
    idx_fp_high(idx_fp_high == 1) = [];
    
    fp_low_vals  = [];
    fp_high_vals = [];
    
    for k = 1:numImages
        fp_actual_start_t  = fp_starts(k);
        fp_actual_end_t    = fp_actual_start_t + N_fp_sym * T_sym;
        pay_actual_start_t = fp_actual_end_t;
        pay_actual_end_t   = pay_actual_start_t + N_pay_sym * T_sym;
        
        frameBoundaries(k).fp_start  = fp_actual_start_t;
        frameBoundaries(k).fp_end    = fp_actual_end_t;
        frameBoundaries(k).pay_start = pay_actual_start_t;
        frameBoundaries(k).pay_end   = pay_actual_end_t;
        
        % 安定フレームのプリアンブルから Low / High の生電圧を収集
        if ismember(k, valid_idx)
            fp_centers_t = fp_actual_start_t + ((1:N_fp_sym) - 0.5 + phaseOffset) * T_sym;
            fp_samples   = interp1(t_raw, y_raw, fp_centers_t, 'linear', 'extrap');
            fp_samples   = fp_samples(:);
            fp_low_vals  = [fp_low_vals;  fp_samples(idx_fp_low)];  %#ok<AGROW>
            fp_high_vals = [fp_high_vals; fp_samples(idx_fp_high)]; %#ok<AGROW>
        end
        
        % ペイロードのサンプリング
        sym_centers_t = pay_actual_start_t + ((1:N_pay_sym) - 0.5 + phaseOffset) * T_sym;
        sym_samples   = interp1(t_raw, y_raw, sym_centers_t, 'linear', 'extrap');
        
        % 2D生画像へのマッピング（量子化はまだ行わない）
        rawImages{k} = reconstruct.applyKernelMapping(sym_samples, cfg);
    end
    
    % --- 4. 安定フレームのプリアンブル基準で V_min / V_max を算出 ---
    V_min = median(fp_low_vals);
    V_max = median(fp_high_vals);
    denom = max(V_max - V_min, 1e-12);
    fprintf('  -> 量子化基準 [FP基準] (Frame %d〜%d): V_min = %.5f, V_max = %.5f\n', ...
        valid_idx(1), valid_idx(end), V_min, V_max);
    
    % --- 5. 共通基準で全フレームを一括量子化 ---
    if isfield(cfg, 'bit_depth') && isfield(cfg.recon, 'kernel_weights')
        max_pixel_val = (2^cfg.bit_depth) - 1;
        kernel_sum    = sum(cfg.recon.kernel_weights(:));
        max_conv_val  = max_pixel_val * kernel_sum;
        
        for k = 1:numImages
            img_norm = (rawImages{k} - V_min) / denom;
            img_norm = min(max(img_norm, 0), 1);
            recoveredImages{k} = round(img_norm * max_conv_val);
        end
    else
        for k = 1:numImages
            img_norm = (rawImages{k} - V_min) / denom;
            recoveredImages{k} = min(max(img_norm, 0), 1);
        end
    end
end
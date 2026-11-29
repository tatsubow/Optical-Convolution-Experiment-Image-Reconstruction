function est = estimateParams(t_raw, y_raw, Fs_meas, cfg)
    % ESTIMATEPARAMS - 波形データのみからボーレート・スキップ数・位相オフセットを自動推定
    
    est = struct();
    N_y = length(y_raw);
    y_col = y_raw(:);
    
    % --- 1. ファイルパスからビット深度を仮推定 ---
    est.bit_depth = cfg.bit_depth;
    tok = regexp(char(cfg.io.csvPathPrimary), '(\d+)\s*bit', 'tokens', 'ignorecase');
    if ~isempty(tok)
        bd = str2double(tok{end}{1});
        if bd >= 1 && bd <= 8
            est.bit_depth = bd;
        end
    end
    
    % --- 2. 実効シンボルレート (Gbaud) の自動推定 ---
    % 過渡応答を避けるため波形後半（40%地点から最大40us分）を解析対象にする
    N_frame_sym = cfg.preamble.frame.N_sym + cfg.frame.N_pay_sym;
    segStart = max(1, round(N_y * 0.4));
    segLen   = min(N_y - segStart + 1, round(40e-6 * Fs_meas));
    y_seg    = y_col(segStart : segStart + segLen - 1);
    
    % 低周波うねり除去
    winHp = max(3, round(0.3e-6 * Fs_meas));
    y_seg_hp = y_seg - movmean(y_seg, winHp);
    
    % FFT自己相関でフレーム周期 T_frame の候補を抽出 (0.2 〜 10 Gbaud 範囲)
    y0 = y_seg_hp - mean(y_seg_hp);
    nfft_ac = 2^nextpow2(2 * length(y0));
    F_ac = fft(y0, nfft_ac);
    acf  = real(ifft(F_ac .* conj(F_ac)));
    acf  = acf(1:length(y0)) / max(acf(1), 1e-12);
    
    lagMin = max(10, round((N_frame_sym / 10e9) * Fs_meas));
    lagMax = min(length(acf) - 10, round((N_frame_sym / 0.2e9) * Fs_meas));
    
    candRates = [0.5, 0.8, 1.0, 1.25, 1.6, 2.0, 2.5, 4.0, 5.0] * 1e9;
    if lagMax > lagMin + 20
        acf_sub = acf(lagMin:lagMax);
        % 上位5ピークを抽出（Toolbox不要の簡易ピーク検出）
        work = acf_sub;
        for p = 1:5
            [pkVal, pkIdx] = max(work);
            if pkVal <= 0.05, break; end
            lag = lagMin + pkIdx - 1;
            t_frame_cand = lag / Fs_meas;
            r_base = N_frame_sym / t_frame_cand;
            % 倍数ズレ（2*T_frame等）も考慮して候補に追加
            candRates = [candRates, r_base, r_base * 2, round(r_base / 1e7) * 1e7]; %#ok<AGROW>
            suppress = max(5, round(0.05 * lag));
            work(max(1, pkIdx - suppress) : min(length(work), pkIdx + suppress)) = -inf;
        end
    end
    
    % 有効範囲内の候補を重複排除
    candRates = candRates(candRates >= 0.2e9 & candRates <= 10e9);
    candRates = unique(round(candRates / 1e6) * 1e6);
    
    % 各候補レートでフレームプリアンブルとの ZNCC を検算し最高スコアを採用
    testLen = min(length(y_seg_hp), round(18e-6 * Fs_meas));
    y_test  = y_seg_hp(1:testLen);
    cs1     = [0; cumsum(y_test)];
    cs2     = [0; cumsum(y_test.^2)];
    
    bestRate = cfg.hw.effectiveSymbolRate;
    bestZncc = -inf;
    
    for r = candRates
        cfg_tmp = cfg;
        cfg_tmp.hw.effectiveSymbolRate = r;
        cfg_tmp.hw.T_sym               = 1 / r;
        cfg_tmp.hw.currAwgRate         = r * cfg.preamble.frame.sps;
        
        [fp_ref, E_fp_r] = signal.generatePreambleRef(...
            cfg.preamble.frame.order, cfg.preamble.frame.taps, true, Fs_meas, cfg_tmp);
        N_fp = length(fp_ref);
        if N_fp >= testLen - 10, continue; end
        
        nFFT = testLen + N_fp - 1;
        c_v  = real(ifft(fft(y_test, nFFT) .* fft(flipud(fp_ref), nFFT)));
        c_v  = c_v(N_fp : testLen);
        sy   = cs1(N_fp + 1 : testLen + 1) - cs1(1 : testLen - N_fp + 1);
        sy2  = cs2(N_fp + 1 : testLen + 1) - cs2(1 : testLen - N_fp + 1);
        Ey   = max(sy2 - (sy.^2) / N_fp, 1e-12);
        pk   = max(c_v ./ (sqrt(Ey * E_fp_r) + 1e-12));
        
        if pk > bestZncc
            bestZncc = pk;
            bestRate = r;
        end
    end
    
    % 切りの良い値に極めて近ければスナップ（例: 0.801 -> 0.80 Gbaud）
    snapped = round(bestRate / 1e7) * 1e7;
    if abs(bestRate - snapped) / bestRate < 0.005
        bestRate = snapped;
    end
    
    est.effectiveSymbolRate = bestRate;
    est.currAwgRate         = bestRate * cfg.preamble.frame.sps;
    est.fpZnccScore         = bestZncc;
    
    % --- 3. スーパープリアンブル検出 ＆ 収録フレーム数推定 ---
    cfg_est = cfg;
    cfg_est.hw.effectiveSymbolRate = est.effectiveSymbolRate;
    cfg_est.hw.T_sym               = 1 / est.effectiveSymbolRate;
    cfg_est.hw.currAwgRate         = est.currAwgRate;
    
    [sp_ref, E_sp_r] = signal.generatePreambleRef(...
        cfg_est.preamble.super.order, cfg_est.preamble.super.taps, false, Fs_meas, cfg_est);
    t_super_start = signal.detectSuperPreamble(y_col, t_raw, Fs_meas, sp_ref, E_sp_r, cfg_est);
    
    T_sym   = cfg_est.hw.T_sym;
    T_frame = N_frame_sym * T_sym;
    t_super_end = t_super_start + cfg_est.preamble.super.N_sym * T_sym;
    
    maxFrames = floor((t_raw(end) - t_super_end) / T_frame);
    est.maxFrames     = max(1, maxFrames);
    est.numImages     = min(est.maxFrames, 1000);
    est.t_super_start = t_super_start;
    
    % --- 4. 先頭の過渡うねりスキップ枚数 (skipFirstFrames) の自動推定 ---
    nCheck = min(est.numImages, 120);
    if nCheck >= 15
        low_v  = zeros(nCheck, 1);
        high_v = zeros(nCheck, 1);
        for k = 1:nCheck
            t1 = t_super_end + (k - 1) * T_frame;
            t2 = t1 + T_frame;
            idx_f = (t_raw >= t1) & (t_raw <= t2);
            if any(idx_f)
                yf = y_col(idx_f);
                low_v(k)  = prctile(yf, 10);
                high_v(k) = prctile(yf, 99);
            end
        end
        
        refIdx   = ceil(nCheck * 0.5) : nCheck;
        med_low  = median(low_v(refIdx));
        med_high = median(high_v(refIdx));
        amp      = max(med_high - med_low, 1e-6);
        
        tol_low  = max(4 * std(low_v(refIdx)),  0.04 * amp);
        tol_high = max(4 * std(high_v(refIdx)), 0.12 * amp);
        isSteady = (abs(low_v - med_low) <= tol_low) & (abs(high_v - med_high) <= tol_high);
        
        % 5フレーム連続で安定する最初の位置を探索
        skipEst = 0;
        for k = 1:(nCheck - 4)
            if all(isSteady(k : k + 4))
                skipEst = k - 1;
                break;
            end
        end
        if skipEst > 0
            skipEst = min(est.numImages - 1, skipEst + 2); % 安全マージン+2枚
        end
        est.skipFirstFrames = skipEst;
    else
        est.skipFirstFrames = 0;
    end
    
    % --- 5. サンプリング位相オフセット (samplePhaseOffset) のブラインド推定 ---
    % 既知のフレームプリアンブル（1bit畳み込み）との相関が最大になる位相を探索
    est.samplePhaseOffset = 0;
    try
        [fp_ref, E_fp_r] = signal.generatePreambleRef(...
            cfg_est.preamble.frame.order, cfg_est.preamble.frame.taps, true, Fs_meas, cfg_est);
        N_fp_sym = cfg_est.preamble.frame.N_sym;
        
        % 理想畳み込みシンボル列 (256 sym)
        ord  = cfg_est.preamble.frame.order;
        taps = cfg_est.preamble.frame.taps;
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
        w = cfg_est.recon.kernel_weights(:);
        if length(w) >= 2 && w(2) ~= 0
            ideal_fp = w(1) * sym + w(2) * [-1; sym(1:end-1)];
        else
            ideal_fp = sym;
        end
        ideal_fp = ideal_fp - mean(ideal_fp);
        norm_ideal = norm(ideal_fp);
        
        % 安定区間から最大10フレームで各FP開始時刻を精密検出し位相掃引
        kStart = min(est.numImages, est.skipFirstFrames + 5);
        kList  = kStart : min(est.numImages, kStart + 9);
        deltas = -0.45 : 0.05 : 0.45;
        corrSum = zeros(size(deltas));
        validCnt = 0;
        
        N_fp_ref = length(fp_ref);
        for k = kList
            exp_t = t_super_end + (k - 1) * T_frame;
            subIdx = find(t_raw >= exp_t - 0.3e-6 & t_raw <= exp_t + N_fp_sym*T_sym + 0.3e-6);
            if length(subIdx) <= N_fp_ref, continue; end
            
            ys = y_col(subIdx);
            ys_hp = ys - mean(ys);
            nFFT = length(ys_hp) + N_fp_ref - 1;
            cv = real(ifft(fft(ys_hp, nFFT) .* fft(flipud(fp_ref), nFFT)));
            cv = cv(N_fp_ref : length(ys_hp));
            [~, bi] = max(cv);
            fp_st = t_raw(subIdx(bi));
            
            t_local = t_raw(subIdx);
            for di = 1:length(deltas)
                ts = fp_st + ((1:N_fp_sym)' - 0.5 + deltas(di)) * T_sym;
                vs = interp1(t_local, ys, ts, 'linear', 'extrap');
                vs = vs - mean(vs);
                corrSum(di) = corrSum(di) + (dot(vs, ideal_fp) / (norm(vs) * norm_ideal + 1e-12));
            end
            validCnt = validCnt + 1;
        end
        
        if validCnt > 0
            [~, bestDi] = max(corrSum);
            est.samplePhaseOffset = round(deltas(bestDi), 2);
        end
    catch
        est.samplePhaseOffset = 0;
    end
end
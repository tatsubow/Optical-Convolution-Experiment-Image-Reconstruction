function img = applyKernelMapping(sym_samples, cfg)
    % APPLYKERNELMAPPING - 1Dシンボル列を 28x27 の畳み込み画像へ正しく再構成
    
    h  = cfg.recon.imageHeight;   % 28
    w  = cfg.recon.imageWidth;    % 28
    kh = cfg.recon.kernelHeight;  % 1
    kw = cfg.recon.kernelWidth;   % 2
    
    out_h = h - kh + 1; % 28 (高さ)
    out_w = w - kw + 1; % 27 (幅)
    total_patches = out_h * out_w; % 756
    kernel_size   = kh * kw;       % 2
    
    % サンプル位相の設定 (1 または 2)
    % 1パッチ内の2サンプルのうち、どちらを抽出するかでエッジの抽出特性が変わります
    sample_phase = 2; 
    
    if length(sym_samples) >= total_patches * kernel_size
        raw_vals = sym_samples(sample_phase : kernel_size : total_patches * kernel_size);
    else
        raw_vals = sym_samples(1 : total_patches);
    end
    
    % 1行27ピクセルのデータを正しく 28x27 (高さ28, 幅27) に再構成
    % [out_w, out_h]' とすることで、1Dデータの27要素ごとに行として転置展開されます
    img = reshape(raw_vals(1:total_patches), [out_w, out_h])';
    
    % レンジ正規化（0.0 ～ 1.0）
    minVal = min(img(:));
    maxVal = max(img(:));
    if maxVal > minVal
        img = (img - minVal) / (maxVal - minVal);
    end
    % N bit 量子化処理
    if isfield(cfg, 'bit_depth') && isfield(cfg.recon, 'kernel_weights')
        % 1. 入力画像の最大画素値 (例: 1bit -> 1, 2bit -> 3, 8bit -> 255)
        max_pixel_val = (2^cfg.bit_depth) - 1;
        
        % 2. カーネルの重み合計 (例: [1,1] -> 2, [1,0] -> 1)
        kernel_sum = sum(cfg.recon.kernel_weights(:));
        
        % 3. 畳み込み後の理論上の最大出力値
        % (例: 1bit & [1,1] -> 2 ... つまり0,1,2の3値)
        % (例: 2bit & [1,1] -> 6 ... つまり0,1,2,3,4,5,6の7値)
        max_conv_val = max_pixel_val * kernel_sum;
        
        % 0.0〜1.0 の連続値を理論上の離散値 (0 〜 max_conv_val) にマッピング
        img = round(img * max_conv_val);
    end
end
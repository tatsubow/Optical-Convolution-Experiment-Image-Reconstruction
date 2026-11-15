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
    sample_phase = 2; 
    
    if length(sym_samples) >= total_patches * kernel_size
        raw_vals = sym_samples(sample_phase : kernel_size : total_patches * kernel_size);
    else
        raw_vals = sym_samples(1 : total_patches);
    end
    
    % 1行27ピクセルのデータを正しく 28x27 (高さ28, 幅27) に再構成
    img = reshape(raw_vals(1:total_patches), [out_w, out_h])';
    
    % ==================================================
    % 修正部分: ロバストな量子化（クラスタリングベース）
    % ==================================================
    if isfield(cfg, 'bit_depth') && isfield(cfg.recon, 'kernel_weights')
        % 1. 理論上の最大画素値と畳み込み後の最大出力値（階調数-1）
        max_pixel_val = (2^cfg.bit_depth) - 1;
        kernel_sum = sum(cfg.recon.kernel_weights(:));
        max_conv_val = max_pixel_val * kernel_sum;
        num_levels = max_conv_val + 1; % 2bitなら 7値
        
        % 2. imquantize を使用したロバストな多値化
        try
            thresh = multithresh(img, num_levels - 1);
            quantized_img = imquantize(img, thresh);
            img = quantized_img - 1;
        catch
            minVal = min(img(:));
            maxVal = max(img(:));
            if maxVal > minVal
                img_norm = (img - minVal) / (maxVal - minVal);
                img = round(img_norm * max_conv_val);
            end
        end
    else
        minVal = min(img(:));
        maxVal = max(img(:));
        if maxVal > minVal
            img = (img - minVal) / (maxVal - minVal);
        end
    end
end
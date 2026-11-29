function img = applyKernelMapping(sym_samples, cfg)
    % APPLYKERNELMAPPING - 1Dシンボル列を 28x27 の畳み込み画像（生値）へ再構成
    
    h  = cfg.recon.imageHeight;
    w  = cfg.recon.imageWidth;
    kh = cfg.recon.kernelHeight;
    kw = cfg.recon.kernelWidth;
    
    out_h = h - kh + 1;
    out_w = w - kw + 1;
    total_patches = out_h * out_w;
    kernel_size   = kh * kw;
    
    sample_phase = 2; 
    
    if length(sym_samples) >= total_patches * kernel_size
        raw_vals = sym_samples(sample_phase : kernel_size : total_patches * kernel_size);
    else
        raw_vals = sym_samples(1 : total_patches);
    end
    
    % 2D配列に再構成してそのまま返す（量子化は extractFrames 側で一括実施）
    img = reshape(raw_vals(1:total_patches), [out_w, out_h])';
end
function [t_raw, y_raw, Fs_meas] = loadWaveformData(cfg)
    % LOADWAVEFORMDATA - CSV / Agilent(Keysight) BIN データの読み込み ＆ 時間単位の自動補正
    %
    % 入力:
    %   cfg - config.getDefaultConfig() で生成された設定構造体
    % 出力:
    %   t_raw   - 時間軸データ (秒 [s] 単位に正規化済み, double列ベクトル)
    %   y_raw   - 振幅データ (double列ベクトル)
    %   Fs_meas - 計測サンプリングレート [Hz]

    % 後方互換性のため csvPathPrimary をそのまま使用（waveformPathPrimary があれば優先）
    if isfield(cfg.io, 'waveformPathPrimary') && strlength(string(cfg.io.waveformPathPrimary)) > 0
        filePath = cfg.io.waveformPathPrimary;
    else
        filePath = cfg.io.csvPathPrimary;
    end
    
    % 1. ファイルの存在チェックとフォールバック
    if ~isfile(filePath)
        if isfield(cfg.io, 'csvPathFallback') && isfile(cfg.io.csvPathFallback)
            filePath = cfg.io.csvPathFallback;
        else
            error('指定された波形ファイルが見つかりません: %s', filePath);
        end
    end
    
    % 2. 拡張子で読み込み処理を分岐
    [~, ~, ext] = fileparts(filePath);
    fprintf('データ読み込み中 (%s)...\n', filePath);
    
    switch lower(ext)
        case '.bin'
            [t_raw, y_raw, Fs_meas] = readAgilentBin(filePath);
            
        case {'.csv', '.txt'}
            opts = detectImportOptions(filePath);
            data = readmatrix(filePath, opts);
            data = data(~any(isnan(data), 2), :);
            
            if size(data, 2) >= 2
                % 2列以上ある場合 (実験波形: 時間と電圧)
                t_raw = double(data(:, 1));  t_raw = t_raw(:);
                y_raw = double(data(:, 2));  y_raw = y_raw(:);
                
                % 時間単位の自動判別
                if max(abs(t_raw)) > 1.0
                    fprintf('  -> 時間軸を [μs] から [s] に自動正規化しました。\n');
                    t_raw = t_raw * 1e-6;
                end
                
                dt_meas = mean(diff(t_raw));  
                Fs_meas = 1 / dt_meas;
            else
                % 1列しかない場合 (自作波形: 電圧のみ)
                fprintf('  -> データが1列のみのため、設定値(cfg.hw.currAwgRate)から時間軸を自動生成します。\n');
                y_raw = double(data(:, 1));  y_raw = y_raw(:);
                
                Fs_meas = cfg.hw.currAwgRate;
                N = length(y_raw);
                t_raw = (0:N-1).' / Fs_meas;
            end
            
        otherwise
            error('未対応のファイル形式です (%s)。.csv または .bin を指定してください。', ext);
    end
end

% =========================================================================
% ローカル関数: Agilent / Keysight Infiniium (DSA-X 92004A等) BINファイル読込
% =========================================================================
function [t_raw, y_raw, Fs_meas] = readAgilentBin(binPath)
    fid = fopen(binPath, 'rb', 'ieee-le');
    if fid == -1
        error('BINファイルを開けません: %s', binPath);
    end
    cleanupObj = onCleanup(@() fclose(fid));

    % --- 1. File Header (12 bytes) ---
    cookie = fread(fid, 2, '*char')';
    if ~strcmp(cookie, 'AG')
        error('Agilent/Keysight Infiniium形式(.bin)ではありません (先頭識別子: %s)', cookie);
    end
    versionStr = fread(fid, 2, '*char')'; %#ok<NASGU>
    fileSize   = fread(fid, 1, 'int32');   %#ok<NASGU>
    numWfm     = fread(fid, 1, 'int32');

    if isempty(numWfm) || numWfm < 1
        error('BINファイル内に有効な波形データが含まれていません。');
    end
    if numWfm > 1
        fprintf('  -> 注意: BINファイル内に %d 個の波形が含まれています。1番目の波形を読み込みます。\n', numWfm);
    end

    % --- 2. Waveform Header (140 bytes) ---
    wfmHdrStart = ftell(fid);
    wfmHdrSize  = fread(fid, 1, 'int32');
    wfmType     = fread(fid, 1, 'int32'); %#ok<NASGU>
    numBuffers  = fread(fid, 1, 'int32'); %#ok<NASGU>
    nPts        = fread(fid, 1, 'int32');
    avgCount    = fread(fid, 1, 'int32'); %#ok<NASGU>
    xDispRange  = fread(fid, 1, 'single'); %#ok<NASGU>
    xDispOrigin = fread(fid, 1, 'double'); %#ok<NASGU>
    xIncrement  = fread(fid, 1, 'double');
    xOrigin     = fread(fid, 1, 'double');
    xUnits      = fread(fid, 1, 'int32'); %#ok<NASGU>
    yUnits      = fread(fid, 1, 'int32'); %#ok<NASGU>
    dateStr     = fread(fid, 16, '*char')'; %#ok<NASGU>
    timeStr     = fread(fid, 16, '*char')'; %#ok<NASGU>
    frameStr    = fread(fid, 24, '*char')';
    wfmLabel    = fread(fid, 16, '*char')';

    % Null終端文字以降をカット
    frameStr = strtrim(regexprep(frameStr, '\x00.*', ''));
    wfmLabel = strtrim(regexprep(wfmLabel, '\x00.*', ''));

    % Waveform Header末尾へ正確に移動
    fseek(fid, wfmHdrStart + wfmHdrSize, 'bof');

    % --- 3. Waveform Data Header (12 bytes) ---
    dataHdrStart  = ftell(fid);
    dataHdrSize   = fread(fid, 1, 'int32');
    bufferType    = fread(fid, 1, 'int16');
    bytesPerPoint = fread(fid, 1, 'int16');
    bufferSize    = fread(fid, 1, 'int32'); %#ok<NASGU>

    fseek(fid, dataHdrStart + dataHdrSize, 'bof');

    % --- 4. Waveform Data 本体（後段の演算精度・互換性のため double に変換） ---
    switch bufferType
        case {1, 2, 3, 4} % Normal / Max / Min / Time (float)
            if bytesPerPoint == 8
                y_raw = fread(fid, nPts, 'double');
            else
                y_raw = fread(fid, nPts, 'single=>double');
            end
        case 5 % Counts (32-bit int)
            y_raw = fread(fid, nPts, 'int32=>double');
        case 6 % Digital (8-bit uint)
            y_raw = fread(fid, nPts, 'uint8=>double');
        otherwise
            error('未対応のBINバッファタイプです (bufferType = %d)', bufferType);
    end

    if length(y_raw) < nPts
        warning('ヘッダ記載の点数 (%d) より少ないデータ (%d 点) しか読み込めませんでした。', nPts, length(y_raw));
        nPts = length(y_raw);
    end

    y_raw   = y_raw(:);
    Fs_meas = 1 / xIncrement;
    t_raw   = xOrigin + (0:nPts-1).' * xIncrement;

    fprintf('  -> Agilent BIN読込完了 [%s / %s]: %.2f M点, Fs = %.2f GSa/s\n', ...
        frameStr, wfmLabel, nPts/1e6, Fs_meas/1e9);
end
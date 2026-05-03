%% ============================================================
%  process_task1_tuned_smooth.m  (SP Cup 2026 — Task 1)
%
%  Improvements vs previous:
%   - DOA delay sign fixed (tau_sign)
%   - IPD mask is softened + 2D smoothed (time+freq) before MVDR
%   - Postfilter upgraded to logMMSE (decision-directed a priori SNR)
%   - Strong gain smoothing (time) + light smoothing (frequency) => less "jaggy"
%   - Saves step WAVs into Task1_Anechoic/debug_audio/
%
%  Rulebook deliverables saved in Task1_Anechoic/:
%    Task1_Anechoic_5dB.mat, target_signal.wav, interference_signal1.wav, processed_signal.wav
%
%  ONLY CHANGE vs your current script:
%    - Adds wav_safe() and uses it in audiowrite() to prevent clipping warning.
% ============================================================

clear; clc; close all;

fprintf("\n========================================\n");
fprintf("  SP Cup 2026 - Task 1 Processing\n");
fprintf("========================================\n\n");

%% ===================== USER SETTINGS =====================
fprintf("[Stage 1/10] Loading user settings...\n");
DO_GENERATE_MIXTURE = true;

% Determine script directory early for all path operations
script_base_dir = fileparts(mfilename('fullpath'));
INPUT_MAT = fullfile(script_base_dir, "Task1_Anechoic_5dB.mat");

% Rulebook / scenario constants (Task 1)
fs = 16000;
c  = 340;
desired_sir = 0;
desired_snr = 5;

% Starter-code geometry
room_dim = [4.9 4.9 4.9];
rt60 = 0;  % ANECHOIC: No reverberation (Task 1 requirement)

mic1_pos = [2.41, 2.45, 1.5];
mic2_pos = [2.49, 2.45, 1.5];
mic_positions = [mic1_pos; mic2_pos];
num_mics = size(mic_positions,1);
assert(num_mics == 2, "Task-1 expects a 2-mic array.");
mic_distance = norm(mic_positions(1,:) - mic_positions(2,:));  % 0.08 m

% Starter-code source positions + azimuths
target_positions = [2.45 3.45 1.5];
interf_positions = [3.22 3.06 1.5];
target_azimuth = 90;
interf_azimuth = 40;

% Your clean speech files (male target, female interferer) (unused if DO_GENERATE_MIXTURE=false)
target_file = fullfile(script_base_dir, "target_signal.wav");
interf_file = fullfile(script_base_dir, "interference_signal1.wav");

% Determine output directory (handle running from inside or outside Task1_Anechoic)
[~, current_folder] = fileparts(script_base_dir);

if strcmpi(current_folder, 'Task1_Anechoic')
    % Script is inside Task1_Anechoic, use current directory
    task1_folder = script_base_dir;
else
    % Script is outside, use subdirectory
    task1_folder = fullfile(script_base_dir, 'Task1_Anechoic');
end

if ~exist(task1_folder, "dir"), mkdir(task1_folder); end
OUT_MAT = fullfile(task1_folder, sprintf("Task1_Anechoic_%ddB.mat", desired_snr));

dbg_folder = fullfile(task1_folder, "debug_audio");
if ~exist(dbg_folder, "dir"), mkdir(dbg_folder); end
fprintf("   Settings loaded successfully\n\n");

%% ===================== LOAD OR GENERATE MIXTURE =====================
fprintf("[Stage 2/10] Loading/generating mixture signal...\n");
if DO_GENERATE_MIXTURE
    assert(exist(target_file,"file")==2, "Missing target_file: %s", target_file);
    assert(exist(interf_file,"file")==2, "Missing interf_file: %s", interf_file);

    [target_signal, fs_t] = audioread(target_file);
    [interference_signal, fs_i] = audioread(interf_file);

    target_signal = to_mono(target_signal);
    interference_signal = to_mono(interference_signal);

    if fs_t ~= fs, target_signal = resample(target_signal, fs, fs_t); end
    if fs_i ~= fs, interference_signal = resample(interference_signal, fs, fs_i); end

    L = min(numel(target_signal), numel(interference_signal));
    target_signal       = target_signal(1:L);
    interference_signal = interference_signal(1:L);

    target_signal       = normalize_audio(target_signal);
    interference_signal = normalize_audio(interference_signal);

    % Enforce desired SIR at source level
    Pt = mean(target_signal.^2) + 1e-12;
    Pi = mean(interference_signal.^2) + 1e-12;
    interference_signal = interference_signal * sqrt(Pt/Pi) * 10^(-desired_sir/20);

    %% ==================== GENERATE ANECHOIC RIRs (Direct Path Only, RT60=0) ====================
    fprintf('\n=== Generating ANECHOIC RIRs (Direct Path Only, RT60=0) ===\n');
    
    % RIR length (short, just enough for direct path delays)
    rir_len_ms = 100;
    rir_len_samples = round(rir_len_ms * 1e-3 * fs);
    
    % Generate direct-path-only RIRs
    rir_target_mic1       = build_anechoic_rir(target_positions, mic1_pos, rir_len_samples, fs, c);
    rir_target_mic2       = build_anechoic_rir(target_positions, mic2_pos, rir_len_samples, fs, c);
    rir_interference_mic1 = build_anechoic_rir(interf_positions, mic1_pos, rir_len_samples, fs, c);
    rir_interference_mic2 = build_anechoic_rir(interf_positions, mic2_pos, rir_len_samples, fs, c);
    
    % Store in struct (matching Task 2 format for consistency)
    rir_data = struct();
    rir_data.target = [rir_target_mic1, rir_target_mic2];
    rir_data.interference = [rir_interference_mic1, rir_interference_mic2];
    rir_data.rt60 = 0;  % Anechoic
    rir_data.type = 'anechoic';
    
    % Verify anechoic properties
    verify_anechoic_rirs(rir_target_mic1, rir_target_mic2, rir_interference_mic1, rir_interference_mic2, ...
                         target_positions, interf_positions, mic1_pos, mic2_pos, fs, c);
    
    %% ==================== APPLY ANECHOIC RIRs (Direct Path Convolution) ====================
    fprintf('\n=== Applying Anechoic RIRs (Direct Path) ===\n');
    
    target_mic1       = fftfilt(rir_target_mic1, target_signal);
    target_mic2       = fftfilt(rir_target_mic2, target_signal);
    interference_mic1 = fftfilt(rir_interference_mic1, interference_signal);
    interference_mic2 = fftfilt(rir_interference_mic2, interference_signal);
    
    % Truncate to original length
    target_mic1       = target_mic1(1:L);
    target_mic2       = target_mic2(1:L);
    interference_mic1 = interference_mic1(1:L);
    interference_mic2 = interference_mic2(1:L);
    
    % Mix target and interference
    x_si = [target_mic1 + interference_mic1, target_mic2 + interference_mic2];
    
    % Add AWGN at mics to reach desired SNR
    sigP   = mean(x_si(:).^2);
    noiseP = sigP / (10^(desired_snr/10));
    noise  = sqrt(noiseP) * randn(size(x_si));
    
    mixture_signal = x_si + noise;
    mixture_signal = mixture_signal / (max(abs(mixture_signal(:))) + eps) * 0.95;
    
    fprintf("   Anechoic mixture generated (SNR=%ddB, SIR=%ddB, Length=%d samples, RT60=0)\n\n", desired_snr, desired_sir, L);

else
    assert(exist(INPUT_MAT,"file")==2, "Cannot find INPUT_MAT: %s", INPUT_MAT);
    S = load(INPUT_MAT);

    assert(isfield(S,"mixture_signal"), "INPUT_MAT must contain mixture_signal.");
    mixture_signal = S.mixture_signal;
    if size(mixture_signal,2) == 2
    elseif size(mixture_signal,1) == 2
        mixture_signal = mixture_signal.';
    else
        error("mixture_signal must be N x 2 (or 2 x N).");
    end

    if isfield(S,"target_signal"),        target_signal = S.target_signal(:);        else, target_signal = []; end
    if isfield(S,"interference_signal"),  interference_signal = S.interference_signal(:); else, interference_signal = []; end
    if isfield(S,"rir_data"),             rir_data = S.rir_data;                     else, rir_data = []; end

    if isfield(S,"params") && isstruct(S.params)
        P = S.params;
        if isfield(P,"sampling_rate"), fs = P.sampling_rate; end
        if isfield(P,"sound_speed"),   c  = P.sound_speed;   end
        if isfield(P,"array_spacing"), mic_distance = P.array_spacing; end
        if isfield(P,"target_azimuth"), target_azimuth = P.target_azimuth; end
        if isfield(P,"interference_azimuth"), interf_azimuth = P.interference_azimuth; end
    end
    fprintf("   Mixture loaded from MAT file (Length=%d samples)\n\n", size(mixture_signal,1));
end

%% ===================== SAVE STEP 0 (raw mixture) =====================
fprintf("[Stage 3/10] Saving raw mixture to debug folder...\n");
audiowrite(fullfile(dbg_folder,"step00_mic1_mixture.wav"), wav_safe(normalize_audio(mixture_signal(:,1))), fs);
audiowrite(fullfile(dbg_folder,"step00_mic2_mixture.wav"), wav_safe(normalize_audio(mixture_signal(:,2))), fs);
fprintf("   Raw mixture saved (step00_mic1/2_mixture.wav)\n\n");

%% ===================== PIPELINE CONFIG (TUNED) =====================
fprintf("[Stage 4/10] Configuring processing pipeline...\n");
cfg = struct();

% Input filtering (stabilizes high-frequency phase/coherence)
cfg.do_input_lpf = true;  cfg.lpf_cut_hz = 7200; cfg.lpf_order = 6;
cfg.do_input_hpf = true;  cfg.hpf_cut_hz = 80;   cfg.hpf_order = 4;

% STFT
cfg.nfft   = 1024;
cfg.winLen = 1024;
cfg.hop    = 256;

% Mask behavior (more separation, but still smooth)
cfg.spatial_gamma = 22;
cfg.spatial_floor = 0.02;
cfg.mask_time_smooth = 0.85;
cfg.mask_freq_kernel = [0.2 0.6 0.2];

% MVDR stabilization
cfg.diagLoad      = 4e-3;
cfg.rn_use_all_frames = true;

% Postfilter: logMMSE (decision-directed)
cfg.dd_alpha   = 0.98;
cfg.psd_beta_n = 0.96;
cfg.psd_beta_s = 0.92;

% Gain shaping/smoothing
cfg.gain_floor     = 0.10;
cfg.gain_time_smooth = 0.90;
cfg.gain_freq_kernel = [0.25 0.5 0.25];

% Final mild time-domain cleanup
cfg.do_post_lpf = true;  cfg.post_lpf_hz = 7200; cfg.post_lpf_order = 4;

% DOA sign fix from geometry
dx = mic_positions(2,1) - mic_positions(1,1);
cfg.tau_sign = -sign(dx);  % should be -1 for your positions
fprintf("   Pipeline configured (NFFT=%d, Hop=%d, Target=%d deg, Interf=%d deg)\n\n", cfg.nfft, cfg.hop, target_azimuth, interf_azimuth);

%% ===================== RUN PIPELINE (WITH STEP TAPS) =====================
fprintf("[Stage 5/10] Running signal processing pipeline...\n");
fprintf("   * Input filtering (HPF: %dHz, LPF: %dHz)\n", cfg.hpf_cut_hz, cfg.lpf_cut_hz);
fprintf("   * STFT analysis\n");
fprintf("   * IPD spatial masking (gamma=%.1f)\n", cfg.spatial_gamma);
fprintf("   * MVDR beamforming\n");
fprintf("   * logMMSE postfilter\n");
x = double(mixture_signal);
x = x - mean(x,1);

[processed_signal, debug] = task1_pipeline_tuned( ...
    x, fs, c, mic_distance, target_azimuth, interf_azimuth, cfg);

processed_signal = normalize_audio(processed_signal);

% CRITICAL: Ensure processed_signal matches input length exactly (competition requirement)
input_length = size(mixture_signal, 1);
if length(processed_signal) < input_length
    % Pad with zeros if shorter
    processed_signal = [processed_signal; zeros(input_length - length(processed_signal), 1)];
elseif length(processed_signal) > input_length
    % Truncate if longer
    processed_signal = processed_signal(1:input_length);
end

fprintf("   Pipeline complete (Mean coherence=%.3f, Mean mask=%.3f)\n", debug.mean_coherence, mean(debug.Mtar(:)));
fprintf("   Length verification: mixture=%d, processed=%d (matched=%s)\n\n", ...
    input_length, length(processed_signal), string(length(processed_signal)==input_length));

%% ===================== SAVE STEP AUDIO OUTPUTS =====================
fprintf("[Stage 6/10] Saving intermediate processing stages...\n");
audiowrite(fullfile(dbg_folder,"step01_mic1_filtered.wav"), wav_safe(normalize_audio(debug.x_filt(:,1))), fs);
audiowrite(fullfile(dbg_folder,"step01_mic2_filtered.wav"), wav_safe(normalize_audio(debug.x_filt(:,2))), fs);

audiowrite(fullfile(dbg_folder,"step02_mvdr.wav"), wav_safe(normalize_audio(debug.y_mvdr)), fs);

audiowrite(fullfile(dbg_folder,"step03_post_logmmse.wav"), wav_safe(normalize_audio(debug.y_post)), fs);

audiowrite(fullfile(dbg_folder,"step04_final.wav"), wav_safe(processed_signal(:)), fs);
fprintf("   Intermediate stages saved (step01-04)\n\n");

%% ===================== DL DENOISING STAGE (CleanUNet) =====================
fprintf("[Stage 7/10] Running DL denoising (CleanUNet)...\n");
% Save pre-DL signal as sp_signal.wav
sp_signal_path = fullfile(task1_folder, "sp_signal.wav");
audiowrite(sp_signal_path, wav_safe(processed_signal(:)), fs);

% Prepare Python call (path-independent)
dl_output_dir = fullfile(task1_folder, "dl_temp");
if ~exist(dl_output_dir, "dir"), mkdir(dl_output_dir); end

% Get absolute path to dl_denoise.py (same directory as script)
python_script = fullfile(script_base_dir, "dl_denoise.py");

% Try multiple Python commands (handles different installations)
python_commands = {
    'python',           % Standard PATH command (Windows/Linux/Mac)
    'python3',          % Linux/Mac alternative
    'py -3',            % Windows Python Launcher (Python 3.x)
    'py',               % Windows Python Launcher (default version)
};

python_args = sprintf('"%s" --input "%s" --output "%s" --model cleanunet', ...
    python_script, sp_signal_path, dl_output_dir);

fprintf("   Detecting Python installation...\n");
python_found = false;
status = -1;

for i = 1:length(python_commands)
    test_cmd = sprintf('%s --version', python_commands{i});
    [test_status, ~] = system(test_cmd);
    
    if test_status == 0
        fprintf("   Found Python: %s\n", python_commands{i});
        python_cmd = sprintf('%s %s', python_commands{i}, python_args);
        fprintf("   Running CleanUNet model...\n");
        fprintf("   Command: %s\n", python_cmd);
        
        [status, cmdout] = system(python_cmd);
        
        if status == 0
            python_found = true;
            fprintf("%s\n", cmdout);
            break;
        else
            fprintf("   Failed with %s, trying next...\n", python_commands{i});
        end
    end
end

if ~python_found || status ~= 0
    fprintf("   ERROR: CleanUNet failed with all Python commands\n");
    if status ~= 0
        fprintf("   Python output:\n%s\n", cmdout);
    end
    fprintf("   NOTE: If Python is installed but not in PATH, edit line ~280 to specify full path:\n");
    fprintf("         python_commands = {''C:\\\\Python312\\\\python.exe''};  %% Windows example\n");
    fprintf("         python_commands = {''/usr/bin/python3''};              %% Linux/Mac example\n");
    warning("CleanUNet failed. Using classical DSP output only.");
    fprintf("\n");
else
    % Load DL-enhanced output
    dl_output_path = fullfile(dl_output_dir, "cleanunet_enhanced.wav");
    if exist(dl_output_path, "file") == 2
        [dl_signal, ~] = audioread(dl_output_path);
        dl_signal = to_mono(dl_signal);
        
        % Ensure same length as original
        L = min(numel(processed_signal), numel(dl_signal));
        processed_signal = dl_signal(1:L);
        processed_signal = normalize_audio(processed_signal);
        
        fprintf("   CleanUNet denoising applied successfully\n");
        
        % Save DL-enhanced version as step05
        audiowrite(fullfile(dbg_folder,"step05_cleanunet.wav"), wav_safe(processed_signal(:)), fs);
        fprintf("   DL-enhanced signal saved (step05_cleanunet.wav)\n\n");
    else
        fprintf("   WARNING: CleanUNet output not found\n\n");
        warning("CleanUNet output not found at: %s", dl_output_path);
    end
end

%% ===================== METRICS =====================
fprintf("[Stage 8/10] Computing performance metrics...\n");
metrics = struct();

if exist("target_signal","var") && ~isempty(target_signal)
    % Calculate OSINR_in_dB (mic-1 input vs target)
    input_mic1 = mixture_signal(:,1);
    target_ref = target_signal(:);
    
    % Match lengths
    L_in = min(length(input_mic1), length(target_ref));
    input_mic1 = input_mic1(1:L_in);
    target_in = target_ref(1:L_in);
    
    % Optimal scaling for input
    scale_in = (target_in' * input_mic1) / (input_mic1' * input_mic1 + 1e-12);
    input_scaled = input_mic1 * scale_in;
    noise_in = input_scaled - target_in;
    
    power_target = sum(target_in.^2) + 1e-12;
    power_noise_in = sum(noise_in.^2) + 1e-12;
    metrics.OSINR_in_dB = 10 * log10(power_target / power_noise_in);
    
    % Calculate OSINR_out_dB (processed output vs target)
    proc_sig = processed_signal(:);
    L_out = min(length(proc_sig), length(target_ref));
    proc_sig = proc_sig(1:L_out);
    target_out = target_ref(1:L_out);
    
    % Optimal scaling for output
    scale_out = (target_out' * proc_sig) / (proc_sig' * proc_sig + 1e-12);
    proc_scaled = proc_sig * scale_out;
    noise_out = proc_scaled - target_out;
    
    power_noise_out = sum(noise_out.^2) + 1e-12;
    metrics.OSINR_out_dB = 10 * log10(sum(target_out.^2 + 1e-12) / power_noise_out);
    
    % Calculate improvement
    metrics.OSINR_improvement_dB = metrics.OSINR_out_dB - metrics.OSINR_in_dB;
    
    % Calculate STOI (optional)
    metrics.STOI = NaN;
    if exist("stoi","file") == 2
        try
            metrics.STOI = stoi(proc_sig, target_out, fs);
        catch
        end
    end
    
    % Calculate ViSQOL (optional)
    metrics.ViSQOL = NaN;
    if exist("visqol","file") == 2
        try
            metrics.ViSQOL = visqol(proc_sig, target_out, fs, Mode="speech");
        catch
        end
    end
    
else
    metrics.OSINR_in_dB = NaN;
    metrics.OSINR_out_dB = NaN;
    metrics.OSINR_improvement_dB = NaN;
    metrics.STOI = NaN;
    metrics.ViSQOL = NaN;
end

% Processing diagnostics
metrics.mean_mask = mean(debug.Mtar(:));
metrics.mean_coherence = debug.mean_coherence;

fprintf("   Metrics computed successfully\n\n");

%% ===================== PARAMS =====================
fprintf("[Stage 9/10] Saving results and deliverables...\n");
params = struct();
params.sampling_rate = fs;
params.sound_speed   = c;
params.room_dimensions = room_dim;
params.microphone_positions = mic_positions;
params.array_spacing = mic_distance;

params.target_position = target_positions;
params.target_azimuth  = target_azimuth;
params.target_height   = target_positions(3);
params.target_hight    = target_positions(3);

params.interference_position = interf_positions;
params.interference_azimuth  = interf_azimuth;
params.interference_height   = interf_positions(3);
params.interence_hight       = interf_positions(3);

params.sir = desired_sir;
params.snr = desired_snr;

params.processing = cfg;

%% ===================== SAVE RULEBOOK DELIVERABLES =====================
% Verify all signal lengths match before saving
assert(size(processed_signal, 1) == size(mixture_signal, 1), ...
    'CRITICAL: processed_signal length (%d) must match mixture_signal length (%d)', ...
    size(processed_signal, 1), size(mixture_signal, 1));

save(OUT_MAT, ...
    "target_signal", "interference_signal", "mixture_signal", ...
    "rir_data", "processed_signal", "metrics", "params", "fs");

% IMPORTANT: make WAV writing safe (prevents audiowrite clipping warning)
if exist("target_signal","var") && ~isempty(target_signal)
    audiowrite(fullfile(task1_folder, "target_signal.wav"), wav_safe(target_signal(:)), fs);
end
if exist("interference_signal","var") && ~isempty(interference_signal)
    audiowrite(fullfile(task1_folder, "interference_signal1.wav"), wav_safe(interference_signal(:)), fs);
end
audiowrite(fullfile(task1_folder, "processed_signal.wav"), wav_safe(processed_signal(:)), fs);
fprintf("   All deliverables saved to: %s\n\n", task1_folder);

%% ===================== PERFORMANCE EVALUATION STAGE =====================
fprintf("[Stage 10/10] Verification with time-aligned analysis...\n");
fprintf("========================================\n");

if exist("target_signal","var") && ~isempty(target_signal)
    % Load the saved processed_signal.wav for verification
    processed_path = fullfile(task1_folder, "processed_signal.wav");
    [x_est, fs_est] = audioread(processed_path);
    x_ref = target_signal(:);
    
    % Ensure mono
    if size(x_est,2) > 1, x_est = mean(x_est,2); end
    
    % Resample if needed
    if fs_est ~= fs
        fprintf("Resampling estimated signal to match reference...\n");
        x_est = resample(x_est, fs, fs_est);
    end
    
    % Match lengths
    len = min(length(x_ref), length(x_est));
    x_ref = x_ref(1:len);
    x_est = x_est(1:len);
    
    % Time alignment using cross-correlation
    fprintf("   Performing time alignment via cross-correlation...\n");
    [c, lags] = xcorr(x_ref, x_est);
    [~, I] = max(abs(c));
    lag = lags(I);
    
    if lag > 0
        x_est = [zeros(lag, 1); x_est(1:end-lag)];
    elseif lag < 0
        x_est = x_est(-lag+1:end);
        x_ref = x_ref(1:length(x_est));
    end
    
    % Re-check lengths after alignment
    len = min(length(x_ref), length(x_est));
    x_ref = x_ref(1:len);
    x_est = x_est(1:len);
    
    % Calculate aligned OSINR for verification
    scaling_factor = (x_ref' * x_est) / (x_est' * x_est + 1e-12);
    x_est_scaled = x_est * scaling_factor;
    noise_residual = x_est_scaled - x_ref;
    power_signal = sum(x_ref.^2) + 1e-12;
    power_noise = sum(noise_residual.^2) + 1e-12;
    aligned_osinr = 10 * log10(power_signal / power_noise);
    
    fprintf("   Processed OSINR (main metric):    %.4f dB\n", metrics.OSINR_out_dB);
    fprintf("   Time lag: %d samples (%.3f ms)\n", lag, abs(lag)*1000/fs);
    fprintf("   Aligned OSINR (verification):     %.4f dB\n", aligned_osinr);
    fprintf("   Delta from main metric:           %.4f dB\n\n", aligned_osinr - metrics.OSINR_out_dB);
else
    fprintf("   WARNING: Target signal not available - skipping verification.\n\n");
end

fprintf("========================================\n");
fprintf("  PROCESSING COMPLETE\n");
fprintf("========================================\n\n");
fprintf("Output Folder: %s\n", task1_folder);
fprintf("MAT File:      %s\n", OUT_MAT);
fprintf("Debug Audio:   %s\n\n", dbg_folder);

fprintf("========================================\n");
fprintf("  PERFORMANCE METRICS (saved in MAT)\n");
fprintf("========================================\n\n");

% Recalculate metrics from saved WAV files with time alignment for display
if exist("target_signal","var") && ~isempty(target_signal)
    % Load saved WAV files
    mixture_wav_path = fullfile(dbg_folder, "step00_mic1_mixture.wav");
    processed_wav_path = fullfile(task1_folder, "processed_signal.wav");
    target_wav_path = fullfile(task1_folder, "target_signal.wav");
    
    % Calculate OSINR_in from saved mixture WAV with time alignment
    if exist(mixture_wav_path, "file") && exist(target_wav_path, "file")
        [mix_wav, ~] = audioread(mixture_wav_path);
        [tgt_wav, ~] = audioread(target_wav_path);
        mix_wav = to_mono(mix_wav);
        tgt_wav = to_mono(tgt_wav);
        
        L_mix = min(length(mix_wav), length(tgt_wav));
        mix_wav = mix_wav(1:L_mix);
        tgt_wav_mix = tgt_wav(1:L_mix);
        
        % Time alignment for mixture
        [c_mix, lags_mix] = xcorr(tgt_wav_mix, mix_wav);
        [~, I_mix] = max(abs(c_mix));
        lag_mix = lags_mix(I_mix);
        
        if lag_mix > 0
            mix_wav = [zeros(lag_mix, 1); mix_wav(1:end-lag_mix)];
        elseif lag_mix < 0
            mix_wav = mix_wav(-lag_mix+1:end);
            tgt_wav_mix = tgt_wav_mix(1:length(mix_wav));
        end
        
        L_mix = min(length(mix_wav), length(tgt_wav_mix));
        mix_wav = mix_wav(1:L_mix);
        tgt_wav_mix = tgt_wav_mix(1:L_mix);
        
        scale_mix = (tgt_wav_mix' * mix_wav) / (mix_wav' * mix_wav + 1e-12);
        mix_scaled = mix_wav * scale_mix;
        noise_mix = mix_scaled - tgt_wav_mix;
        
        power_tgt_mix = sum(tgt_wav_mix.^2) + 1e-12;
        power_noise_mix = sum(noise_mix.^2) + 1e-12;
        display_OSINR_in = 10 * log10(power_tgt_mix / power_noise_mix);
    else
        display_OSINR_in = metrics.OSINR_in_dB;
    end
    
    % Calculate OSINR_out, STOI, ViSQOL from saved processed_signal WAV with time alignment
    if exist(processed_wav_path, "file") && exist(target_wav_path, "file")
        [proc_wav, ~] = audioread(processed_wav_path);
        [tgt_wav, ~] = audioread(target_wav_path);
        proc_wav = to_mono(proc_wav);
        tgt_wav = to_mono(tgt_wav);
        
        L_proc = min(length(proc_wav), length(tgt_wav));
        proc_wav = proc_wav(1:L_proc);
        tgt_wav_proc = tgt_wav(1:L_proc);
        
        % Time alignment for processed signal
        [c_proc, lags_proc] = xcorr(tgt_wav_proc, proc_wav);
        [~, I_proc] = max(abs(c_proc));
        lag_proc = lags_proc(I_proc);
        
        if lag_proc > 0
            proc_wav = [zeros(lag_proc, 1); proc_wav(1:end-lag_proc)];
        elseif lag_proc < 0
            proc_wav = proc_wav(-lag_proc+1:end);
            tgt_wav_proc = tgt_wav_proc(1:length(proc_wav));
        end
        
        L_proc = min(length(proc_wav), length(tgt_wav_proc));
        proc_wav = proc_wav(1:L_proc);
        tgt_wav_proc = tgt_wav_proc(1:L_proc);
        
        scale_proc = (tgt_wav_proc' * proc_wav) / (proc_wav' * proc_wav + 1e-12);
        proc_scaled = proc_wav * scale_proc;
        noise_proc = proc_scaled - tgt_wav_proc;
        
        power_tgt_proc = sum(tgt_wav_proc.^2) + 1e-12;
        power_noise_proc = sum(noise_proc.^2) + 1e-12;
        display_OSINR_out = 10 * log10(power_tgt_proc / power_noise_proc);
        
        % STOI from aligned processed WAV
        display_STOI = NaN;
        if exist("stoi","file") == 2
            try
                display_STOI = stoi(proc_wav, tgt_wav_proc, fs);
            catch
            end
        end
        
        % ViSQOL from aligned processed WAV
        display_ViSQOL = NaN;
        if exist("visqol","file") == 2
            try
                display_ViSQOL = visqol(proc_wav, tgt_wav_proc, fs, Mode="speech");
            catch
            end
        end
    else
        display_OSINR_out = metrics.OSINR_out_dB;
        display_STOI = metrics.STOI;
        display_ViSQOL = metrics.ViSQOL;
    end
    
    display_improvement = display_OSINR_out - display_OSINR_in;
    
    % Print metrics from saved WAV files
    fprintf("Input SINR (from saved mixture.wav vs target.wav):\n");
    fprintf("  OSINR_in_dB:          %.2f dB\n\n", display_OSINR_in);
    
    fprintf("Output SINR (from saved processed_signal.wav vs target.wav):\n");
    fprintf("  OSINR_out_dB:         %.2f dB\n\n", display_OSINR_out);
    
    fprintf("Performance Improvement:\n");
    fprintf("  OSINR_improvement_dB: %.2f dB\n\n", display_improvement);
    
    if ~isnan(display_STOI) || ~isnan(display_ViSQOL)
        fprintf("Quality Metrics (from saved processed_signal.wav):\n");
        if ~isnan(display_STOI)
            fprintf("  STOI:                 %.4f\n", display_STOI);
        end
        if ~isnan(display_ViSQOL)
            fprintf("  ViSQOL:               %.4f (MOS)\n", display_ViSQOL);
        end
        fprintf("\n");
    end
    
    fprintf("Processing Diagnostics:\n");
    fprintf("  Mean Mask Value:      %.3f\n", metrics.mean_mask);
    fprintf("  Mean Coherence:       %.3f\n\n", metrics.mean_coherence);
else
    fprintf("No target signal available - metrics not computed\n\n");
end

fprintf("========================================\n\n");

%% =====================================================================
%                              FUNCTIONS
% =====================================================================

function y = to_mono(x)
    if size(x,2) > 1, y = mean(x,2); else, y = x; end
    y = y(:);
end

function y = normalize_audio(x)
    x = x(:);
    m = max(abs(x)) + 1e-12;
    y = 0.98 * (x / m);
end

function y = lowpass_filter(x, fs, fc, ord)
    x = x(:);
    [b,a] = butter(ord, fc/(fs/2), "low");
    y = filtfilt(b,a,x);
end

function y = highpass_filter(x, fs, fc, ord)
    x = x(:);
    [b,a] = butter(ord, fc/(fs/2), "high");
    y = filtfilt(b,a,x);
end

function h = build_anechoic_rir(src_pos, mic_pos, rir_len, fs, c)
    % ANECHOIC RIR: Direct path only, no reflections, RT60=0
    % Returns a single RIR impulse response (column vector)
    
    % Calculate distance and propagation delay
    dist = norm(src_pos - mic_pos);
    delay_sec = dist / c;
    delay_samples = delay_sec * fs;
    
    % Amplitude: 1/(4πd) free-field attenuation
    amplitude = 1 / (4 * pi * dist);
    
    % Create fractional-delay impulse (delta-like with accurate timing)
    h = create_fractional_impulse(delay_samples, rir_len, amplitude);
end

function h = create_fractional_impulse(delay_samples, L, amplitude)
    % Creates a fractional-delay impulse using windowed sinc interpolation
    % This gives us a delta-like impulse at the exact propagation delay
    
    n0 = floor(delay_samples);
    frac = delay_samples - n0;
    
    % Sinc interpolation kernel
    M = 41;  % Window length (odd)
    m = (-(M-1)/2:(M-1)/2)';
    win = hann(M, 'periodic');
    sinc_kernel = sinc(m - frac) .* win;
    sinc_kernel = sinc_kernel / (sum(sinc_kernel) + eps);
    
    % Place impulse at correct position in RIR
    h = zeros(L, 1);
    start_idx = max(1, n0 - floor((M-1)/2) + 1);
    end_idx = min(L, n0 + floor((M-1)/2) + 1);
    
    kernel_start = max(1, floor((M-1)/2) - n0 + 2);
    kernel_end = kernel_start + (end_idx - start_idx);
    
    if start_idx <= L && end_idx >= 1 && kernel_end <= M
        h(start_idx:end_idx) = sinc_kernel(kernel_start:kernel_end) * amplitude;
    end
end

function verify_anechoic_rirs(h_t1, h_t2, h_i1, h_i2, tgt_pos, int_pos, m1_pos, m2_pos, fs, c)
    % Verify that RIRs satisfy anechoic requirements
    fprintf('\n=== Verifying ANECHOIC RIR Properties ===\n');
    
    % Expected delays (direct path only)
    d_t1_expected = norm(tgt_pos - m1_pos) / c;
    d_t2_expected = norm(tgt_pos - m2_pos) / c;
    d_i1_expected = norm(int_pos - m1_pos) / c;
    d_i2_expected = norm(int_pos - m2_pos) / c;
    
    % Measured delays (peak position in RIR)
    [~, peak_t1] = max(abs(h_t1));
    [~, peak_t2] = max(abs(h_t2));
    [~, peak_i1] = max(abs(h_i1));
    [~, peak_i2] = max(abs(h_i2));
    
    d_t1_measured = (peak_t1 - 1) / fs;
    d_t2_measured = (peak_t2 - 1) / fs;
    d_i1_measured = (peak_i1 - 1) / fs;
    d_i2_measured = (peak_i2 - 1) / fs;
    
    % Direct path timing verification
    fprintf('Direct-Path Timing Verification:\n');
    fprintf('  Target  → Mic1: Expected=%.4f ms | Measured=%.4f ms | Error=%.4f ms\n', ...
            d_t1_expected*1000, d_t1_measured*1000, (d_t1_measured-d_t1_expected)*1000);
    fprintf('  Target  → Mic2: Expected=%.4f ms | Measured=%.4f ms | Error=%.4f ms\n', ...
            d_t2_expected*1000, d_t2_measured*1000, (d_t2_measured-d_t2_expected)*1000);
    fprintf('  Interf  → Mic1: Expected=%.4f ms | Measured=%.4f ms | Error=%.4f ms\n', ...
            d_i1_expected*1000, d_i1_measured*1000, (d_i1_measured-d_i1_expected)*1000);
    fprintf('  Interf  → Mic2: Expected=%.4f ms | Measured=%.4f ms | Error=%.4f ms\n', ...
            d_i2_expected*1000, d_i2_measured*1000, (d_i2_measured-d_i2_expected)*1000);
    
    % Check for absence of reflections (pre-peak energy should be ~0)
    energy_before_peak = sum(h_t1(1:max(1,peak_t1-1)).^2);
    total_energy = sum(h_t1.^2);
    pre_peak_ratio = energy_before_peak / (total_energy + eps);
    
    fprintf('\nAnechoic Verification:\n');
    fprintf('  Pre-peak energy ratio: %.6f (should be ≈0 for anechoic)\n', pre_peak_ratio);
    fprintf('  RIR length: %d samples (%.1f ms)\n', length(h_t1), length(h_t1)*1000/fs);
    fprintf('  RT60: 0 s (anechoic - no decay)\n');
    
    % Verification verdict
    max_timing_error_ms = max(abs([d_t1_measured-d_t1_expected, d_t2_measured-d_t2_expected, ...
                                    d_i1_measured-d_i1_expected, d_i2_measured-d_i2_expected])) * 1000;
    
    if max_timing_error_ms < 2.0 && pre_peak_ratio < 1e-6
        fprintf('✅ ANECHOIC VERIFICATION PASSED\n');
        fprintf('   - Max timing error: %.4f ms (< 2 ms)\n', max_timing_error_ms);
        fprintf('   - Pre-peak energy: %.2e (≈ 0)\n', pre_peak_ratio);
    else
        fprintf('⚠️  ANECHOIC VERIFICATION WARNING\n');
        if max_timing_error_ms >= 2.0
            fprintf('   - Timing error: %.4f ms (should be < 2 ms)\n', max_timing_error_ms);
        end
        if pre_peak_ratio >= 1e-6
            fprintf('   - Pre-peak energy: %.2e (should be ≈ 0)\n', pre_peak_ratio);
        end
    end
    fprintf('\n');
end


function [y_out, dbg] = task1_pipeline_tuned(x, fs, c, d, doa_t, doa_i, cfg)
    N = size(x,1);

    % A) Input filtering
    x_filt = x;
    if cfg.do_input_lpf
        x_filt(:,1) = lowpass_filter(x_filt(:,1), fs, cfg.lpf_cut_hz, cfg.lpf_order);
        x_filt(:,2) = lowpass_filter(x_filt(:,2), fs, cfg.lpf_cut_hz, cfg.lpf_order);
    end
    if cfg.do_input_hpf
        x_filt(:,1) = highpass_filter(x_filt(:,1), fs, cfg.hpf_cut_hz, cfg.hpf_order);
        x_filt(:,2) = highpass_filter(x_filt(:,2), fs, cfg.hpf_cut_hz, cfg.hpf_order);
    end

    % STFT
    win = sqrt(hann(cfg.winLen,"periodic"));
    X = stft_mc(x_filt, win, cfg.hop, cfg.nfft); % F x T x 2

    % B) IPD mask (signed tau) + smoothing
    Mtar = spatial_mask_ipd_signed(X, fs, cfg.nfft, d, c, doa_t, doa_i, ...
        cfg.spatial_gamma, cfg.spatial_floor, cfg.tau_sign);

    Mtar = smooth_mask_2d(Mtar, cfg.mask_time_smooth, cfg.mask_freq_kernel);

    % C) MVDR
    Ymvdr = mvdr_apply_masked_signed(X, fs, cfg.nfft, d, c, doa_t, ...
        Mtar, cfg.diagLoad, cfg.tau_sign, cfg.rn_use_all_frames);

    y_mvdr = istft_1ch(Ymvdr, win, cfg.hop, cfg.nfft);
    y_mvdr = y_mvdr(1:min(end,N));

    % D) Coherence-guided speech presence (for diagnostics + optional gating)
    [coh_mean] = mean_coherence_tracker(X);

    % E) logMMSE postfilter with strong smoothing
    Ypost = logmmse_postfilter(Ymvdr, Mtar, cfg.dd_alpha, cfg.psd_beta_n, cfg.psd_beta_s, ...
                              cfg.gain_floor, cfg.gain_time_smooth, cfg.gain_freq_kernel);

    y_post = istft_1ch(Ypost, win, cfg.hop, cfg.nfft);
    y_post = y_post(1:min(end,N));

    if cfg.do_post_lpf
        y_post = lowpass_filter(y_post, fs, cfg.post_lpf_hz, cfg.post_lpf_order);
    end

    y_out = y_post;

    dbg = struct();
    dbg.x_filt = x_filt;
    dbg.y_mvdr = y_mvdr;
    dbg.y_post = y_post;
    dbg.Mtar   = Mtar;
    dbg.mean_coherence = coh_mean;
end

function X = stft_mc(x, win, hop, nfft)
    x = double(x);
    [~,C] = size(x);
    X = [];
    for c = 1:C
        Xc = stft_1ch(x(:,c), win, hop, nfft);
        if isempty(X)
            [F,T] = size(Xc);
            X = zeros(F,T,C);
        end
        X(:,:,c) = Xc;
    end
end

function X = stft_1ch(x, win, hop, nfft)
    x = double(x(:));
    winLen = length(win);

    if length(x) < winLen
        x = [x; zeros(winLen-length(x),1)];
    end

    T = 1 + floor((length(x)-winLen)/hop);
    Lneed = (T-1)*hop + winLen;
    if length(x) < Lneed
        x = [x; zeros(Lneed-length(x),1)];
    end

    F = nfft/2 + 1;
    X = zeros(F, T);
    idx = (0:winLen-1).';
    for t = 1:T
        seg = x((t-1)*hop + idx + 1) .* win;
        spec = fft(seg, nfft);
        X(:,t) = spec(1:F);
    end
end

function x = istft_1ch(X, win, hop, nfft)
    X = double(X);
    [~,T] = size(X);
    winLen = length(win);
    L = (T-1)*hop + winLen;

    x = zeros(L,1);
    wsum = zeros(L,1);
    idx = (0:winLen-1).';

    for t = 1:T
        fullSpec = [X(:,t); conj(X(end-1:-1:2,t))];
        seg = real(ifft(fullSpec, nfft));
        seg = seg(1:winLen) .* win;

        pos = (t-1)*hop + idx + 1;
        x(pos) = x(pos) + seg;
        wsum(pos) = wsum(pos) + (win.^2);
    end

    x = x ./ max(wsum, 1e-8);
end

function M = spatial_mask_ipd_signed(X, fs, nfft, d, c, doa_t, doa_i, gamma, floorVal, tau_sign)
    X1 = X(:,:,1); X2 = X(:,:,2);
    [F,~] = size(X1);

    ipd = angle(X1 .* conj(X2));
    fHz = (0:F-1)' * (fs/nfft);

    tau_t = tau_sign * (d*cosd(doa_t))/c;
    ipd_t = wrapToPi_local(2*pi*fHz*tau_t);
    dt = wrapToPi_local(ipd - ipd_t);
    Lt = exp(gamma*(cos(dt)-1));

    if ~isempty(doa_i)
        tau_i = tau_sign * (d*cosd(doa_i))/c;
        ipd_i = wrapToPi_local(2*pi*fHz*tau_i);
        di = wrapToPi_local(ipd - ipd_i);
        Li = exp(gamma*(cos(di)-1));
        M = Lt ./ (Lt + Li + 1e-12);
    else
        mx = max(Lt, [], 2) + 1e-12;
        M = Lt ./ mx;
    end

    M = floorVal + (1-floorVal)*M;
end

function M2 = smooth_mask_2d(M, a_time, k_freq)
    [F,T] = size(M);
    M2 = M;

    if a_time > 0
        for t = 2:T
            M2(:,t) = a_time*M2(:,t-1) + (1-a_time)*M2(:,t);
        end
    end

    k = k_freq(:);
    k = k / sum(k);
    pad = floor(numel(k)/2);
    for t = 1:T
        v = M2(:,t);
        vp = [repmat(v(1),pad,1); v; repmat(v(end),pad,1)];
        vf = conv(vp, k, "same");
        M2(:,t) = vf(1+pad:pad+F);
    end

    M2 = min(1, max(0, M2));
end

function Y = mvdr_apply_masked_signed(X, fs, nfft, d, c, doa_t, Mtar, diagLoad, tau_sign, use_all_frames)
    [F,T,C] = size(X);
    if C ~= 2, error("MVDR expects 2 channels."); end

    fHz = (0:F-1)' * (fs/nfft);

    tau = tau_sign * (d*cosd(doa_t))/c;
    dvec = [ones(F,1), exp(-1j*2*pi*fHz*tau)];
    Y = zeros(F,T);

    for f = 1:F
        Xf = squeeze(X(f,:,:)).'; % 2 x T

        w_noise = 1 - Mtar(f,:);
        w_noise = max(w_noise, 1e-3);

        if use_all_frames
            denom = sum(w_noise) + 1e-12;
            Rn = (Xf .* w_noise) * (Xf') / denom;
        else
            idx = w_noise > 0.7;
            if nnz(idx) < 10
                denom = sum(w_noise) + 1e-12;
                Rn = (Xf .* w_noise) * (Xf') / denom;
            else
                Xsel = Xf(:,idx);
                Rn = (Xsel * Xsel') / max(1, size(Xsel,2));
            end
        end

        Rn = (Rn + Rn')/2;
        Rn = Rn + diagLoad * (trace(Rn)/2 + 1e-12) * eye(2);

        df = dvec(f,:).';
        tmp = Rn \ df;
        w = tmp / (df' * tmp + 1e-12);

        Y(f,:) = (w') * Xf;
    end
end

function coh_mean = mean_coherence_tracker(X)
    X1 = X(:,:,1); X2 = X(:,:,2);
    P11 = abs(X1).^2; P22 = abs(X2).^2;
    P12 = X1 .* conj(X2);
    coh = abs(P12).^2 ./ (P11.*P22 + 1e-12);
    coh_mean = mean(coh(:));
end

function Yout = logmmse_postfilter(Yin, Mtar, dd_alpha, beta_n, beta_s, gain_floor, gain_time_smooth, gain_freq_kernel)
    [F,T] = size(Yin);
    Py = abs(Yin).^2;

    Npsd = zeros(F,1);
    Spsd = zeros(F,1);

    Gprev = ones(F,1);
    gamma_prev = ones(F,1);

    k = gain_freq_kernel(:);
    k = k / sum(k);
    pad = floor(numel(k)/2);

    Yout = zeros(F,T);

    for t = 1:T
        m = Mtar(:,t);
        m = min(1, max(0, m));

        Ninst = (1-m) .* Py(:,t);
        Sinst = m     .* Py(:,t);

        if t == 1
            Npsd = max(Ninst, 1e-12);
            Spsd = max(Sinst, 1e-12);
        else
            Npsd = beta_n*Npsd + (1-beta_n)*max(Ninst, 1e-12);
            Spsd = beta_s*Spsd + (1-beta_s)*max(Sinst, 1e-12);
        end

        gamma = Py(:,t) ./ (Npsd + 1e-12);

        xi = dd_alpha*(Gprev.^2).*gamma_prev + (1-dd_alpha)*max(gamma - 1, 0);
        xi = max(xi, 1e-6);

        v = gamma .* xi ./ (1 + xi);
        v = max(v, 1e-12);

        G = (xi ./ (1 + xi)) .* exp(0.5 * expint(v));

        G = max(G, gain_floor);

        if gain_time_smooth > 0 && t > 1
            G = gain_time_smooth*Gprev + (1-gain_time_smooth)*G;
        end

        Gp = [repmat(G(1),pad,1); G; repmat(G(end),pad,1)];
        Gf = conv(Gp, k, "same");
        G = Gf(1+pad:pad+F);

        G = min(1.0, max(gain_floor, G));

        Yout(:,t) = Yin(:,t) .* G;

        Gprev = G;
        gamma_prev = gamma;
    end
end

function y = wrapToPi_local(x)
    y = mod(x + pi, 2*pi) - pi;
end

function metrics = calcMetrics_task1(clean_signal, enhanced_signal, fs)
    clean_signal    = double(clean_signal(:));
    enhanced_signal = double(enhanced_signal(:));

    L = min(numel(clean_signal), numel(enhanced_signal));
    clean_signal    = clean_signal(1:L);
    enhanced_signal = enhanced_signal(1:L);

    clean_signal    = clean_signal - mean(clean_signal);
    enhanced_signal = enhanced_signal - mean(enhanced_signal);

    err = enhanced_signal - clean_signal;

    metrics = struct();
    metrics.osinr_db = 10*log10( (mean(clean_signal.^2)+1e-12) / (mean(err.^2)+1e-12) );

    metrics.stoi = NaN;
    if exist("stoi","file") == 2
        try, metrics.stoi = stoi(enhanced_signal, clean_signal, fs); catch, end
    end

    metrics.pesq_mos = NaN;
    if exist("pesq","file") == 2
        try
            metrics.pesq_mos = pesq(enhanced_signal, clean_signal, fs);
        catch
            try, metrics.pesq_mos = pesq(clean_signal, enhanced_signal, fs); catch, end
        end
    end

    metrics.visqol = NaN;
    if exist("visqol","file") == 2
        try
            metrics.visqol = visqol(enhanced_signal, clean_signal, fs, Mode="speech", OutputMetric="MOS and NSIM");
        catch
        end
    end
end

% -------------------- ONLY NEW HELPER --------------------
function y = wav_safe(x, headroom)
    % Ensures data is within [-headroom, +headroom] to avoid audiowrite clipping warning.
    % Does nothing if already in range.
    if nargin < 2, headroom = 0.999; end
    y = double(x);
    y(~isfinite(y)) = 0;             % just in case
    mx = max(abs(y(:)));
    if mx > headroom && mx > 0
        y = y * (headroom / mx);
    end
end

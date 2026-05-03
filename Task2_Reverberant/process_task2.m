%% IEEE SPS Cup 2026 - Task 2 (ROBUST FEMALE SUPPRESSION + INTRO CLEANUP POSTSTEP + START DECLICK)
% Base pipeline keeps processed_signal.wav (your current best)
% Added post-step removes residual female leakage in first second ONLY
% and saves an extra file named by the step (no reverb added; minimal male change).
%
% NEW: Start "click/clutch" removal (VERY local, only first few ms)
%      - does NOT change timbre/pitch (rest of file untouched)
%      - no renormalization (keeps loudness the same except the click itself)
%
% NOTE FOR SUBMISSION:
% Save this script as: process_task2.m
% This code saves the required submission files/variables:
%   - Task2_Reverberant_5dB.mat  (with required variables)
%   - target_signal.wav
%   - interference_signal1.wav
%   - processed_signal.wav
% Extra (optional) outputs are named by their step.

clear; close all; clc;

%% ==================== CONFIGURATION ====================
male_speech_file   = 'target_signal.wav';
female_speech_file = 'interference_signal1.wav';

% Determine output directory (handle running from inside or outside Task2_Reverberant)
[script_path, ~, ~] = fileparts(mfilename('fullpath'));
[~, current_folder] = fileparts(script_path);

if strcmpi(current_folder, 'Task2_Reverberant')
    % Script is inside Task2_Reverberant, use current directory
    output_dir = script_path;
else
    % Script is outside, use subdirectory
    output_dir = fullfile(script_path, 'Task2_Reverberant');
end

if ~exist(output_dir, 'dir'), mkdir(output_dir); end

fs = 16000;
c  = 340;

room_dim = [4.9, 4.9, 4.9];
rt60     = 0.5;

mic1_pos = [2.41, 2.45, 1.5];
mic2_pos = [2.49, 2.45, 1.5];
mic_positions = [mic1_pos; mic2_pos]';

target_pos       = [2.45, 3.45, 1.5];  % male (target)
interference_pos = [3.22, 3.06, 1.5];  % female (interferer)

SIR_dB = 0;
SNR_dB = 5;

% --------- QUICK MODE (optional) ----------
USE_EXISTING_MIXTURE = false;
mixture_file = fullfile(output_dir, 'mixture_signal.wav'); % stereo mic1/mic2

%% ====== Post-step intro cleanup tuning (safe) ======
ENABLE_INTRO_CLEANUP = true;  % creates extra step-named wav
INTRO_SEC   = 1.0;            % only first 1 second is modified
XFADE_MS    = 60;             % crossfade to avoid boundary artifacts
M2          = 256;            % NLMS filter length
MU2         = 0.06;           % NLMS step (0.03..0.10). smaller = safer
LEAK2       = 1e-4;
GATE_RATIO2 = 0.40;           % higher = adapt less (protect male)
ENABLE_COMB_NOTCH = false;    % normally keep false

%% ====== NEW: Start click removal (super local) ======
ENABLE_START_DECLICK = true;

% These only affect the first ~50 ms and a tiny fade-in
DECLICK_CHECK_MS  = 50;    % analyze first 50 ms for a spike
DECLICK_REPAIR_MS = 4;     % if spike detected: interpolate ~2.5 ms around it
DECLICK_FADE_MS   = 8;     % always apply a smooth 6 ms fade-in to kill any boundary tick
DECLICK_THR_RATIO = 0.30;  % spike threshold relative to local peak (0.30..0.50)

%% ==================== STEP 1-4: BUILD MIXTURE (or load) ====================
if USE_EXISTING_MIXTURE
    fprintf('=== Loading existing mixture: %s ===\n', mixture_file);
    mix = audioread(mixture_file);
    if size(mix,2) == 1
        error('Mixture must be 2-channel stereo (mic1/mic2).');
    end
    if size(mix,2) > 2
        mix = mix(:,1:2);
    end
    mixture_signal = mix;
    mixture_signal = mixture_signal / (max(abs(mixture_signal(:))) + eps) * 0.95;

    target_signal = [];
    interference_signal = [];
    rir_data = struct();
else
    %% ==================== STEP 1: LOAD AUDIO ====================
    fprintf('=== STEP 1: Loading Audio ===\n');
    [male_audio, fs_male] = audioread(male_speech_file);
    [female_audio, fs_female] = audioread(female_speech_file);

    if fs_male ~= fs,   male_audio   = resample(male_audio,   fs, fs_male); end
    if fs_female ~= fs, female_audio = resample(female_audio, fs, fs_female); end
    if size(male_audio,2)   > 1, male_audio   = mean(male_audio,2); end
    if size(female_audio,2) > 1, female_audio = mean(female_audio,2); end

    min_length = min(length(male_audio), length(female_audio));
    male_audio   = male_audio(1:min_length);
    female_audio = female_audio(1:min_length);

    male_audio   = male_audio   / (max(abs(male_audio))   + eps) * 0.95;
    female_audio = female_audio / (max(abs(female_audio)) + eps) * 0.95;

    target_signal = male_audio;
    interference_signal = female_audio;

    %% ==================== STEP 2: GENERATE RIRs ====================
    fprintf('\n=== STEP 2: Generating RIRs ===\n');

    fprintf('Using fallback ISM\n');
    rir_target_mic1       = rir_ism(c, fs, mic1_pos, target_pos,       room_dim, rt60);
    rir_target_mic2       = rir_ism(c, fs, mic2_pos, target_pos,       room_dim, rt60);
    rir_interference_mic1 = rir_ism(c, fs, mic1_pos, interference_pos, room_dim, rt60);
    rir_interference_mic2 = rir_ism(c, fs, mic2_pos, interference_pos, room_dim, rt60);

    rir_data.target       = [rir_target_mic1, rir_target_mic2];
    rir_data.interference = [rir_interference_mic1, rir_interference_mic2];
    rir_data.rt60 = rt60;

    %% ==================== STEP 2B: VERIFY RT60 FROM GENERATED RIRs ====================
    % (Added only for verification; does not change pipeline outputs.)
    fprintf('\n=== STEP 2B: Verifying RT60 from generated RIRs (EDC estimate) ===\n');
    [rt_t1, dbg_t1] = estimate_rt60_edc(rir_target_mic1, fs); 
    [rt_t2, dbg_t2] = estimate_rt60_edc(rir_target_mic2, fs); 
    [rt_i1, dbg_i1] = estimate_rt60_edc(rir_interference_mic1, fs); 
    [rt_i2, dbg_i2] = estimate_rt60_edc(rir_interference_mic2, fs);

    fprintf('Target RIR  mic1 RT60_est: %.3f s | mic2 RT60_est: %.3f s | target=%.3f s\n', rt_t1, rt_t2, rt60);
    fprintf('Interf RIR  mic1 RT60_est: %.3f s | mic2 RT60_est: %.3f s | target=%.3f s\n', rt_i1, rt_i2, rt60);

    % Verification verdict (NO PLOT)
    tol = 0.10; % seconds tolerance for "close enough"
    rt_vec = [rt_t1 rt_t2 rt_i1 rt_i2];
    names  = {'Target mic1','Target mic2','Interf mic1','Interf mic2'};
    errs   = rt_vec - rt60;

    if all(isfinite(rt_vec)) && max(abs(errs)) <= tol
        fprintf('RT60 VERIFIED: all |RT60_est - %.3f| <= %.2f s\n', rt60, tol);
    else
        fprintf('RT60 NOT VERIFIED: tolerance=%.2f s (showing errors)\n', tol);
        for k = 1:4
            fprintf('  %s: %.3f s (err %+0.3f s)\n', names{k}, rt_vec(k), errs(k));
        end
    end

    %% ==================== STEP 3: APPLY REVERBERATION ====================
    fprintf('\n=== STEP 3: Applying Reverberation ===\n');

    target_mic1       = fftfilt(rir_target_mic1, male_audio);
    target_mic2       = fftfilt(rir_target_mic2, male_audio);
    interference_mic1 = fftfilt(rir_interference_mic1, female_audio);
    interference_mic2 = fftfilt(rir_interference_mic2, female_audio);

    L = length(male_audio);
    target_mic1       = target_mic1(1:L);
    target_mic2       = target_mic2(1:L);
    interference_mic1 = interference_mic1(1:L);
    interference_mic2 = interference_mic2(1:L);

    target_mic1       = target_mic1       / (max(abs(target_mic1))       + eps) * 0.8;
    target_mic2       = target_mic2       / (max(abs(target_mic2))       + eps) * 0.8;
    interference_mic1 = interference_mic1 / (max(abs(interference_mic1)) + eps) * 0.8;
    interference_mic2 = interference_mic2 / (max(abs(interference_mic2)) + eps) * 0.8;

    target_reverb       = [target_mic1, target_mic2];
    interference_reverb = [interference_mic1, interference_mic2];

    %% ==================== STEP 4: CREATE MIXTURE ====================
    fprintf('\n=== STEP 4: Creating Mixture ===\n');

    target_power       = sum(target_reverb(:).^2);
    interference_power = sum(interference_reverb(:).^2);
    interference_scale = sqrt(target_power/(interference_power + eps)) * 10^(SIR_dB/20);
    interference_reverb_scaled = interference_reverb * interference_scale;

    signal_plus_interference = target_reverb + interference_reverb_scaled;

    sigP   = mean(signal_plus_interference(:).^2);
    noiseP = sigP / (10^(SNR_dB/10));
    noise  = sqrt(noiseP) * randn(size(signal_plus_interference));

    mixture_signal = signal_plus_interference + noise;
    mixture_signal = mixture_signal / (max(abs(mixture_signal(:))) + eps) * 0.95;

    fprintf('Mixture created (SIR=%ddB, SNR=%ddB)\n', SIR_dB, SNR_dB);
end

%% ==================== STEP 5: STRONG FEMALE REMOVAL (NO ADDED REVERB) ====================
fprintf('\n=== STEP 5: STRONG FEMALE REMOVAL (GJ + DOA/IPD MASK) ===\n');

x1 = mixture_signal(:,1);
x2 = mixture_signal(:,2);
N  = min(length(x1), length(x2));
x1 = x1(1:N); x2 = x2(1:N);

% --- Compute exact TDOA from known geometry
tau_t = (norm(mic2_pos - target_pos)       - norm(mic1_pos - target_pos))       / c; % sec (t2 - t1)
tau_i = (norm(mic2_pos - interference_pos) - norm(mic1_pos - interference_pos)) / c;

fprintf('Target TDOA  (mic2-mic1): %.6f s (%.2f samples)\n', tau_t, tau_t*fs);
fprintf('Interf TDOA  (mic2-mic1): %.6f s (%.2f samples)\n', tau_i, tau_i*fs);

% --- Align to target in time-domain using fractional delay
d_t = tau_t * fs;  % samples
[x1a, x2a] = align_to_target_frac(x1, x2, d_t);

% Fixed beamformer (delay-and-sum to target)
y_ds = 0.5*(x1a + x2a);
y_ds = y_ds / (max(abs(y_ds))+eps) * 0.95;

% Blocking signal (target suppressed, interference preserved)
u_blk = 0.5*(x1a - x2a);

% --- Griffiths-Jim / GSC-style adaptive canceller (NLMS)
M  = 256;
mu = 0.15;
leak = 1e-4;
gate_ratio = 0.15;

y_gj = gsc_nlms_cancel(y_ds, u_blk, M, mu, leak, gate_ratio);
y_gj = y_gj / (max(abs(y_gj))+eps) * 0.95;

% --- DOA/IPD soft mask in STFT
nfft   = 1024;
winLen = 512;
hop    = 128;
w      = sqrt(hann(winLen,'periodic'));

X1 = stft_compat(x1a, w, hop, nfft);
X2 = stft_compat(x2a, w, hop, nfft);
Yg = stft_compat(y_gj, w, hop, nfft);

K = size(X1,1);
f = (0:K-1)' * (fs/nfft);

res_tau_i = (tau_i - tau_t);
ipd_i_exp = wrap_pi(-2*pi*f*res_tau_i);

ipd_obs = wrap_pi(angle(X2 .* conj(X1)));
gamma = coherence_smooth(X1, X2, 8);

sigma = 0.45;
beta  = 1.25;
pcoh  = 1.0;

dt = wrap_pi(ipd_obs - 0);
di = wrap_pi(ipd_obs - ipd_i_exp);

mt = exp(-(dt.^2) / (2*sigma^2));
mi = exp(-(di.^2) / (2*sigma^2));

mask = mt ./ (mt + beta*mi + 1e-8);
mask = mask .* (gamma.^pcoh);

mask_floor = 0.05;
mask = max(mask, mask_floor);

Y_masked = Yg .* mask;
y_masked = istft_compat(Y_masked, w, hop, nfft, N);

% Gentle speech-band shaping (does NOT add reverb)
y_masked = safe_highpass(y_masked, 70, fs);
y_masked = safe_lowpass(y_masked, 6500, fs);

% Final light smoothing
sm = movmean(y_masked, round(0.004*fs));
y_final = 0.92*y_masked + 0.08*sm;
y_final = y_final / (max(abs(y_final))+eps) * 0.95;

% ===== NEW: remove start click on base output (only first few ms) =====
if ENABLE_START_DECLICK
    y_final = remove_start_click(y_final, fs, DECLICK_CHECK_MS, DECLICK_REPAIR_MS, DECLICK_FADE_MS, DECLICK_THR_RATIO);
end

% Save base final (FINAL OUTPUT NAME MUST BE processed_signal.wav)
audiowrite(fullfile(output_dir,'processed_signal.wav'), y_final, fs);
fprintf('Saved base final: %s\n', fullfile(output_dir,'processed_signal.wav'));

%% ==================== STEP 5B: INTRO FEMALE CLEANUP POSTSTEP ====================
% Produces extra step said output while leaving processed_signal.wav logic intact.
if ENABLE_INTRO_CLEANUP
    fprintf('\n=== STEP 5B: INTRO FEMALE CLEANUP (step-named output) ===\n');

    % Reference from mixture (blocking), already aligned to target: u_blk
    % Apply gated NLMS cancellation ONLY on first INTRO_SEC
    N0 = min(N, round(INTRO_SEC*fs));
    y_fix = nlms_cancel_intro(y_final, u_blk, N0, M2, MU2, LEAK2, GATE_RATIO2);

    % Crossfade with original y_final at the boundary
    xf = min(round(XFADE_MS*1e-3*fs), max(8, floor(N0/4)));
    y2 = y_final;
    y2(1:(N0-xf)) = y_fix(1:(N0-xf));
    ww = linspace(0,1,xf)'; % 0->1
    y2((N0-xf+1):N0) = (1-ww).*y_fix((N0-xf+1):N0) + ww.*y_final((N0-xf+1):N0);

    % Optional harmonic notches on intro only (rarely needed)
    if ENABLE_COMB_NOTCH
        f0 = estimate_f0_quick(u_blk(1:N0), fs);
        if ~isnan(f0) && f0 > 140 && f0 < 350
            y2(1:N0) = comb_notch_intro(y2(1:N0), fs, f0);
            fprintf('Applied harmonic notches at ~%.1f Hz (intro only)\n', f0);
        else
            fprintf('F0 estimate unreliable; skipping comb-notch.\n');
        end
    end

    % Loudness match (keep overall level close to processed_signal.wav)
    g = rms(y_final) / (rms(y2) + 1e-12);
    y2 = y2 * g;
    pk = max(abs(y2)) + eps;
    if pk > 0.98
        y2 = y2 * (0.98/pk);
    end

    % ===== NEW: remove start click on the step5B output as well =====
    if ENABLE_START_DECLICK
        y2 = remove_start_click(y2, fs, DECLICK_CHECK_MS, DECLICK_REPAIR_MS, DECLICK_FADE_MS, DECLICK_THR_RATIO);
    end

    % Save the extra output (optional alternative processing)
    audiowrite(fullfile(output_dir,'step5B_intro_cleanup.wav'), y2, fs);

    fprintf('Saved step5B output: %s\n', fullfile(output_dir,'step5B_intro_cleanup.wav'));
end

%% ==================== STEP 5C: CLEANUNET DL ENHANCEMENT ====================
fprintf('\n=== STEP 5C: CleanUNet Deep Learning Enhancement ===\n');

% Save current output as sp_signal.wav (input to DL model)
sp_signal_path = fullfile(output_dir, 'sp_signal.wav');
audiowrite(sp_signal_path, y_final, fs);
fprintf('Saved classical DSP output: sp_signal.wav\n');

% Prepare DL temp directory
dl_temp_dir = fullfile(output_dir, 'dl_temp');
if ~exist(dl_temp_dir, 'dir')
    mkdir(dl_temp_dir);
end

% Get absolute paths for Python call (path-independent)
script_dir = fileparts(mfilename('fullpath'));
python_script = fullfile(script_dir, 'dl_denoise.py');

if ~exist(python_script, 'file')
    warning('dl_denoise.py not found at: %s. Skipping DL enhancement.', python_script);
    fprintf('Proceeding with classical DSP output only.\n');
else
    % Try multiple Python commands (handles different installations)
    python_commands = {
        'python',           % Standard PATH command (Windows/Linux/Mac)
        'python3',          % Linux/Mac alternative
        'py -3',            % Windows Python Launcher (Python 3.x)
        'py',               % Windows Python Launcher (default version)
    };
    
    python_args = sprintf('"%s" --input "%s" --output "%s" --model cleanunet', ...
        python_script, sp_signal_path, dl_temp_dir);
    
    fprintf('Detecting Python installation...\n');
    python_found = false;
    status = -1;
    
    for i = 1:length(python_commands)
        test_cmd = sprintf('%s --version', python_commands{i});
        [test_status, ~] = system(test_cmd);
        
        if test_status == 0
            fprintf('Found Python: %s\n', python_commands{i});
            python_cmd = sprintf('%s %s', python_commands{i}, python_args);
            fprintf('Running CleanUNet model...\n');
            fprintf('Command: %s\n', python_cmd);
            
            [status, cmdout] = system(python_cmd);
            
            if status == 0
                python_found = true;
                fprintf('CleanUNet completed successfully.\n');
                fprintf('Python output:\n%s\n', cmdout);
                break;
            else
                fprintf('Failed with %s, trying next...\n', python_commands{i});
            end
        end
    end
    
    if ~python_found || status ~= 0
        fprintf('ERROR: CleanUNet failed with all Python commands\n');
        if status ~= 0
            fprintf('Python output:\n%s\n', cmdout);
        end
        fprintf('NOTE: If Python is installed but not in PATH, edit line ~215 to specify full path:\n');
        fprintf('      python_commands = {''C:\\\\Python312\\\\python.exe''};  %% Windows example\n');
        fprintf('      python_commands = {''/usr/bin/python3''};              %% Linux/Mac example\n');
        warning('CleanUNet failed. Keeping classical DSP output.');
        fprintf('Keeping classical DSP output.\n');
    else
        % Load enhanced output
        enhanced_path = fullfile(dl_temp_dir, 'cleanunet_enhanced.wav');
        if exist(enhanced_path, 'file')
            [y_enhanced, fs_dl] = audioread(enhanced_path);
            
            % Verify sample rate match
            if fs_dl ~= fs
                warning('DL output sample rate mismatch (%d vs %d). Resampling.', fs_dl, fs);
                y_enhanced = resample(y_enhanced, fs, fs_dl);
            end
            
            % Ensure mono and length match
            if size(y_enhanced, 2) > 1
                y_enhanced = mean(y_enhanced, 2);
            end
            y_enhanced = y_enhanced(:);
            
            % Match length to original (trim or pad)
            if length(y_enhanced) > length(y_final)
                y_enhanced = y_enhanced(1:length(y_final));
            elseif length(y_enhanced) < length(y_final)
                y_enhanced = [y_enhanced; zeros(length(y_final) - length(y_enhanced), 1)];
            end
            
            % Normalize
            y_enhanced = y_enhanced / (max(abs(y_enhanced)) + eps) * 0.95;
            
            % Update y_final with DL-enhanced version
            y_final = y_enhanced;
            
            % Save as processed_signal.wav (overwrite)
            audiowrite(fullfile(output_dir,'processed_signal.wav'), y_final, fs);
            fprintf('Saved DL-enhanced output: processed_signal.wav\n');
        else
            warning('Enhanced output not found: %s', enhanced_path);
            fprintf('Keeping classical DSP output.\n');
        end
    end
end

%% ==================== STEP 6: METRICS ====================
fprintf('\n=== STEP 6: Computing Performance Metrics ===\n');

metrics = struct();
if ~isempty(target_signal)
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
    proc_sig = y_final(:);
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
    
    % Calculate STOI
    metrics.STOI = NaN;
    if exist('stoi','file') == 2
        try
            metrics.STOI = stoi(proc_sig, target_out, fs);
        catch
        end
    end
    
    % Calculate ViSQOL
    metrics.ViSQOL = NaN;
    if exist('visqol','file') == 2
        try
            metrics.ViSQOL = visqol(proc_sig, target_out, fs, Mode="speech");
        catch
        end
    end
    
    fprintf('   Metrics computed successfully\n\n');
else
    metrics.OSINR_in_dB = NaN;
    metrics.OSINR_out_dB = NaN;
    metrics.OSINR_improvement_dB = NaN;
    metrics.STOI = NaN;
    metrics.ViSQOL = NaN;
    fprintf('   WARNING: Target signal not available - skipping metrics\n\n');
end

%% ==================== STEP 7: SAVE DELIVERABLES ====================
fprintf('\n=== STEP 7: Saving Results and Deliverables ===\n');

% Required "processed_signal" variable must match processed_signal.wav
processed_signal = y_final;

% Params (comprehensive metadata like Task 1)
params = struct();
params.sampling_rate = fs;
params.sound_speed = c;
params.room_dimensions = room_dim;
params.rt60 = rt60;
params.microphone_positions = mic_positions;
params.array_spacing = norm(mic1_pos - mic2_pos);

params.target_position = target_pos;
params.target_azimuth = atan2d(target_pos(2) - mean([mic1_pos(2), mic2_pos(2)]), ...
                               target_pos(1) - mean([mic1_pos(1), mic2_pos(1)]));
params.target_height = target_pos(3);
params.target_hight = target_pos(3);  % Keep typo for consistency

params.interference_position = interference_pos;
params.interference_azimuth = atan2d(interference_pos(2) - mean([mic1_pos(2), mic2_pos(2)]), ...
                                     interference_pos(1) - mean([mic1_pos(1), mic2_pos(1)]));
params.interference_height = interference_pos(3);
params.interence_hight = interference_pos(3);  % Keep typo for consistency

params.sir = SIR_dB;
params.snr = SNR_dB;

% Ensure required signals exist
if isempty(target_signal) || isempty(interference_signal) || isempty(fieldnames(rir_data))
    error(['Submission pack requires target_signal, interference_signal, and rir_data. ' ...
           'Set USE_EXISTING_MIXTURE=false (recommended) or load/provide these variables.']);
end

% Save required WAV files
audiowrite(fullfile(output_dir,'target_signal.wav'), target_signal, fs);
audiowrite(fullfile(output_dir,'interference_signal1.wav'), interference_signal, fs);
audiowrite(fullfile(output_dir,'processed_signal.wav'), processed_signal, fs);
audiowrite(fullfile(output_dir,'mixture_signal.wav'), mixture_signal, fs);

% Save MAT file with all required variables
save(fullfile(output_dir,'Task2_Reverberant_5dB.mat'), ...
    'target_signal','interference_signal','mixture_signal','rir_data', ...
    'processed_signal','metrics','params','fs');

fprintf('   All deliverables saved to: %s\n\n', output_dir);

%% ==================== STEP 8: PERFORMANCE EVALUATION ====================
fprintf('=== STEP 8: Verification with Time-Aligned Analysis ===\n');
fprintf('========================================\n');

if ~isempty(target_signal)
    % Load the saved processed_signal.wav for verification
    processed_path = fullfile(output_dir, 'processed_signal.wav');
    [x_est, fs_est] = audioread(processed_path);
    x_ref = target_signal(:);
    
    % Ensure mono
    if size(x_est,2) > 1, x_est = mean(x_est,2); end
    
    % Resample if needed
    if fs_est ~= fs
        fprintf('Resampling estimated signal to match reference...\n');
        x_est = resample(x_est, fs, fs_est);
    end
    
    % Match lengths
    len = min(length(x_ref), length(x_est));
    x_ref = x_ref(1:len);
    x_est = x_est(1:len);
    
    % Time alignment using cross-correlation
    fprintf('   Performing time alignment via cross-correlation...\n');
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
    
    fprintf('   Processed OSINR (main metric):    %.4f dB\n', metrics.OSINR_out_dB);
    fprintf('   Time lag: %d samples (%.3f ms)\n', lag, abs(lag)*1000/fs);
    fprintf('   Aligned OSINR (verification):     %.4f dB\n', aligned_osinr);
    fprintf('   Delta from main metric:           %.4f dB\n\n', aligned_osinr - metrics.OSINR_out_dB);
else
    fprintf('   WARNING: Target signal not available - skipping verification.\n\n');
end

fprintf('========================================\n');
fprintf('  PROCESSING COMPLETE\n');
fprintf('========================================\n\n');
fprintf('Output Folder: %s\n', output_dir);
fprintf('MAT File:      Task2_Reverberant_5dB.mat\n');

fprintf('========================================\n');
fprintf('  PERFORMANCE METRICS (saved in MAT)\n');
fprintf('========================================\n\n');

% Recalculate metrics from saved WAV files with time alignment for display
if ~isempty(target_signal)
    % Load saved WAV files
    mixture_wav_path = fullfile(output_dir, 'mixture_signal.wav');
    processed_wav_path = fullfile(output_dir, 'processed_signal.wav');
    target_wav_path = fullfile(output_dir, 'target_signal.wav');
    
    % Calculate OSINR_in from saved mixture WAV with time alignment
    if exist(mixture_wav_path, 'file') && exist(target_wav_path, 'file')
        [mix_wav, ~] = audioread(mixture_wav_path);
        [tgt_wav, ~] = audioread(target_wav_path);
        if size(mix_wav,2) > 1, mix_wav = mix_wav(:,1); end
        if size(tgt_wav,2) > 1, tgt_wav = mean(tgt_wav,2); end
        mix_wav = mix_wav(:);
        tgt_wav = tgt_wav(:);
        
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
    if exist(processed_wav_path, 'file') && exist(target_wav_path, 'file')
        [proc_wav, ~] = audioread(processed_wav_path);
        [tgt_wav, ~] = audioread(target_wav_path);
        if size(proc_wav,2) > 1, proc_wav = mean(proc_wav,2); end
        if size(tgt_wav,2) > 1, tgt_wav = mean(tgt_wav,2); end
        proc_wav = proc_wav(:);
        tgt_wav = tgt_wav(:);
        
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
        if exist('stoi','file') == 2
            try
                display_STOI = stoi(proc_wav, tgt_wav_proc, fs);
            catch
            end
        end
        
        % ViSQOL from aligned processed WAV
        display_ViSQOL = NaN;
        if exist('visqol','file') == 2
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
    fprintf('Input SINR (from saved mixture.wav vs target.wav):\n');
    fprintf('  OSINR_in_dB:          %.2f dB\n\n', display_OSINR_in);
    
    fprintf('Output SINR (from saved processed_signal.wav vs target.wav):\n');
    fprintf('  OSINR_out_dB:         %.2f dB\n\n', display_OSINR_out);
    
    fprintf('Performance Improvement:\n');
    fprintf('  OSINR_improvement_dB: %.2f dB\n\n', display_improvement);
    
    if ~isnan(display_STOI) || ~isnan(display_ViSQOL)
        fprintf('Quality Metrics (from saved processed_signal.wav):\n');
        if ~isnan(display_STOI)
            fprintf('  STOI:                 %.4f\n', display_STOI);
        end
        if ~isnan(display_ViSQOL)
            fprintf('  ViSQOL:               %.4f (MOS)\n', display_ViSQOL);
        end
        fprintf('\n');
    end
else
    fprintf('No target signal available - metrics not computed\n\n');
end

fprintf('========================================\n\n');
fprintf('Required deliverables:\n');
fprintf('  processed_signal.wav (DL-enhanced final output)\n');
fprintf('  target_signal.wav\n');
fprintf('  interference_signal1.wav\n');
fprintf('  mixture_signal.wav\n');
fprintf('  Task2_Reverberant_5dB.mat\n');
fprintf('\nProcessing stages:\n');
fprintf('  sp_signal.wav (classical DSP output, input to DL)\n');
fprintf('  dl_temp/cleanunet_enhanced.wav (DL model output)\n');
if ENABLE_INTRO_CLEANUP
    fprintf('\nOptional output:\n');
    fprintf('  step5B_intro_cleanup.wav (alternative processing)\n');
end

%% ==================== HELPER FUNCTIONS ====================

function [x1a, x2a] = align_to_target_frac(x1, x2, d)
    if d > 0
        x1a = frac_delay(x1, d);
        x2a = x2;
    else
        x1a = x1;
        x2a = frac_delay(x2, -d);
    end
end

function y = frac_delay(x, d)
    L = 81;
    M = (L-1)/2; %#ok<NASGU>
    n = (-(L-1)/2:(L-1)/2)';
    h = sinc(n - d) .* hann(L,'periodic');
    h = h / (sum(h)+eps);
    y = conv(x, h, 'same');
end

function y = gsc_nlms_cancel(y_fixed, u_blk, M, mu, leak, gate_ratio)
    N = min(length(y_fixed), length(u_blk));
    y_fixed = y_fixed(1:N);
    u_blk   = u_blk(1:N);

    w = zeros(M,1);
    buf = zeros(M,1);
    y = zeros(N,1);
    eps_n = 1e-6;

    for n = 1:N
        buf = [u_blk(n); buf(1:end-1)];
        yhat = w.' * buf;
        e = y_fixed(n) - yhat;
        y(n) = e;

        if (u_blk(n)^2) > gate_ratio*(y_fixed(n)^2 + eps_n)
            norm2 = (buf.'*buf) + eps_n;
            w = (1 - leak)*w + (mu/norm2)*buf*e;
        end
    end
end

function X = stft_compat(x, win, hop, nfft)
    x = x(:);
    L = length(win);
    N = length(x);
    nFrames = 1 + floor((N - L)/hop);
    if nFrames < 1
        x = [x; zeros(L-N,1)];
        N = length(x);
        nFrames = 1;
    end
    K = nfft/2 + 1;
    X = zeros(K, nFrames);

    for t = 1:nFrames
        idx = (t-1)*hop + (1:L);
        frame = x(idx) .* win;
        F = fft(frame, nfft);
        X(:,t) = F(1:K);
    end
end

function x = istft_compat(X, win, hop, nfft, outLen)
    [K, nFrames] = size(X);
    L = length(win);
    N = (nFrames-1)*hop + L;

    x = zeros(N,1);
    wsum = zeros(N,1);

    for t = 1:nFrames
        idx = (t-1)*hop + (1:L);
        F = zeros(nfft,1);
        F(1:K) = X(:,t);
        F(K+1:end) = conj(F(K-1:-1:2));
        frame = real(ifft(F, nfft));
        frame = frame(1:L) .* win;

        x(idx) = x(idx) + frame;
        wsum(idx) = wsum(idx) + (win.^2);
    end

    x = x ./ (wsum + eps);

    if nargin >= 5 && ~isempty(outLen)
        x = x(1:min(outLen, length(x)));
        if length(x) < outLen
            x = [x; zeros(outLen - length(x),1)];
        end
    end
end

function y = wrap_pi(x)
    y = mod(x + pi, 2*pi) - pi;
end

function gamma = coherence_smooth(X1, X2, Tavg)
    P11 = abs(X1).^2;
    P22 = abs(X2).^2;
    P12 = X1 .* conj(X2);

    h = ones(1, Tavg)/Tavg;
    P11s = filter(h, 1, P11, [], 2);
    P22s = filter(h, 1, P22, [], 2);
    P12s = filter(h, 1, P12, [], 2);

    gamma = (abs(P12s).^2) ./ (P11s.*P22s + 1e-12);
    gamma = min(max(gamma, 0), 1);
end

function h = rir_ism(c, fs, r, s, L, rt60)
    V = prod(L);
    S = 2 * (L(1)*L(2) + L(1)*L(3) + L(2)*L(3));
    alpha = 0.161 * V / (S * rt60);
    alpha = min(max(alpha, 0.01), 0.99);

    n_samples = round(1.5 * rt60 * fs);
    h = zeros(n_samples, 1);

    for nx = -12:12
        for ny = -12:12
            for nz = -12:12
                s_img = [s(1)+2*nx*L(1), s(2)+2*ny*L(2), s(3)+2*nz*L(3)];
                dist = norm(r - s_img);
                delay = round(dist / c * fs);

                if delay < n_samples && delay > 0
                    n_ref = abs(nx) + abs(ny) + abs(nz);
                    amp = (1 - alpha)^n_ref / (4*pi*dist + eps);
                    h(delay) = h(delay) + amp;
                end
            end
        end
    end

    h = h / (max(abs(h)) + eps);
end

% ===== Added: RT60 estimator for verification (EDC fit) =====
function [rt60_est, dbg] = estimate_rt60_edc(h, fs)
    h = h(:);
    e = h.^2;

    edc = flipud(cumsum(flipud(e)));
    edc = edc / (max(edc) + eps);

    edc_db = 10*log10(edc + eps);
    t = (0:length(edc_db)-1)'/fs;

    hi = -5;
    lo = -35;
    idx = find(edc_db <= hi & edc_db >= lo);

    rt60_est = NaN;
    if numel(idx) >= 10
        p = polyfit(t(idx), edc_db(idx), 1); % dB = p1*t + p2
        slope = p(1);
        if slope < 0
            rt60_est = -60 / slope;
        end
    end

    dbg.t = t;
    dbg.edc_db = edc_db;
end

% ===== Post-step helpers =====

function y = nlms_cancel_intro(y_in, u_ref, N0, M, mu, leak, gate_ratio)
    N = length(y_in);
    y = y_in;

    w = zeros(M,1);
    buf = zeros(M,1);
    eps_n = 1e-8;

    for n = 1:N0
        buf = [u_ref(n); buf(1:end-1)];
        yhat = w.' * buf;
        e = y_in(n) - yhat;
        y(n) = e;

        if (u_ref(n)^2) > gate_ratio*(y_in(n)^2 + eps_n)
            norm2 = (buf.'*buf) + eps_n;
            w = (1 - leak)*w + (mu/norm2)*buf*e;
        end
    end

    if N0 < N
        y(N0+1:end) = y_in(N0+1:end);
    end
end

function f0 = estimate_f0_quick(x, fs)
    x = x(:);
    x = x - mean(x);
    x = x / (max(abs(x))+eps);

    frame = round(0.040*fs);
    hop   = round(0.010*fs);
    minF0 = 140; maxF0 = 350;

    minLag = floor(fs/maxF0);
    maxLag = ceil(fs/minF0);

    f0s = [];
    for i = 1:hop:(length(x)-frame+1)
        xf = x(i:i+frame-1) .* hann(frame,'periodic');
        r = xcorr(xf, maxLag, 'coeff');
        r = r(maxLag+1:end);

        rr = r(minLag:maxLag);
        [p, idx] = max(rr);

        if p > 0.25
            lag = (minLag + idx - 1);
            f0s(end+1) = fs/lag; %#ok<AGROW>
        end
    end

    if numel(f0s) < 5
        f0 = NaN;
    else
        f0 = median(f0s);
    end
end

function y = comb_notch_intro(y, fs, f0)
    y = y(:);
    Q = 45;
    maxF = min(3000, fs/2-50);
    harms = f0:f0:maxF;

    for f = harms
        w0 = f/(fs/2);
        bw = w0/Q;
        [b,a] = iirnotch(w0, bw);
        y = filtfilt(b,a,y);
    end
end

% ===== NEW: start-click remover (tiny, safe, no loudness changes) =====
function y2 = remove_start_click(y, fs, check_ms, repair_ms, fade_ms, thr_ratio)
% Removes a short "click/clutch" at the beginning without affecting timbre/pitch.
% - Only touches first ~50 ms, and fades first ~6 ms.
% - No renormalization (keeps loudness same except the click itself).

    y2 = y(:);
    N = length(y2);
    if N < 32, return; end

    Ncheck = min(N, round(check_ms*1e-3*fs));
    if Ncheck < 10, return; end

    seg = y2(1:Ncheck);
    d   = abs(diff(seg));
    [dmax, imax] = max(d);                  % imax in diff domain
    local_peak = max(abs(seg)) + eps;

    % Spike repair if strong derivative jump exists
    if dmax > thr_ratio * local_peak
        W  = max(6, round(repair_ms*1e-3*fs));  % samples
        c0 = imax + 1;                          % center in signal index
        i1 = max(1, c0 - floor(W/2));
        i2 = min(Ncheck, c0 + floor(W/2));

        left  = y2(max(1, i1-1));
        right = y2(min(N, i2+1));

        y2(i1:i2) = linspace(left, right, i2-i1+1).';
    end

    % Always apply a very short smooth fade-in (kills boundary tick)
    Nfade = min(N, round(fade_ms*1e-3*fs));
    if Nfade >= 4
        t = linspace(0,1,Nfade).';
        w = sin(0.5*pi*t).^2;               % 0 -> 1 smooth
        y2(1:Nfade) = y2(1:Nfade) .* w;
    end
end

% ===== Safe HP/LP without requiring Audio Toolbox functions =====
function y = safe_highpass(x, fc, fs)
    try
        y = highpass(x, fc, fs);
    catch
        [b,a] = butter(4, fc/(fs/2), 'high');
        y = filtfilt(b,a,x);
    end
end

function y = safe_lowpass(x, fc, fs)
    try
        y = lowpass(x, fc, fs);
    catch
        [b,a] = butter(6, fc/(fs/2), 'low');
        y = filtfilt(b,a,x);
    end
end

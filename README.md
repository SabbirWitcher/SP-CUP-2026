# Audio Signal Processing Pipeline (IEEE SPS Cup 2026)

This repository contains the MATLAB implementation for Task 1 (Anechoic) and Task 2 (Reverberant) of the IEEE Signal Processing Cup 2026. The pipeline focuses on robust female speaker suppression and deep learning-enhanced speech denoising.

## Overview

The scripts provided implement a complete audio enhancement pipeline, moving from raw microphone mixtures to high-fidelity target speech extraction. It utilizes a hybrid approach:

*   **Classical DSP:** Spatial filtering (MVDR Beamforming), Griffiths-Jim adaptive cancellation, and IPD (Inter-channel Phase Difference) masking.
*   **Deep Learning:** Post-processing via the CleanUNet model to remove residual artifacts and noise.

### Key Features

*   **Dual-Task Support:** Optimized scripts for both anechoic (Task 1) and reverberant (Task 2) environments.
*   **Robust Interference Suppression:** Targeted suppression of female interference while preserving male target speech.
*   **Smart Cleanup:**
    *   **Intro Cleanup:** Special handling for the first second of audio to eliminate early leakage.
    *   **Start De-clicking:** Removes local "clutch" or click artifacts in the first few milliseconds.
*   **Automated Metrics:** Calculates OSINR (Output Signal-to-Interference-plus-Noise Ratio), STOI, and ViSQOL.

## Repository Structure

| File | Description |
| :--- | :--- |
| process_task1.m | Main script for Task 1 (Anechoic environment). |
| process_task2.m | Main script for Task 2 (Reverberant environment). |
| dl_denoise.py | Python wrapper to run the CleanUNet deep learning model. |
| target_signal.wav | Example target audio (Male speech). |
| interference_signal1.wav | Example interference audio (Female speech). |

## Dataset Acknowledgement

The speech signals used in this pipeline for simulation and testing are sourced from the **LibriSpeech** ASR corpus. LibriSpeech is a large-scale corpus of read English speech based on LibriVox audiobooks, which provides the foundational male and female voice samples for the target and interference signals used in this implementation.


## Processing Pipeline

The pipeline follows a structured stage-based approach:

1.  **Signal Building:** Loads source audio and generates/applies Room Impulse Responses (RIRs).
2.  **Spatial Alignment:** Aligns microphone signals to the target TDOA (Time Difference of Arrival).
3.  **Spatial Filtering:**
    *   **MVDR/GSC:** Suppresses interference based on spatial location.
    *   **IPD Masking:** Applies a soft mask in the STFT domain to further isolate the target.
4.  **Deep Learning Enhancement:** The output is passed to dl_denoise.py, which utilizes CleanUNet for high-fidelity refinement.
5.  **Performance Verification:** Time-aligned cross-correlation analysis to verify OSINR improvement.

## Getting Started

### Prerequisites

*   MATLAB (R2021b or later recommended)
    *   Signal Processing Toolbox
*   Python 3.8+
    *   torch, numpy, scipy
    *   cleanunet model dependencies
*   Optional: stoi and visqol functions in your MATLAB path for quality metrics.

### Execution

1.  **Task 1:** Run process_task1_tuned_smooth.m in MATLAB.
2.  **Task 2:** Run process_task2.m in MATLAB.

The scripts will automatically attempt to locate your Python installation to run the DL stage. If Python is not in your system PATH, update the python_commands cell in the MATLAB scripts with your absolute path.

### Outputs

Results are saved in task-specific folders (Task1_Anechoic/ or Task2_Reverberant/):

*   **processed_signal.wav:** The final enhanced audio.
*   **TaskX_Reverberant_5dB.mat:** Data file containing signals, metrics, and parameters for submission.
*   **debug_audio/:** Intermediate stages (Beamforming, Masking, etc.) for analysis.

## Technical Parameters

The system is configured for a 2-microphone linear array with the following default settings:

*   **Sampling Rate:** 16,000 Hz
*   **Array Spacing:** 0.08 m
*   **Target SNR:** 5 dB
*   **Target SIR:** 0 dB

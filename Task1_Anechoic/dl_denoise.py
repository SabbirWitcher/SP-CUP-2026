#!/usr/bin/env python3
"""
DL Denoising for MATLAB Pipeline
Usage: python dl_denoise.py --input audio.wav --output outdir --model cleanunet

REQUIRED PYTHON PACKAGES:
--------------------------
Core dependencies:
    python -m pip install torch soundfile

Model-specific:
    python -m pip install git+https://github.com/facebookresearch/denoiser  # For DNS64
    python -m pip install cleanunet --no-deps                                # For CleanUNet
    
CleanUNet dependencies:
    python -m pip install pillow inflect scipy tqdm pystoi requests

Complete installation (all models):
    python -m pip install torch soundfile
    python -m pip install git+https://github.com/facebookresearch/denoiser
    python -m pip install cleanunet --no-deps
    python -m pip install pillow inflect scipy tqdm pystoi requests
"""

import os
import sys
import argparse
import warnings
warnings.filterwarnings('ignore')

def main():
    parser = argparse.ArgumentParser(description='Apply DL denoising to audio')
    parser.add_argument('--input', required=True, help='Input WAV file')
    parser.add_argument('--output', required=True, help='Output directory')
    parser.add_argument('--model', choices=['dns64', 'cleanunet', 'both'], 
                        default='cleanunet', help='Model to use')
    args = parser.parse_args()
    
    # Validate
    if not os.path.exists(args.input):
        print(f"ERROR: Input file not found: {args.input}", file=sys.stderr)
        return 1
    
    os.makedirs(args.output, exist_ok=True)
    
    # Import here (after args parsed) for faster startup
    import torch
    import soundfile as sf
    
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    print(f"[INFO] Device: {device}", flush=True)
    print(f"[INFO] Input: {args.input}", flush=True)
    
    # Load audio (use soundfile to avoid torchcodec dependency)
    audio_np, sr = sf.read(args.input)
    # Convert to torch tensor for DNS64
    if audio_np.ndim > 1:
        audio_np_mono = audio_np[:, 0]  # Take first channel if stereo
    else:
        audio_np_mono = audio_np
    wav = torch.FloatTensor(audio_np_mono).unsqueeze(0)  # Shape: [1, samples]
    
    # === DNS64 ===
    if args.model in ['dns64', 'both']:
        print("[INFO] Running DNS64...", flush=True)
        try:
            from denoiser import pretrained
            from denoiser.dsp import convert_audio
            
            model = pretrained.dns64().to(device)
            wav_conv = convert_audio(wav, sr, model.sample_rate, model.chin)
            
            with torch.no_grad():
                out = model(wav_conv[None].to(device))[0]
            
            out_path = os.path.join(args.output, 'dns64_enhanced.wav')
            sf.write(out_path, out.cpu().squeeze().numpy(), model.sample_rate)
            print(f"[SUCCESS] {out_path}", flush=True)
            
            del model, wav_conv, out
            torch.cuda.empty_cache()
            
        except Exception as e:
            print(f"[ERROR] DNS64 failed: {e}", file=sys.stderr)
            if args.model == 'dns64':
                return 1
    
    # === CleanUNet ===
    if args.model in ['cleanunet', 'both']:
        print("[INFO] Running CleanUNet...", flush=True)
        try:
            from cleanunet import CleanUNet
            
            model = CleanUNet.from_pretrained("full", device=str(device))
            audio_t = torch.FloatTensor(audio_np_mono).unsqueeze(0).unsqueeze(0).to(device)
            
            with torch.no_grad():
                out = model(audio_t)
            
            out_path = os.path.join(args.output, 'cleanunet_enhanced.wav')
            sf.write(out_path, out.squeeze().cpu().numpy(), sr)
            print(f"[SUCCESS] {out_path}", flush=True)
            
            del model, audio_t, out
            torch.cuda.empty_cache()
            
        except Exception as e:
            print(f"[ERROR] CleanUNet failed: {e}", file=sys.stderr)
            if args.model == 'cleanunet':
                return 1
    
    print("[INFO] Complete!", flush=True)
    return 0

if __name__ == "__main__":
    sys.exit(main())

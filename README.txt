================================================================================
  IEEE SIGNAL PROCESSING CUP 2026 - PHASE 2
  Audio Zooming Simulation With a Two Microphone Smartphone Array
================================================================================

================================================================================
DIRECTORY STRUCTURE
================================================================================

SP cup/
|
|-- requirements.txt                   # Python dependencies
|-- README.md                          # Documentation (Markdown)
|-- README.txt                         # Documentation (Plain text)
|
|-- Task1_Anechoic/                    # Task 1: Anechoic processing
|   |-- process_task1.m                # MAIN SCRIPT FOR TASK 1
|   |-- dl_denoise.py                  # Deep learning denoising script
|   |-- target_signal.wav              # Clean male speech (input)
|   |-- interference_signal1-19.wav    # Interference sources
|   |-- processed_signal.wav           # Final enhanced output
|   |-- sp_signal.wav                  # Pre-DL signal
|   |-- Task1_Anechoic_5dB.mat        # Complete MAT file with all variables
|   |-- dl_temp/                       # DL model outputs
|   +-- debug_audio/                   # Intermediate processing stages
|
+-- Task2_Reverberant/                 # Task 2: Reverberant processing
    |-- process_task2.m                # MAIN SCRIPT FOR TASK 2
    |-- dl_denoise.py                  # Deep learning denoising script
    |-- target_signal.wav              # Clean male speech (input)
    |-- interference_signal1-19.wav    # Interference sources
    |-- mixture_signal.wav             # 2-channel mixture
    |-- processed_signal.wav           # Final enhanced output
    |-- sp_signal.wav                  # Pre-DL signal
    |-- step5B_intro_cleanup.wav       # Alternative processing (optional)
    |-- Task2_Reverberant_5dB.mat     # Complete MAT file with all variables
    +-- dl_temp/                       # DL model outputs


================================================================================
INSTALLATION
================================================================================

STEP 1: INSTALL PYTHON DEPENDENCIES FOR dl_denoise.py
------------------------------------------------------

Open Command Prompt or PowerShell and run:

  python -m pip install cffi
  python -m pip install torch soundfile cleanunet --no-deps
  python -m pip install pillow inflect scipy tqdm pystoi requests

NOTE: If you encounter errors, try installing packages one at a time.


STEP 2: VERIFY INSTALLATION
----------------------------

  python dl_denoise.py --help

You should see usage instructions.


================================================================================
TROUBLESHOOTING: PYTHON NOT FOUND
================================================================================

AUTOMATIC DETECTION
-------------------

The MATLAB scripts automatically try multiple Python commands:
  - python (Windows/Linux/Mac)
  - python3 (Linux/Mac alternative)
  - py -3 (Windows Python Launcher)
  - py (Windows Python Launcher default)

If all automatic detection fails, you'll see an error message.


MANUAL CONFIGURATION
--------------------

If you get "python is not recognized" errors:


OPTION 1: ADD PYTHON TO PATH (Recommended)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

WINDOWS:
  1. Find your Python installation directory
     Example: C:\Python312\ or C:\Users\YourName\AppData\Local\Programs\Python\Python312\

  2. Add to System PATH:
     - Right-click "This PC" -> Properties -> Advanced System Settings
     - Environment Variables -> System Variables -> Path -> Edit -> New
     - Add: C:\Python312\ and C:\Python312\Scripts\

  3. Restart MATLAB

LINUX/MAC:
  which python3              # Find Python location
  export PATH="/usr/local/bin:$PATH"  # Add to ~/.bashrc or ~/.zshrc


OPTION 2: EDIT MATLAB SCRIPTS
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

If you cannot modify PATH, edit the scripts directly:

In process_task1.m (around line 280) and process_task2.m (around line 215):

Find this section:
  python_commands = {
      'python',
      'python3',
      'py -3',
      'py',
  };

Replace with your full Python path:

  WINDOWS EXAMPLE (use double backslashes):
  python_commands = {
      'C:\\Python312\\python.exe',
  };

  LINUX/MAC EXAMPLE:
  python_commands = {
      '/usr/bin/python3',
  };

NOTE: The scripts will still work without Python - they'll use classical
      DSP output only (without deep learning enhancement).


================================================================================
HOW TO RUN
================================================================================

TASK 1: ANECHOIC PROCESSING
----------------------------

1. Open the Task1_Anechoic directory in MATLAB

2. Run in MATLAB:

   >> process_task1

3. Output files will be saved in the same directory


TASK 2: REVERBERANT PROCESSING
-------------------------------

1. Open the Task2_Reverberant directory in MATLAB

2. Run in MATLAB:

   >> process_task2

3. Output files will be saved in the same directory


================================================================================
IEEE Signal Processing Cup 2026 Phase 2
Bangladesh University of Engineering and Technology (BUET)
================================================================================

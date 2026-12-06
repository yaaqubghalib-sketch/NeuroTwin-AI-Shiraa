# NeuroTwin AI | NEUOMA — Windows research build

## Installed release
Double-click launch_neuoma_yaaqub.bat. In Cases, open the case library or choose Import local NIfTI. For authorized, de-identified, pre-aligned scans, select T1, T1CE, T2 and FLAIR from the same subject. Validate and import, then Prepare case automatically, then Run MONAI. Scroll any MRI plane, select AI segmentation, and drag or zoom the 3D view. Open Parallel Futures, compute the scenarios, move the timeline and use Export Report.

Research simulation. This is not a treatment recommendation. Running the pipeline does not establish segmentation accuracy.

## Build from this source archive
Use 64-bit Windows, CPython 3.14 and Godot 4.7.2 GL Compatibility. Prepare a Python installation with the pinned distributions in requirements.txt and place it at tools/python (python.exe plus its complete runtime). Place the Windows Godot executable at tools/godot/Godot_v4.7.2-stable_win64.exe. Install matching PyTorch wheels for the target device. Obtain the authorized EMA1000 checkpoint separately and place it at Source Code/ema1000_model/model/ema1000.pt (SHA-256 b0237c96441c8d80c438ae7b42967ef8727ddce5431569a25b13436a33757810). Model configuration is included. The case contract starts empty and is extended by successful local inference. Import your own authorized MRI. The Windows release separately contains the demonstration assets and observed LUMIERE Patient-048 visits. The Observed follow-up tab reads prepared visit descriptors in data/imported_cases.

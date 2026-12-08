# Hand models

`HandDetector.mlpackage` and `HandLandmarks.mlpackage` are converted from Google's MediaPipe hand landmarker
model bundle (`hand_landmarker.task`, float16, version 1, SHA-256
`fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1`), licensed under the Apache License 2.0
(https://www.apache.org/licenses/LICENSE-2.0). The weights are unchanged except for conversion to float16 Core ML
and the input's 1/255 scale folded into the first convolution.

Regenerate them with `uv run native/tools/convert_hand_models.py`; `swift test` in `native/Packages/KeyFitKit` then checks
that every operation runs on the Neural Engine, and the camera app reports the same check from each device at launch.

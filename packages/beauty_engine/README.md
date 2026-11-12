# beauty_engine

Beauty filter engine ported from the `beauty_studio` prototype
(`/Users/user/Documents/PruebasConcepto/rea/tiktok/beauty_studio`): skin
retouch (9 Flutter fragment shaders), 32 reshape sliders (GPU warp), 7
procedural makeup layers, one-click presets, and an optional neural blemish
stage, all over `ui.Image` plus MediaPipe face landmarks (478 points).

Landmarks come from the host app's native channel
`beauty_studio/face_landmarker` (implemented in `bg_camera`); this package
only parses them (`parseFaces`). Load shaders with
`Shaders.load(package: 'beauty_engine')`.

## ⚠️ License: blemish.onnx is non-commercial

`assets/models/blemish.onnx` was trained on **FFHQ (CC BY-NC-SA)** —
**non-commercial use only**. Shipping it in a paid or ad-supported app
violates the dataset license. The user has explicitly accepted this risk for
now (2026-11-11).

- To strip it: the neural stage is an optional constructor argument of
  `BeautyPipeline` (`neural: []`); don't pass a `FaceGanStage` and drop the
  asset. Nothing else changes.
- To replace it: retrain on licensed or self-made before/after pairs with
  the upstream recipe (`beauty_studio/../poc/training/train_blemish.py`) and
  swap the file; same architecture, no code changes.

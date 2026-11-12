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


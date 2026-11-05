# Plan: reordenar/reemplazar fragmentos, flash y control por gestos

## Contexto
Hoy la grabadora (`lib/features/recorder/`) solo agrega fragmentos al final; se pueden ver, recortar y borrar, pero no mover ni reemplazar. No hay control de flash ni manos libres. El usuario quiere:
1. **Arrastrar** fragmentos para reordenarlos.
2. **Reemplazar** un fragmento: regrabarlo ahora, con un video de galería o con copia de otro fragmento.
3. **Flash** (linterna) on/off — **solo cámara trasera** (con frontal el botón queda deshabilitado).
4. **Gestos de mano**: ✋ palma abierta = empieza fragmento · 👌 OK = cierra el fragmento (pausa) y **parpadea el flash** · 👍 pulgar arriba = para (si graba) y apaga el modo gestos.

Orden según AGENTS.md: Flutter → iOS → Android. Verificar en dispositivo físico; evidencia en `log.md`. Correr `./init.sh` al inicio y al cierre. Registrar features nuevas en `features.json` y copia del plan en `docs/planes/2026-11-04-fragmentos-flash-gestos.md`.

---

## 1. Reordenar fragmentos (solo Flutter)
- `lib/features/segments/segment_strip.dart`: cambiar `ListView.separated` por `ReorderableListView.builder` horizontal (arrastre con pulsación larga, `proxyDecorator` con escala ligera + borde `Brand.pink`). Nuevo callback `onReorder(int from, int to)`; deshabilitado (`null`) mientras graba. Tap sigue abriendo el visor.
- `RecorderController.moveSegment(from, to)` en `lib/features/recorder/recorder_controller.dart`: ajusta índice (`to > from ? to - 1`), mueve en `_segments`, corrige `selectedIndex`, `notifyListeners()`. `SegmentBar` y `export()` ya leen `_segments` en orden → sin más cambios.

## 2. Reemplazar fragmento
### Visor (`lib/features/segments/segment_viewer.dart`)
Añadir al `sealed class SegmentDecision` (patrón existente `DeleteSegment`/`TrimSegment`):
- `RerecordSegment` · `ReplaceFromGallery` · `ReplaceWithSegment(int sourceIndex)`.
Botón "Reemplazar" en el visor abre bottom sheet con las 3 opciones (la 3ª elige miniatura de otro fragmento). `showSegmentViewer` recibe la lista de fragmentos para esa opción.

### Controlador
- **Regrabar**: `int? replaceTarget`. `startSegment` calcula límite con `recordedDuration - _segments[target].length`. En `stopSegment`, si hay target: borra archivos viejos (`_deleteSegmentFiles`) y pone el nuevo en ese índice; limpia target. `cancelReplace()`.
  UI (`recorder_screen.dart`): banner sobre la tira "Regrabando fragmento N · Cancelar"; miniatura objetivo resaltada.
- **Otro fragmento**: `replaceWithCopy(target, source)` copia `path` y `thumbnailPath` a archivos nuevos (mismo dir, nombre único) para que borrar uno no rompa el otro; conserva el recorte del origen.
- **Galería**: `replaceWithImported(index, path)` → `camera.importVideo(path)` → swap. `bool importing` para spinner + bloquear controles. Selector: `image_picker` `pickVideo` (ya es dependencia; `NSPhotoLibraryUsageDescription` ya existe). Error en español si falla.

### Nativo: `importVideo(path) -> RecordedSegment` (mismo mapa que `stopSegment`)
El merge exige mismo formato (Android concatena con `MediaMuxer` sin recodificar; iOS no usa videoComposition), así que se **transcodifica al formato de la sesión** (resolución, fps, bitrate, H.264+AAC).
- **iOS** nuevo `SegmentImporter.swift`: `AVAssetReader` (video BGRA respetando `preferredTransform`, audio PCM) → CIImage `aspectFilled(to:)` (extensión ya existe en `CameraPipeline.swift`) en buffer del pool → **reusar `SegmentWriter`** (`appendVideo`/`appendAudio`, miniatura incluida). En background queue; case `importVideo` en `BgCameraPlugin.swift`.
- **Android** nuevo `SegmentImporter.kt`: Media3 Transformer (`androidx.media3:media3-transformer` + `media3-effect`, Apache 2.0, misma `media3Version`) con `Presentation.createForWidthAndHeight(w, h, LAYOUT_SCALE_TO_FIT_WITH_CROP)` y frame rate de sesión; miniatura con el helper existente del `SegmentRecorder`. Riesgo: SPS/PPS distintos al encoder de la sesión → si `SegmentMerger.concatenate` falla con formatos distintos, fallback: cuando haya fragmentos importados, unir con Transformer `Composition`/`EditedMediaItemSequence`. Verificar en dispositivo.

## 3. Flash (linterna, solo trasera)
- Dart `packages/bg_camera/lib/bg_camera.dart`: `Future<bool> torchAvailable()`, `Future<void> setTorch(bool on)`.
- iOS `CameraPipeline.swift`: `setTorch` en `queue` con `lockForConfiguration` sobre el device de la cámara principal (`cameraInputs[position]`), solo si `position == .back && hasTorch`. `torchAvailable` igual. En dual, la principal trasera también aplica.
- Android `CameraPipeline.kt`: `camera.cameraInfo.hasFlashUnit()` / `cameraControl.enableTorch()` de la cámara principal (en dual, la del slot principal).
- Controlador: `bool torchSupported`, `bool torchOn`; se refresca tras `initialize`, `switchCamera`, `toggleDual` (la linterna se apaga al cambiar cámara → `torchOn = false`). `toggleTorch()`. `blinkTorch()`: invierte 150 ms y vuelve al estado previo (2 pulsos), no-op si `!torchSupported`.
- UI: `_ControlButton` con `Icons.flash_on/flash_off` en la fila superior; deshabilitado con frontal (tooltip "Flash solo con cámara trasera").

## 4. Gestos de mano
### Arquitectura
Nativo detecta **landmarks** (21 puntos, orden MediaPipe, normalizados 0..1 en el marco vertical ya orientado) a ~10 Hz y los envía por `EventChannel('bg_camera/hands')`. La **clasificación y antirebote van en Dart** → una sola lógica para ambas plataformas y testeable con unit tests.
- Dart plugin: `Stream<List<Offset>?> handLandmarks()`, `Future<void> setHandTracking(bool enabled)`.
- **iOS** (`CameraPipeline.swift`): nueva clase `LatestHands` análoga a `LatestMask` (cola propia, descarta si ocupada, throttle ~100 ms) con `VNDetectHumanHandPoseRequest` (`maximumHandCount = 1`) sobre el buffer de la cámara principal en `process(_:at:)`; mapea joints Vision → índices MediaPipe; invierte Y (Vision es origen abajo-izq). Solo corre si tracking activo. `FlutterEventChannel` + `FlutterStreamHandler` en `BgCameraPlugin.swift`; emitir en main thread.
- **Android**: `com.google.mediapipe:tasks-vision` (Apache 2.0) `HandLandmarker` **delegate CPU** (MediaPipe Tasks se evitó para segmentación por GPU; landmarker en CPU no tiene ese problema — verificar en emulador) con modelo `hand_landmarker.task` en `android/src/main/assets`. Nuevo `HandTracker.kt`, se llama desde `analyze()` en `analysisExecutor` (hoy sale temprano si `!segmentationEnabled` → condición pasa a `segmentationEnabled || handTracking`), con `rotationDegrees` vía `ImageProcessingOptions`. Throttle 100 ms. `EventChannel` en `BgCameraPlugin.kt`, post al main looper.

### Dart: `lib/features/gestures/`
- `hand_gesture.dart`: `enum HandGesture { openPalm, ok, thumbsUp }` + `HandGesture? classify(List<Offset> pts)` con heurísticas normalizadas por tamaño de mano (dist muñeca→MCP medio):
  - dedo extendido: punta más lejos de la muñeca que su PIP (×1.1).
  - **palma**: 4 dedos + pulgar extendidos, puntas separadas.
  - **OK**: dist(punta pulgar, punta índice) < 0.35·tamaño; medio/anular/meñique extendidos.
  - **pulgar arriba**: pulgar extendido con punta claramente arriba (menor y) de la muñeca y de todos los MCP; otros 4 doblados.
- `gesture_debouncer.dart`: dispara cuando el mismo gesto se ve ≥4 muestras seguidas (~0.4 s); luego cooldown 1.5 s y exige ver "sin gesto/otro" antes de repetir el mismo.
- Controlador: `bool gesturesEnabled`, `toggleGestures()` (llama `setHandTracking`, suscribe stream). Acciones:
  - ✋ y no graba → `startSegment()`.
  - 👌 y graba → `stopSegment()` + `blinkTorch()`.
  - 👍 → si graba `stopSegment()`; luego `gesturesEnabled = false`.
  - Último gesto reconocido expuesto (`lastGesture`) para feedback visual breve (chip con emoji 1 s).
  - Gestos funcionan también con `replaceTarget` (regrabar manos libres). Se apaga tracking en `dispose`, al ir a background y en `_reopen`.
- UI: `_PillButton` "Gestos" (icono `Icons.back_hand_outlined`, `active` cuando on) en la fila de pills; primera vez muestra hoja corta explicando los 3 gestos.

## Archivos críticos
- `lib/features/recorder/recorder_controller.dart`, `recorder_screen.dart`
- `lib/features/segments/segment_strip.dart`, `segment_viewer.dart`
- `lib/features/gestures/` (nuevo)
- `packages/bg_camera/lib/bg_camera.dart`
- iOS: `CameraPipeline.swift`, `BgCameraPlugin.swift`, nuevo `SegmentImporter.swift`
- Android: `CameraPipeline.kt`, `BgCameraPlugin.kt`, nuevos `HandTracker.kt`, `SegmentImporter.kt`, `android/build.gradle*`, asset `hand_landmarker.task`
- `features.json`, `log.md`, `docs/planes/…`

## Verificación
- `flutter analyze` + `flutter test` (vía `./init.sh`). Tests nuevos:
  - `test/recorder_controller_test.dart` (usa `FakeBgCamera`, ampliar con `importVideo`, `setTorch`, `torchAvailable`, stream de landmarks): `moveSegment` + `selectedIndex`; regrabar reemplaza en índice y borra archivo viejo; `replaceWithCopy` genera archivo distinto; flujo gestos palma→OK (blink llamado)→pulgar (tracking off).
  - `test/hand_gesture_test.dart`: fixtures de 21 puntos para cada gesto + mano neutra → null.
  - `test/gesture_debouncer_test.dart`: estabilidad, cooldown, no-repetición.
  - `test/segment_strip_test.dart`: arrastre long-press reordena (callback con from/to).
- `flutter build ios --no-codesign` y `flutter build apk --debug`.
- Dispositivo físico (iPhone y Android): grabar 3 fragmentos → arrastrar el 3º al inicio → exportar y comprobar orden; regrabar el 2º; reemplazar con video de galería (vertical y horizontal) y exportar con audio; reemplazar con copia de otro; flash on/off trasera, deshabilitado frontal; gestos ✋/👌/👍 a ~1 m con luz normal, parpadeo visible en OK con trasera. Evidencia en `log.md`; `features.json` a `en-revision`.

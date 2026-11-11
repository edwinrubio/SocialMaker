# Plan: Filtros de belleza + Modo foto con gesto temporizado + Gestos configurables

## Contexto

SocialMaker hoy solo graba video por fragmentos, con reemplazo de fondo (segmentación de persona), cámara dual y gestos de mano (✋ inicia/detiene, 👌 detiene). El usuario quiere:

1. **Filtros de belleza** (set estilo TikTok: suavizado de piel, brillo/tono, y luego ojos grandes / afinar cara) aplicados al preview Y al video grabado.
2. **Modo foto**: selector Video/Foto; en modo foto el botón toma una foto con todos los efectos (fondo, belleza, ventana dual) horneados; pantalla de vista previa con Guardar/Compartir.
3. **Foto por gesto con cuenta regresiva**: ✋ (palma, reutilizada) en modo foto dispara cuenta regresiva de 3 s y toma la foto.
4. **Gestos configurables**: sección de ajustes donde cada gesto se mapea a una acción, con valores por defecto.

Hallazgo clave de la exploración: en ambas plataformas el preview y el encoder comparten el mismo frame compuesto (iOS: `CameraPipeline.process()` → `filled()`; Android: `GlRenderer.draw()` dibuja el mismo programa a preview y recorder). Un solo punto de inserción cubre todo. No existe captura de foto ni detección de cara hoy; sí existe patrón de hand tracking reutilizable.

**Reglas del proyecto (AGENTS.md):** código/comentarios/commits en inglés; docs y planes en español; iOS primero, Android después; sin dependencias GPL; todo local; verificación de cámara en dispositivo físico con evidencia en `log.md`; `./init.sh` al abrir y cerrar sesión.

---

## Feature 1 — Filtros de belleza

### Fase A: suavizado + brillo/tono (sin detección de cara)

**API Dart** (`packages/bg_camera/lib/bg_camera.dart`): nuevo `setBeauty({double smoothing = 0, double brightness = 0})` → mapa plano por MethodChannel `'bg_camera'`, mismo patrón que `setBackground` (L221). Todo en 0 = etapa desactivada (sin costo).

**iOS** (`packages/bg_camera/ios/bg_camera/Sources/bg_camera/`):
- Nuevo `BeautyFilter.swift`: `BeautySettings { smoothing, brightness, isIdentity }` + `applied(to: CIImage) -> CIImage`.
- Suavizado v1: `CINoiseReduction` + `CIMix` (blend por intensidad). Upgrade posterior: `CIMedianFilter` + máscara de bordes (`CIEdges` invertido) para mantener ojos/pelo nítidos. Brillo: `CIGammaAdjust` (power 1.0→~0.85) + toque de `CIVibrance`.
- `CameraPipeline.swift`: propiedad `beauty` con patrón de escritura en `queue` igual que `background` (L175-179). Insertar en `filled()` justo después de `aspectFilled` (L653), antes del blend. El fondo blur recibe la imagen cruda (pre-belleza). Aplicar solo a la cámara frontal (lógica tipo `mainHasBackground` L631) — también en ventana PiP dual.
- `BgCameraPlugin.swift`: `case "setBeauty"` junto a `"setBackground"` (L109).
- Simulador funciona (el feed pasa por `process()`).

**Android** (`packages/bg_camera/android/.../bg_camera/`):
- `Programs.kt`: shader de belleza GLSL ES 2.0 — bilateral aproximado de un pase, 9-13 taps 3x3 con pesos por distancia de color (edge-preserving), `mix(center, smoothed, uSmoothing)`, tono `pow(color, 1.0 - 0.15*uBrightness)`. mediump.
- `GlRenderer.kt`: pre-pass en `draw()` (L280) — renderizar la cámara OES erguida y aspect-filled a un `RenderTarget` FBO (patrón de `renderBlurredCamera()` L388), una vez por frame, compartido por preview y recorder. Luego los programas downstream muestrean `sampler2D` con matriz `FLIP_Y` (patrón ya probado por blur).
- `Programs.kt`: variantes `*Tex` (passthrough/compositeImage/compositeVideo/pip) parametrizando el sampler de cámara como ya se parametriza el de fondo (L107-115). `selectProgram`/`draw()` eligen variante cuando belleza activa.
- `setBeauty` encadenado: `BgCameraPlugin.kt` → `CameraPipeline.setBeauty` → `GlRenderer.setBeauty` (post al hilo GL, como `setBackground` L188). Fondo blur sigue muestreando la textura OES cruda.

**App Flutter**:
- `RecorderController` (`lib/features/recorder/recorder_controller.dart`): campos `beautySmoothing`/`beautyBrightness`, setters con gate de paso 0.02 copiando `setBlurStrength` (L422), persistencia en `SettingsStore` al `done`, re-aplicar en `initialize()` (tras L176; cubre reinicios por modo dual).
- `filters_sheet.dart`: activar el switch de categorías del `ChoiceChip` row (L105, hoy no-op), agregar chip "Belleza" con dos sliders (patrón del slider de blur L147-170) + reset.
- l10n: claves nuevas en `app_en.arb`, `app_es.arb`, `app_pt.arb` (paridad forzada por `test/l10n_test.dart`).

**Tests**: extender `FakeBgCamera` con `setBeauty`; tests en `recorder_controller_test.dart` (gate de paso, persistencia, re-apply en initialize); widget test del sheet.

**Riesgo perf**: peor caso dual + segmentación + blur + belleza, sobre todo Android. Mitigación: pre-pass de un solo pase, posible media resolución, skip total cuando identidad, medir con `drawNanos` existente (GlRenderer L272).

### Fase B (posterior, esquema): ojos grandes + afinar cara

- Detección de cara nueva: iOS `FaceTracker` clonando `HandTracker` (CameraPipeline.swift L824) con `VNDetectFaceLandmarksRequest` (cola propia, latest-result); Android `FaceTracker.kt` con MediaPipe `FaceLandmarker` (dep `tasks-vision:0.10.35` ya presente; agregar asset `face_landmarker.task`, Apache-2.0).
- Warp iOS v1: `CIBumpDistortion` (ojos) + bump negativo en mejillas; upgrade: `CIWarpKernel` Metal. Android: warps inverse-mapped en el fragment shader (magnificación radial en ojos, desplazamiento con falloff en mejillas), mismo pase que el suavizado.
- `setBeauty` extendido con `eyeScale`/`faceSlim`; degradación suave sin cara detectada; correr landmarks solo con intensidad > 0, ~15 Hz.
- Riesgo: mapeo de coordenadas (mirror/rotación/aspect-fill) — funciones puras testeables por plataforma.

---

## Feature 2 — Modo foto + gesto con cuenta regresiva + gestos configurables

La foto es el **frame compuesto** (fondo, blur, ventana PiP, belleza futura — todo horneado), no el sensor crudo. No entra en `_segments` ni en el presupuesto de 10 min.

### Captura nativa `takePhoto()`

**iOS** (`CameraPipeline.swift`): `latestBuffer` ya está a resolución completa del pipeline (hasta 4K), erguido y con mirror correcto. Nuevo `takePhoto(completion:)` despachado en `queue` (serializado con `process`, sin carrera): toma `latestBuffer`, `ciContext.writeJPEGRepresentation` calidad 0.9 a `tmp/photo_<UUID>.jpg`. Error `noFrame` si aún no hay frame. Caso `"takePhoto"` en `BgCameraPlugin.swift` devolviendo `{path}` o `FlutterError("photo_failed")`.

**Android** (`GlRenderer.kt`): el preview está capado a 1080p, así que render **offscreen a resolución completa** (`width × height` del pipeline): `takePhoto(callback)` en hilo GL — guard `hasFrame`; `RenderTarget(width, height)`; refactor del cuerpo de `draw()` a helper privado `drawScene(w, h)` compartido por recorder y foto (evita duplicación); `glReadPixels` + flip vertical (origen GL abajo-izquierda); `Bitmap.compress(JPEG, 90)` a `filesDir/recordings/photo_<UUID>.jpg` con compresión/I-O fuera del hilo GL (como el finish de `stopRecording` L240). Cadena: `BgCameraPlugin.kt` → `CameraPipeline.takePhoto` → renderer.

**Dart** (`bg_camera.dart`): `Future<String> takePhoto()` → `{path}`.

### Controller (`recorder_controller.dart`)

- `enum CaptureMode { video, photo }`; estado: `captureMode`, `takingPhoto`, `lastPhotoPath`, `countdownSeconds` (null = sin cuenta), `_countdownTimer`; clave persistida `capture-mode`, restaurada en `initialize()`. Nuevo `RecorderError.photoFailed`.
- `setCaptureMode`: no-op mientras `isRecording`/`importing`/`switchingDual`/`takingPhoto`; cancela cuenta regresiva; persiste.
- `takePhoto()`: guard `canTakePhoto` (preview listo, no grabando, no en vuelo, modo foto); setea `lastPhotoPath`; la pantalla escucha y abre la vista previa.
- `startPhotoCountdown({seconds: 3})` / `cancelPhotoCountdown()`: `Timer.periodic` 1 s; re-chequear `canTakePhoto` al disparar; cancelar en `setCaptureMode`, `_reopen()`, `dispose()` y lifecycle (recorder_screen.dart L41-46).

### Gestos configurables

- Nuevo `lib/features/gestures/gesture_action.dart`: `enum GestureAction { capture, stop, none }` — **acciones independientes del modo, despacho consciente del modo** (evita matriz gesto×modo confusa): `capture` = inicia/detiene clip en video, cuenta regresiva de foto en modo foto; `stop` = detiene clip o cancela cuenta. Defaults = comportamiento actual: ✋→capture, 👌→stop.
- Controller: `Map<HandGesture, GestureAction> gestureActions`, persistido con codificación `name:name,…` (precedente `pipOriginKey` L163-166), parseo tolerante con fallback a defaults, restaurado en `initialize()`.
- `handleGesture` (L527) reescrito: despacha por el mapa → `_actStop()` (cancela cuenta si corre, si no detiene grabación) / `_actCapture()` (modo foto: inicia cuenta si no hay una; modo video: start/stop). Feedback emoji + `blinkTorch` solo si actuó.
- **UI de ajustes**: sección "Gestos" dentro del settings sheet existente (`lib/features/settings/settings_sheet.dart`), fila por gesto con emoji + `SegmentedButton<GestureAction>` con labels localizados; callbacks hacia el controller (no por valor de retorno). Actualizar `_GesturesHelp` (recorder_screen.dart L558) para describir acciones configuradas.

### UI (`recorder_screen.dart` + nuevos)

- **Selector de modo** estilo TikTok: tabs texto "Video"/"Foto" centrados entre fila del botón y fila de pills (tras L359); deshabilitado durante grabación/importación/dual/cuenta/foto en vuelo.
- **Botón**: widget hermano `ShutterButton` (NO reconfigurar `RecordButton` — su lógica hold/latch/zoom es de video); tap único, disabled en vuelo; tap durante cuenta = cancelar. Swap en recorder_screen.dart:340 según modo.
- En modo foto ocultar: `SegmentBar`, strip de fragmentos, `_Timer`, borrar-último, botón check (con `Visibility(maintainSize:)` para que el shutter quede centrado). Mantener: torch, cambiar cámara, pills.
- **Overlay de cuenta regresiva**: en el lugar del emoji (L263) — número grande (fontSize 120) con `Key('countdown')`, `GestureDetector` pantalla completa que cancela al tap, hint "toca para cancelar", `AnimatedSwitcher` por dígito, `blinkTorch()` opcional por tick.
- **Nueva `lib/features/photo/photo_preview_screen.dart`**: Image.file sobre negro; Guardar (`Gal.putImage` — dep `gal` presente, permisos iOS ya localizados); Compartir con `SharePlus` + `XFile(mimeType: 'image/jpeg')` (NO extender `shareToApp` en v1, asume video); descartar borra el tmp si no se guardó/compartió (importante en Android, `filesDir` no se limpia solo).

### Casos borde

✋ con cuenta ya corriendo → ignorado (guard + cooldown 1.5 s del debouncer). 👌/tap durante cuenta → cancela. App a background durante cuenta → cancela (lifecycle). Cambio de modo/dual/resolución → cancela (guard en `toggleDual` también). Foto en dual → funciona por construcción (PiP ya compuesto). Foto antes del primer frame → error `noFrame` → banner. Doble tap shutter → guard `takingPhoto`.

### l10n

Claves nuevas ×3 idiomas: `modeVideo`, `modePhoto`, `takePhoto`, `countdownCancelHint`, `photoSaved`, `photoSaveFailed`, `photoShare`, `photoSave`, `photoDiscard`, `errorPhoto`, `gestureActions`, `gestureActionCapture`, `gestureActionStop`, `gestureActionNone`.

### Tests

- `recorder_controller_test.dart` (+`FakeBgCamera.takePhoto`): persistencia de modo, bloqueo durante grabación, cuenta con `fakeAsync` (tick/dispara/cancelaciones), dispatch de gestos por mapeo y modo, round-trip de persistencia del mapa, string corrupto → defaults.
- Nuevo `shutter_button_test.dart`; `recorder_screen_test.dart` (UI oculta en modo foto, countdown visible, lifecycle cancela); nuevo `photo_preview_screen_test.dart` (guardar/compartir/descartar borra archivo); `l10n_test.dart`; `integration_test/recorder_flow_test.dart` (cambiar a foto → shutter → preview).

---

## Orden de implementación

1. **Modo foto (iOS → Flutter UI → Android)** — valor inmediato, sin dependencia de belleza.
2. **Gesto foto + cuenta regresiva + gestos configurables** — sobre modo foto.
3. **Belleza Fase A (Dart API → iOS → UI/controller → Android)**.
4. **Belleza Fase B** — milestone aparte.

Cada feature: plan en `docs/planes/YYYY-MM-DD-<slug-es>.md`, entrada en `features.json` (ids sugeridos: `modo-foto`, `foto-con-gesto`, `gestos-configurables`, `filtros-belleza`; ojo: `fondo-foto` ya existe y es otra cosa), evidencia en `log.md`.

## Archivos críticos

- `packages/bg_camera/ios/bg_camera/Sources/bg_camera/CameraPipeline.swift`, `BgCameraPlugin.swift`, nuevo `BeautyFilter.swift`
- `packages/bg_camera/android/src/main/kotlin/com/edwinrubio/bg_camera/GlRenderer.kt`, `Programs.kt`, `CameraPipeline.kt`, `BgCameraPlugin.kt`
- `packages/bg_camera/lib/bg_camera.dart`
- `lib/features/recorder/recorder_controller.dart`, `recorder_screen.dart`, `record_button.dart`
- `lib/features/filters/filters_sheet.dart`, `lib/features/gestures/hand_gesture.dart`, `lib/features/settings/`
- `lib/l10n/app_{en,es,pt}.arb`

## Verificación

- `./init.sh` al inicio y fin de sesión; `flutter analyze` + `flutter test` en cada paso.
- Cámara: dispositivo físico (iOS primero). Matriz: fondo none/imagen/video/blur × modo single/dual × video/foto; belleza visible en preview y en video exportado/foto guardada; gestos: ✋ en modo foto → cuenta 3 s → foto; 👌 cancela; mapeo configurado respeta ajustes tras reiniciar app.
- Perf: fps con instrumentación existente (`drawNanos`/`logFrameRate` Android; Instruments iOS) en el peor caso.
- Evidencia en `log.md`.

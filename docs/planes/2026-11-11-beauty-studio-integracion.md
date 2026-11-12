# Integración de beauty_studio: editor de belleza para fotos

Fecha: 2026-11-11 · Estado: fase 1 implementada, pendiente verificación física

## Qué

El motor de filtros que el usuario desarrolló en `PruebasConcepto/rea/tiktok/beauty_studio` (shaders Flutter + landmarks MediaPipe 478 + maquillaje por mesh + reshape warp + modelo ONNX de granos) integrado en SocialMaker como **editor de fotos**: tira → vista previa → botón Belleza → sliders por pestañas (Retoque / Rostro / Rasgos / Maquillaje / Looks) → guardar reemplaza la foto y su miniatura.

El video en vivo conserva los filtros nativos actuales (Suave/Brillo); la **fase 2** (piel en vivo con landmarks nativos) queda como hito aparte, boceto en el plan.

## Decisiones

- **Motor como paquete local `packages/beauty_engine`**, copiado con el layout upstream para poder sincronizar después. Shaders con prefijo de paquete; etiquetas del catálogo movidas a l10n de la app; 35 tests upstream portados.
- **Landmarker nativo en `bg_camera`** (canal `beauty_studio/face_landmarker` intacto → `parseFaces` del motor sin cambios). Android: tasks-vision 0.10.35 ya presente + `face_landmarker.task` en assets del plugin. iOS: pod `MediaPipeTasksVision ~>1.0` + resource bundle.
- **iOS mínimo 15 → 16 y vuelta a CocoaPods (frameworks estáticos)** — aprobado por el usuario: flutter_onnxruntime exige iOS 16 y MediaPipe solo existe como pod; onnxruntime trae binarios estáticos → `use_frameworks! :linkage => :static`.
- **Guardar = sobrescribir in situ** (JPEG q92 atómico sobre el mismo path + regenerar `_thumb.jpg` en nativo vía `updatePhoto`): identidad de `CapturedPhoto`, tira, restore y borrado quedan intactos. iOS `writeAtomically` ahora usa `rename(2)` (antes había un instante sin archivo).
- **Resolución de guardado ≤2160** lado largo (4K ≈ 250MB de texturas vivas en el chain vs ≈85MB a 2160). EXIF se pierde al re-encodar.
- **⚠️ Licencia**: `blemish.onnx` entrenado con FFHQ (**CC BY-NC-SA, solo no comercial** — README de beauty_studio:18). El usuario aceptó incluirlo igual (2026-11-11). Documentado en `packages/beauty_engine/README.md`; la etapa neural es opcional (quitar el `FaceGanStage` y el asset = fuera), y puede reentrenarse con datos propios (`train_blemish.py` upstream).

## Tamaño

+3.7MB `face_landmarker.task`, +11MB `blemish.onnx`, +onnxruntime (~45MB en el .app iOS; AAR por abi en Android).

## Verificación

- Por commit: analyze + tests (raíz, bg_camera, beauty_engine); el cambio de build system se verificó con grabación física antes de tocar belleza.
- Final iPhone: foto → Belleza → sliders de cada pestaña + looks + granos IA → long-press comparación → guardar → tira/preview muestran la editada → compartir/galería → relanzar → persiste.

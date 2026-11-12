# Teleprompter

Fecha: 2026-11-11 · Estado: implementado, pendiente verificación en dispositivo

## Qué

Leer guiones mientras se graba video: panel semi-transparente en el tercio superior (cerca de la cámara frontal) con el texto en grande que sube solo.

Decisiones del usuario:
- Biblioteca de guiones con nombre (persisten en `scripts.json` bajo Application Support) + **pegado rápido**: guion temporal sin nombre, marcado como temporal (reloj de arena + "no se guarda"); se pierde al cerrar la app y está bien.
- Auto-scroll con velocidad ajustable (10–120 px/s) y tamaño de letra (14–36); **arrastre manual** suspende el scroll y retoma ~1s después de soltar.
- El scroll **arranca al iniciar grabación** y pausa al detenerla; botón play/pausa manual (sirve para ensayar sin grabar).
- **Solo modo video**; habilitado/velocidad/letra/guion seleccionado persisten (SettingsStore).

## Cómo

- `lib/features/teleprompter/script.dart`: modelo `Script` + codec JSON tolerante (basura → lista vacía).
- `recorder_controller.dart`: estado + 4 claves (`teleprompter-enabled/-speed/-font-size/-script-id`), `scriptsDirProvider` inyectable, restore en `initialize()` (fallo no bloquea cámara; JSON corrupto se aparta a `.bak` para no sobreescribirlo), `saveScript`/`deleteScript` (archivo primero, selección después)/`selectScript`/`setQuickScript`, `startSegment → playing=true`, `_finishRecordingState → false`, cambio de modo → false.
- `teleprompter_overlay.dart`: ScrollController + Ticker (`jumpTo(offset + speed·dt)` acotado); drag detectado vía `NotificationListener`; reinicio al top al cambiar de guion (por id; editar el guion activo conserva posición); controles play/pausa, reiniciar, sliders, abrir picker.
- `teleprompter_sheet.dart`: picker (switch, pegado rápido, lista con editar/borrar+confirm, nuevo) y editor (nombre oculto en modo rápido); seleccionar/guardar también habilita el teleprompter.
- Entradas: fila en el hub de configuración (solo video) y botón dentro del panel. Gestos suspendidos mientras los sheets están abiertos.
- Stack: panel sobre la preview, PiP por encima (sigue arrastrable), catcher de countdown intacto (solo foto).
- l10n: 17 claves nuevas ×3 ARB.

## Verificación

`flutter analyze` limpio; `flutter test` 159/159. Pendiente iPhone: scroll al grabar, arrastre+retoma, persistencia tras relanzar, rápido se descarta, modo foto sin panel.

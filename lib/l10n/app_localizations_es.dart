// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get cancel => 'Cancelar';

  @override
  String get close => 'Cerrar';

  @override
  String get retry => 'Reintentar';

  @override
  String get gotIt => 'Entendido';

  @override
  String get done => 'Listo';

  @override
  String get settings => 'Configuración';

  @override
  String get filters => 'Filtros';

  @override
  String segmentLabel(int number) {
    return 'Fragmento $number';
  }

  @override
  String segmentReplacing(String label) {
    return '$label, se reemplaza';
  }

  @override
  String get deleteAllTitle => '¿Borrar todos los fragmentos?';

  @override
  String deleteAllBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Se borrarán los $count fragmentos grabados. No se puede deshacer.',
      one: 'Se borrará el fragmento grabado. No se puede deshacer.',
    );
    return '$_temp0';
  }

  @override
  String get deleteAll => 'Borrar todo';

  @override
  String get deleteAllTooltip => 'Borrar todos los fragmentos';

  @override
  String get deleteLastSegment => 'Borrar último fragmento';

  @override
  String deleteSegment(int number) {
    return 'Borrar fragmento $number';
  }

  @override
  String get torchUnavailable => 'Flash solo con la cámara trasera';

  @override
  String get torchTurnOff => 'Quitar flash';

  @override
  String get torchTurnOn => 'Flash al grabar';

  @override
  String get preparingVideo => 'Preparando el video…';

  @override
  String recordToReplace(int number) {
    return 'Graba para reemplazar el fragmento $number';
  }

  @override
  String get finishTooltip => 'Listo: unir fragmentos';

  @override
  String get swapCameras => 'Intercambiar cámaras';

  @override
  String get switchCamera => 'Cambiar cámara';

  @override
  String get dualCameras => '2 cámaras';

  @override
  String get dualCamerasTooltip => 'Grabar con las dos cámaras';

  @override
  String get gestures => 'Gestos';

  @override
  String get gesturesTurnOn => 'Grabar con gestos de la mano';

  @override
  String get gesturesHelpTitle => 'Graba con gestos';

  @override
  String get gesturesHelpBody =>
      'Muestra la mano a la cámara y sostén el gesto un momento. Con la cámara trasera, el flash parpadea para confirmar.';

  @override
  String get errorPermissions =>
      'Se necesita acceso a la cámara y al micrófono.';

  @override
  String get errorBeautyNoFace =>
      'No se detectó rostro en la foto; no se aplicaron los efectos de belleza.';

  @override
  String get errorBeautyFailed =>
      'No se pudieron aplicar los efectos de belleza; la foto quedó como se tomó.';

  @override
  String get errorBeautyVideo =>
      'No se pudieron aplicar los efectos de belleza al video; quedó como se grabó.';

  @override
  String get errorCameraOpen => 'No se pudo abrir la cámara o el micrófono.';

  @override
  String get errorStart => 'No se pudo iniciar la grabación. Intenta de nuevo.';

  @override
  String get errorStop => 'No se grabó nada. Graba un poco más.';

  @override
  String get errorImportTooLong =>
      'El video es más largo que el tiempo que queda.';

  @override
  String get errorImport => 'No se pudo usar ese video.';

  @override
  String get errorBackground => 'No se pudo aplicar el fondo.';

  @override
  String get errorDualUnsupported =>
      'Este teléfono no permite usar las dos cámaras a la vez.';

  @override
  String errorDualResolution(String resolution) {
    return 'Este teléfono no permite grabar en $resolution con las dos cámaras. Baja la resolución en Configuración.';
  }

  @override
  String get errorDualFailed => 'No se pudieron usar las dos cámaras a la vez.';

  @override
  String replaceSegmentTitle(int number) {
    return 'Reemplazar fragmento $number';
  }

  @override
  String get rerecord => 'Grabarlo de nuevo';

  @override
  String get rerecordHint => 'Tu próxima grabación ocupa su lugar';

  @override
  String get fromGallery => 'Video de la galería';

  @override
  String get useOtherSegment => 'Usar otro fragmento';

  @override
  String get trimHint =>
      'Arrastra los extremos para quitar el inicio o el final.';

  @override
  String trimStart(String time) {
    return 'Inicio $time';
  }

  @override
  String trimKeeps(String duration) {
    return 'Queda $duration';
  }

  @override
  String trimEnd(String time) {
    return 'Fin $time';
  }

  @override
  String get useWholeSegment => 'Usar el fragmento completo';

  @override
  String trimSegmentTitle(int number) {
    return 'Recortar fragmento $number';
  }

  @override
  String segmentTitle(int number, String duration) {
    return 'Fragmento $number · $duration';
  }

  @override
  String get replace => 'Reemplazar';

  @override
  String get trim => 'Recortar';

  @override
  String get delete => 'Borrar';

  @override
  String get apply => 'Aplicar';

  @override
  String get keep => 'Conservar';

  @override
  String get recordingValue => 'Grabando';

  @override
  String get recordButtonHint =>
      'Toca para grabar o mantén presionado; desliza hacia arriba para hacer zoom';

  @override
  String get pipLabel =>
      'Segunda cámara: toca para intercambiar, arrástrala para moverla';

  @override
  String get yourVideo => 'Tu video';

  @override
  String get newVideo => 'Nuevo video';

  @override
  String get save => 'Guardar';

  @override
  String get saved => 'Guardado';

  @override
  String get speedLabel => 'Velocidad';

  @override
  String get reactionPill => 'Reaccionar';

  @override
  String get reactionTooltip =>
      'Reacciona a un video de tu galería: se reproduce de fondo y tu cámara queda en la ventanita';

  @override
  String get reactionNotice => 'Reaccionando a video';

  @override
  String get joiningSegments => 'Uniendo fragmentos…';

  @override
  String get errorExport => 'No se pudo exportar el video.';

  @override
  String get noSpeech => 'No se detectó voz en el video.';

  @override
  String get errorCaptions => 'No se pudieron generar los subtítulos.';

  @override
  String get errorGeneric => 'Algo falló. Intenta de nuevo.';

  @override
  String get errorSave => 'No se pudo guardar el video.';

  @override
  String savedToPhotos(String app) {
    return 'Video guardado en Fotos: en $app elige el más reciente de tu galería.';
  }

  @override
  String appNotInstalled(String app) {
    return '$app no está instalada; elige dónde compartir.';
  }

  @override
  String get generatingCaptions => 'Generando subtítulos…';

  @override
  String get generateCaptions => 'Generar subtítulos con IA';

  @override
  String get captionsInVideo => 'Subtítulos en el video';

  @override
  String get captionsOnHint => 'Se verán en el video que guardes o compartas.';

  @override
  String get captionsOffHint => 'El video se guardará sin subtítulos.';

  @override
  String get editText => 'Editar texto';

  @override
  String get shareOn => 'Compartir en';

  @override
  String get more => 'Más';

  @override
  String get changeSettingsTitle => '¿Cambiar la configuración?';

  @override
  String changeSettingsBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Todos los fragmentos de un video deben tener la misma resolución y los mismos fps. Se borrarán $count fragmentos.',
      one: 'Todos los fragmentos de un video deben tener la misma resolución y los mismos fps. Se borrará 1 fragmento.',
    );
    return '$_temp0';
  }

  @override
  String get change => 'Cambiar';

  @override
  String get videoResolution => 'Resolución del video';

  @override
  String get no4kEffects => 'Este teléfono no puede grabar en 4K con efectos.';

  @override
  String get no4kDual => 'Este teléfono no graba en 4K con las dos cámaras.';

  @override
  String get resolutionHint =>
      'Más resolución = más calidad y archivos más grandes.';

  @override
  String get beautyCapHint =>
      'Con belleza o maquillaje activos se graba en 1080p · 30 fps; tu elección vuelve al quitarlos.';

  @override
  String get beautyCappedNotice => 'Belleza activa: grabando en 1080p · 30 fps';

  @override
  String get beautyCapRestoredNotice =>
      'Belleza desactivada: de vuelta a tu calidad configurada';

  @override
  String get frameRateTitle => 'Fotogramas por segundo';

  @override
  String get frameRateHint =>
      '24 fps: aspecto de cine · 30 fps: estándar · 60 fps: movimiento más fluido.';

  @override
  String no60fps(String resolution) {
    return 'Este teléfono no graba a 60 fps en $resolution.';
  }

  @override
  String get backgrounds => 'Fondos';

  @override
  String get filtersHint =>
      'Quita o desenfoca el fondo detrás de ti, o cámbialo por una foto o un video.';

  @override
  String get backgroundNone => 'Ninguno';

  @override
  String get backgroundPhoto => 'Foto';

  @override
  String get backgroundVideo => 'Video';

  @override
  String get backgroundBlur => 'Desenfocar';

  @override
  String blurAmount(int percent) {
    return 'Desenfoque $percent %';
  }

  @override
  String get beauty => 'Belleza';

  @override
  String get beautyHint => 'Suaviza tu piel e ilumina tu rostro.';

  @override
  String get beautySmoothing => 'Suavizar';

  @override
  String get beautyBrightness => 'Iluminar';

  @override
  String get beautyReset => 'Restablecer';

  @override
  String get beautyLookHint => 'Se aplica a cada foto justo al tomarla.';

  @override
  String get beautyAppearance => 'Apariencia';

  @override
  String get beautyOff => 'Desactivado';

  @override
  String beautyAmount(String filter, int percent) {
    return '$filter $percent %';
  }

  @override
  String get editCaptions => 'Editar subtítulos';

  @override
  String get noCaptionsLeft => 'No quedan subtítulos.';

  @override
  String get removePhrase => 'Quitar esta frase';

  @override
  String get modeVideo => 'Video';

  @override
  String get modePhoto => 'Foto';

  @override
  String get takePhoto => 'Tomar foto';

  @override
  String get countdownCancelHint => 'Toca para cancelar';

  @override
  String get photoSaved => 'Guardada en Fotos';

  @override
  String get photoSaveFailed => 'No se pudo guardar la foto.';

  @override
  String get photoShare => 'Compartir';

  @override
  String get photoSave => 'Guardar';

  @override
  String get photoDelete => 'Borrar';

  @override
  String photoLabel(int number) {
    return 'Foto $number';
  }

  @override
  String get deleteAllPhotosTitle => '¿Borrar todas las fotos?';

  @override
  String deleteAllPhotosBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Se borrarán las $count fotos. Las fotos ya guardadas en tu galería se quedan ahí.',
      one: 'Se borrará la foto. Las fotos ya guardadas en tu galería se quedan ahí.',
    );
    return '$_temp0';
  }

  @override
  String get deleteAllPhotosTooltip => 'Borrar todas las fotos';

  @override
  String get saveAllPhotosTooltip => 'Guardar todas las fotos';

  @override
  String photosSavedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fotos guardadas',
      one: '1 foto guardada',
    );
    return '$_temp0';
  }

  @override
  String photosSaveFailedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fotos no se pudieron guardar',
      one: '1 foto no se pudo guardar',
    );
    return '$_temp0';
  }

  @override
  String deletePhotoLabel(int number) {
    return 'Borrar foto $number';
  }

  @override
  String deleteSegmentLabel(int number) {
    return 'Borrar fragmento $number';
  }

  @override
  String get errorPhoto => 'No se pudo tomar la foto. Inténtalo de nuevo.';

  @override
  String get gestureActionsHint =>
      'Elige una seña para cada acción; cada seña hace una sola cosa. La misma seña graba y detiene.';

  @override
  String get tourSkip => 'Saltar';

  @override
  String tourStepOf(int current, int total) {
    return '$current de $total';
  }

  @override
  String get tourRecordTitle => 'Graba tu primer fragmento';

  @override
  String get tourRecordBody =>
      'Toca el botón para empezar a grabar y tócalo otra vez para parar. También puedes mantenerlo presionado.';

  @override
  String get tourDeleteTitle => 'Borra lo que no te guste';

  @override
  String get tourDeleteBody =>
      'Cada fragmento aparece aquí. Toca la ✕ de la miniatura para borrar el de prueba.';

  @override
  String get tourPhotoModeTitle => 'También toma fotos';

  @override
  String get tourPhotoModeBody => 'Toca Foto para cambiar de modo.';

  @override
  String get tourShutterTitle => 'Toma una foto';

  @override
  String get tourShutterBody =>
      'Toca el disparador. Las fotos van a su propia tira, con ✕ para borrar y un botón para guardarlas todas.';

  @override
  String get tourToolsTitle => 'Tus herramientas';

  @override
  String get tourToolsBody =>
      'Aquí viven los filtros y belleza, el teleprompter, las 2 cámaras a la vez y reaccionar a un video.';

  @override
  String get tourSettingsTitle => 'Todo listo';

  @override
  String get tourSettingsBody =>
      'En Configuración ajustas calidad, FPS y los gestos de mano (✋ ✌️ 👍 y más) para controlar la cámara sin tocarla. Al terminar, ✓ une tus fragmentos.';

  @override
  String get crashNoticeTitle => 'Algo falló la última vez';

  @override
  String get crashNoticeBody =>
      'La app registró un error en la sesión anterior. Comparte el informe de diagnóstico para que se pueda arreglar; no sale nada del teléfono sin que elijas a dónde.';

  @override
  String get crashNoticeShare => 'Compartir informe';

  @override
  String get crashNoticeLater => 'Ahora no';

  @override
  String get gestureActionCapture => 'Capturar / Detener';

  @override
  String get gestureActionSwitchCamera => 'Cambiar cámara';

  @override
  String get gestureNoSign => 'Ninguno';

  @override
  String get gestureActionNone => 'Nada';

  @override
  String get gestureDoesCapture =>
      'Graba o detiene el fragmento; en modo foto inicia o cancela la cuenta regresiva';

  @override
  String get gestureDoesSwitchCamera => 'Cambia de cámara';

  @override
  String get gestureDoesNone => 'No hace nada (cámbialo en Configuración)';

  @override
  String get teleprompter => 'Teleprompter';

  @override
  String get teleprompterHint =>
      'Lee un guion en pantalla mientras grabas video.';

  @override
  String get teleprompterEnable => 'Mostrar teleprompter';

  @override
  String get teleprompterScripts => 'Guiones';

  @override
  String get teleprompterNewScript => 'Nuevo guion';

  @override
  String get teleprompterQuickPaste => 'Pegar rápido';

  @override
  String get teleprompterQuickHint => 'Temporal — se borra al cerrar la app';

  @override
  String get teleprompterClearText => 'Borrar todo el texto';

  @override
  String get teleprompterScriptName => 'Nombre';

  @override
  String get teleprompterScriptText => 'Guion';

  @override
  String get teleprompterSave => 'Guardar';

  @override
  String teleprompterDeleteConfirm(String name) {
    return '¿Borrar «$name»?';
  }

  @override
  String get teleprompterSpeed => 'Velocidad';

  @override
  String get teleprompterFontSize => 'Tamaño de letra';

  @override
  String get teleprompterPlay => 'Reproducir';

  @override
  String get teleprompterPause => 'Pausar';

  @override
  String get teleprompterRestart => 'Volver al inicio';

  @override
  String get teleprompterNoScript =>
      'Aún no hay guion elegido. Pega uno o crea uno nuevo.';

  @override
  String get teleprompterVoiceFollow => 'Seguir mi voz';

  @override
  String get beautyEdit => 'Belleza';

  @override
  String get beautyTabRetouch => 'Retoque';

  @override
  String get beautyTabFace => 'Rostro';

  @override
  String get beautyTabFeatures => 'Rasgos';

  @override
  String get beautyTabMakeup => 'Maquillaje';

  @override
  String get beautyTabLooks => 'Looks';

  @override
  String get beautySmooth => 'Suavizar';

  @override
  String get beautyBlemishesAi => 'Granos (IA)';

  @override
  String get beautyClarity => 'Claridad';

  @override
  String get beautyBrightEyes => 'Ojos brillantes';

  @override
  String get beautyDarkCircles => 'Ojeras';

  @override
  String get beautySmileLines => 'Surcos';

  @override
  String get beautyTeeth => 'Dientes';

  @override
  String get beautyFaceSlim => 'Delgado';

  @override
  String get beautySmallFace => 'Cara pequeña';

  @override
  String get beautyVShape => 'Forma V';

  @override
  String get beautyFaceWidth => 'Ancho';

  @override
  String get beautyCheekbones => 'Pómulos';

  @override
  String get beautyJaw => 'Mandíbula';

  @override
  String get beautyChin => 'Barbilla';

  @override
  String get beautyShorten => 'Acortar';

  @override
  String get beautyForehead => 'Frente';

  @override
  String get beautyUpperThird => 'Tercio superior';

  @override
  String get beautyMiddleThird => 'Tercio medio';

  @override
  String get beautyLowerThird => 'Tercio inferior';

  @override
  String get beautyEyeSize => 'Ojos: tamaño';

  @override
  String get beautyEyeDistance => 'Ojos: distancia';

  @override
  String get beautyEyeHeight => 'Ojos: altura';

  @override
  String get beautyEyeSlant => 'Ojos: inclinación';

  @override
  String get beautyEyeInnerCorner => 'Ojos: lagrimal';

  @override
  String get beautyNoseWidth => 'Nariz: ancho';

  @override
  String get beautyNoseBridge => 'Nariz: puente';

  @override
  String get beautyNoseLength => 'Nariz: largo';

  @override
  String get beautyNoseRoot => 'Nariz: raíz';

  @override
  String get beautyNoseTip => 'Nariz: punta';

  @override
  String get beautyMouthSize => 'Boca: tamaño';

  @override
  String get beautyMouthWidth => 'Boca: ancho';

  @override
  String get beautyMouthHeight => 'Boca: altura';

  @override
  String get beautySmile => 'Sonrisa';

  @override
  String get beautyLips => 'Labios';

  @override
  String get beautyMouthLopsided => 'Boca torcida';

  @override
  String get beautyBrowHeight => 'Cejas: altura';

  @override
  String get beautyBrowDistance => 'Cejas: distancia';

  @override
  String get beautyBrowTilt => 'Cejas: inclinación';

  @override
  String get beautyBrowArch => 'Cejas: arco';

  @override
  String get beautyMkLips => 'Labial';

  @override
  String get beautyMkBlush => 'Colorete';

  @override
  String get beautyMkEyeshadow => 'Sombra';

  @override
  String get beautyMkEyeliner => 'Delineado';

  @override
  String get beautyMkBrows => 'Cejas';

  @override
  String get beautyMkContour => 'Contorno';

  @override
  String get beautyMkHighlight => 'Iluminador';

  @override
  String get beautyPresetNatural => 'Natural';

  @override
  String get beautyPresetSoftGlam => 'Soft Glam';

  @override
  String get beautyPresetGentleman => 'Caballero';

  @override
  String get beautyPresetFoxyEyes => 'Ojos de zorro';

  @override
  String get beautyAllFaces => 'Todas';

  @override
  String beautyFaceN(int number) {
    return 'Cara $number';
  }

  @override
  String get beautyDetecting => 'Detectando caras…';

  @override
  String get beautyNoFaces => 'No se detectaron caras: solo aplica Claridad.';

  @override
  String get beautySaving => 'Guardando…';

  @override
  String get beautyCompareHint =>
      'Mantén presionada la foto para ver la original';

  @override
  String get beautySaveFailed => 'No se pudo guardar la foto editada.';

  @override
  String get beautyAiUnavailable =>
      'El retoque con IA no está disponible en este dispositivo.';

  @override
  String get beautyDiscardTitle => '¿Descartar los cambios?';

  @override
  String get beautyDiscard => 'Descartar';

  @override
  String get beautyPersistTitle => 'Mantener belleza entre sesiones';

  @override
  String get beautyPersistHint =>
      'Apagado: los filtros y el maquillaje empiezan limpios en cada inicio.';

  @override
  String get teleprompterScreenMode => 'Modo pantalla';

  @override
  String get teleprompterInvertColors => 'Invertir colores';

  @override
  String get teleprompterHide => 'Ocultar teleprompter';

  @override
  String get diagnosticsTitle => 'Informe de diagnóstico';

  @override
  String get diagnosticsHint =>
      'Comparte el registro de errores de la app para ayudar a corregir problemas.';

  @override
  String get diagnosticsEmpty => 'Sin errores registrados.';

  @override
  String get welcomeTitle1 => 'Graba por fragmentos';

  @override
  String get welcomeBody1 =>
      'Mantén pulsado o toca el botón para grabar. Pausa cuando quieras y sigue: los fragmentos se unen en un solo video. Toca un fragmento para recortarlo, repetirlo o borrarlo.';

  @override
  String get welcomeTitle2 => 'Herramientas de creador';

  @override
  String get welcomeBody2 =>
      'Filtros y fondos, belleza, teleprompter para tu guion, las dos cámaras a la vez, gestos de mano y videos de reacción — todo desde la pantalla de cámara.';

  @override
  String get welcomeTitle3 => '¿Qué quieres crear?';

  @override
  String get welcomeBody3 =>
      'Entra directo a un modo, o simplemente graba. Al terminar: subtítulos con IA, velocidad, guardar o compartir.';

  @override
  String get welcomeNext => 'Siguiente';

  @override
  String get quickJustRecord => 'Solo grabar';

  @override
  String get quickTeleprompter => 'Tutorial o discurso';

  @override
  String get quickTeleprompterHint => 'Lee tu guion con el teleprompter.';

  @override
  String get quickReaction => 'Reaccionar a un video';

  @override
  String get quickReactionHint => 'Tu cámara sobre un video de la galería.';

  @override
  String get quickDual => 'Vlog con 2 cámaras';

  @override
  String get quickDualHint => 'Frontal y trasera a la vez.';

  @override
  String get quickGuideTitle => 'Guía rápida';

  @override
  String get quickGuideHint => 'Vuelve a ver cómo funciona la app.';

  @override
  String get openSystemSettings => 'Abrir Ajustes';
}

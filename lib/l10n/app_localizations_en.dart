// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get cancel => 'Cancel';

  @override
  String get close => 'Close';

  @override
  String get retry => 'Retry';

  @override
  String get gotIt => 'Got it';

  @override
  String get done => 'Done';

  @override
  String get settings => 'Settings';

  @override
  String get filters => 'Filters';

  @override
  String segmentLabel(int number) {
    return 'Clip $number';
  }

  @override
  String segmentReplacing(String label) {
    return '$label, being replaced';
  }

  @override
  String get deleteAllTitle => 'Delete all clips?';

  @override
  String deleteAllBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'All $count recorded clips will be deleted. This can\'t be undone.',
      one: 'The recorded clip will be deleted. This can\'t be undone.',
    );
    return '$_temp0';
  }

  @override
  String get deleteAll => 'Delete all';

  @override
  String get deleteAllTooltip => 'Delete all clips';

  @override
  String get deleteLastSegment => 'Delete last clip';

  @override
  String deleteSegment(int number) {
    return 'Delete clip $number';
  }

  @override
  String get torchUnavailable => 'Flash only with the back camera';

  @override
  String get torchTurnOff => 'Turn flash off';

  @override
  String get torchTurnOn => 'Flash while recording';

  @override
  String get preparingVideo => 'Preparing the video…';

  @override
  String recordToReplace(int number) {
    return 'Record to replace clip $number';
  }

  @override
  String get finishTooltip => 'Done: join clips';

  @override
  String get swapCameras => 'Swap cameras';

  @override
  String get switchCamera => 'Switch camera';

  @override
  String get dualCameras => '2 cameras';

  @override
  String get dualCamerasTooltip => 'Record with both cameras';

  @override
  String get gestures => 'Gestures';

  @override
  String get gesturesTurnOn => 'Record with hand gestures';

  @override
  String get gesturesHelpTitle => 'Record with gestures';

  @override
  String get gesturesHelpBody =>
      'Show your hand to the camera and hold the sign for a moment. With the back camera, the flash blinks to confirm.';

  @override
  String get errorPermissions => 'Camera and microphone access is needed.';

  @override
  String get errorBeautyNoFace =>
      'No face was detected in the photo, so the beauty effects were not applied.';

  @override
  String get errorBeautyFailed =>
      'The beauty effects could not be applied; the photo was kept as taken.';

  @override
  String get errorBeautyVideo =>
      'The beauty effects could not be rendered into the video; it was kept as recorded.';

  @override
  String get errorCameraOpen => 'Couldn\'t open the camera or microphone.';

  @override
  String get errorStart => 'Couldn\'t start recording. Try again.';

  @override
  String get errorStop => 'Nothing was recorded. Hold a little longer.';

  @override
  String get errorImportTooLong => 'The video is longer than the time left.';

  @override
  String get errorImport => 'Couldn\'t use that video.';

  @override
  String get errorBackground => 'Couldn\'t apply the background.';

  @override
  String get errorDualUnsupported =>
      'This phone can\'t use both cameras at once.';

  @override
  String errorDualResolution(String resolution) {
    return 'This phone can\'t record in $resolution with both cameras. Lower the resolution in Settings.';
  }

  @override
  String get errorDualFailed => 'Couldn\'t use both cameras at once.';

  @override
  String replaceSegmentTitle(int number) {
    return 'Replace clip $number';
  }

  @override
  String get rerecord => 'Record it again';

  @override
  String get rerecordHint => 'Your next recording takes its place';

  @override
  String get fromGallery => 'Video from the gallery';

  @override
  String get useOtherSegment => 'Use another clip';

  @override
  String get trimHint => 'Drag the ends to cut the start or the end.';

  @override
  String trimStart(String time) {
    return 'Start $time';
  }

  @override
  String trimKeeps(String duration) {
    return 'Keeps $duration';
  }

  @override
  String trimEnd(String time) {
    return 'End $time';
  }

  @override
  String get useWholeSegment => 'Use the whole clip';

  @override
  String trimSegmentTitle(int number) {
    return 'Trim clip $number';
  }

  @override
  String segmentTitle(int number, String duration) {
    return 'Clip $number · $duration';
  }

  @override
  String get replace => 'Replace';

  @override
  String get trim => 'Trim';

  @override
  String get delete => 'Delete';

  @override
  String get apply => 'Apply';

  @override
  String get keep => 'Keep';

  @override
  String get recordingValue => 'Recording';

  @override
  String get recordButtonHint =>
      'Tap to record or press and hold; slide up to zoom';

  @override
  String get pipLabel => 'Second camera: tap to swap, drag to move it';

  @override
  String get yourVideo => 'Your video';

  @override
  String get newVideo => 'New video';

  @override
  String get save => 'Save';

  @override
  String get saved => 'Saved';

  @override
  String get speedLabel => 'Speed';

  @override
  String get reactionPill => 'React';

  @override
  String get reactionTooltip =>
      'React to a gallery video: it plays full screen while your camera records in the small window';

  @override
  String get reactionNotice => 'Reacting to video';

  @override
  String get joiningSegments => 'Joining clips…';

  @override
  String get errorExport => 'Couldn\'t export the video.';

  @override
  String get noSpeech => 'No speech was found in the video.';

  @override
  String get errorCaptions => 'Couldn\'t generate the subtitles.';

  @override
  String get errorGeneric => 'Something went wrong. Try again.';

  @override
  String get errorSave => 'Couldn\'t save the video.';

  @override
  String savedToPhotos(String app) {
    return 'Video saved to Photos: in $app, pick the newest one from your gallery.';
  }

  @override
  String appNotInstalled(String app) {
    return '$app isn\'t installed; choose where to share.';
  }

  @override
  String get generatingCaptions => 'Generating subtitles…';

  @override
  String get generateCaptions => 'Generate subtitles with AI';

  @override
  String get captionsInVideo => 'Subtitles in the video';

  @override
  String get captionsOnHint => 'They\'ll show in the video you save or share.';

  @override
  String get captionsOffHint => 'The video will be saved without subtitles.';

  @override
  String get editText => 'Edit text';

  @override
  String get shareOn => 'Share on';

  @override
  String get more => 'More';

  @override
  String get changeSettingsTitle => 'Change settings?';

  @override
  String changeSettingsBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'All clips in a video must have the same resolution and fps. $count clips will be deleted.',
      one: 'All clips in a video must have the same resolution and fps. 1 clip will be deleted.',
    );
    return '$_temp0';
  }

  @override
  String get change => 'Change';

  @override
  String get videoResolution => 'Video resolution';

  @override
  String get no4kEffects => 'This phone can\'t record in 4K with effects.';

  @override
  String get no4kDual => 'This phone doesn\'t record in 4K with both cameras.';

  @override
  String get resolutionHint =>
      'More resolution = more quality and bigger files.';

  @override
  String get beautyCapHint =>
      'With beauty or makeup on, video records at 1080p · 30 fps; your choice returns when they are off.';

  @override
  String get beautyCappedNotice => 'Beauty on: recording at 1080p · 30 fps';

  @override
  String get beautyCapRestoredNotice =>
      'Beauty off: back to your configured quality';

  @override
  String get frameRateTitle => 'Frames per second';

  @override
  String get frameRateHint =>
      '24 fps: film look · 30 fps: standard · 60 fps: smoother motion.';

  @override
  String no60fps(String resolution) {
    return 'This phone doesn\'t record at 60 fps in $resolution.';
  }

  @override
  String get backgrounds => 'Backgrounds';

  @override
  String get filtersHint =>
      'Remove or blur the background behind you, or swap it for a photo or a video.';

  @override
  String get backgroundNone => 'None';

  @override
  String get backgroundPhoto => 'Photo';

  @override
  String get backgroundVideo => 'Video';

  @override
  String get backgroundBlur => 'Blur';

  @override
  String blurAmount(int percent) {
    return 'Blur $percent %';
  }

  @override
  String get beauty => 'Beauty';

  @override
  String get beautyHint => 'Soften your skin and brighten your face.';

  @override
  String get beautySmoothing => 'Smooth';

  @override
  String get beautyBrightness => 'Brighten';

  @override
  String get beautyReset => 'Reset';

  @override
  String get beautyLookHint => 'Applied to each photo right when you take it.';

  @override
  String get beautyAppearance => 'Appearance';

  @override
  String get beautyOff => 'Off';

  @override
  String beautyAmount(String filter, int percent) {
    return '$filter $percent %';
  }

  @override
  String get editCaptions => 'Edit subtitles';

  @override
  String get noCaptionsLeft => 'No subtitles left.';

  @override
  String get removePhrase => 'Remove this phrase';

  @override
  String get modeVideo => 'Video';

  @override
  String get modePhoto => 'Photo';

  @override
  String get takePhoto => 'Take photo';

  @override
  String get countdownCancelHint => 'Tap to cancel';

  @override
  String get photoSaved => 'Saved to Photos';

  @override
  String get photoSaveFailed => 'Couldn\'t save the photo.';

  @override
  String get photoShare => 'Share';

  @override
  String get photoSave => 'Save';

  @override
  String get photoDelete => 'Delete';

  @override
  String photoLabel(int number) {
    return 'Photo $number';
  }

  @override
  String get deleteAllPhotosTitle => 'Delete all photos?';

  @override
  String deleteAllPhotosBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'All $count photos will be deleted. Photos already saved to your gallery stay there.',
      one: 'The photo will be deleted. Photos already saved to your gallery stay there.',
    );
    return '$_temp0';
  }

  @override
  String get deleteAllPhotosTooltip => 'Delete all photos';

  @override
  String get saveAllPhotosTooltip => 'Save all photos';

  @override
  String photosSavedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos saved',
      one: '1 photo saved',
    );
    return '$_temp0';
  }

  @override
  String photosSaveFailedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos couldn\'t be saved',
      one: '1 photo couldn\'t be saved',
    );
    return '$_temp0';
  }

  @override
  String deletePhotoLabel(int number) {
    return 'Delete photo $number';
  }

  @override
  String deleteSegmentLabel(int number) {
    return 'Delete fragment $number';
  }

  @override
  String get errorPhoto => 'Couldn\'t take the photo. Try again.';

  @override
  String get gestureActionsHint =>
      'Pick a sign for each action; each sign does only one thing. The same sign records and stops.';

  @override
  String get tourSkip => 'Skip';

  @override
  String tourStepOf(int current, int total) {
    return '$current of $total';
  }

  @override
  String get tourRecordTitle => 'Record your first fragment';

  @override
  String get tourRecordBody =>
      'Tap the button to start recording and tap it again to stop. You can also hold it down.';

  @override
  String get tourDeleteTitle => 'Delete what you don\'t like';

  @override
  String get tourDeleteBody =>
      'Every fragment shows up here. Tap the ✕ on the thumbnail to delete the test one.';

  @override
  String get tourPhotoModeTitle => 'It takes photos too';

  @override
  String get tourPhotoModeBody => 'Tap Photo to switch modes.';

  @override
  String get tourShutterTitle => 'Take a photo';

  @override
  String get tourShutterBody =>
      'Tap the shutter. Photos get their own strip, with an ✕ to delete and a button to save them all.';

  @override
  String get tourToolsTitle => 'Your tools';

  @override
  String get tourToolsBody =>
      'Filters and beauty, the teleprompter, both cameras at once and reacting to a video all live here.';

  @override
  String get tourSettingsTitle => 'All set';

  @override
  String get tourSettingsBody =>
      'Settings holds quality, FPS and the hand signs (✋ ✌️ 👍 and more) to control the camera without touching it. When you\'re done, ✓ merges your fragments.';

  @override
  String get crashNoticeTitle => 'Something went wrong last time';

  @override
  String get crashNoticeBody =>
      'The app recorded an error in the previous session. Share the diagnostics report so it can be fixed; nothing leaves your phone unless you pick a destination.';

  @override
  String get crashNoticeShare => 'Share report';

  @override
  String get crashNoticeLater => 'Not now';

  @override
  String get gestureActionCapture => 'Capture / Stop';

  @override
  String get gestureActionSwitchCamera => 'Switch camera';

  @override
  String get gestureNoSign => 'None';

  @override
  String get gestureActionNone => 'Nothing';

  @override
  String get gestureDoesCapture =>
      'Starts or stops the fragment; in photo mode it starts or cancels the countdown';

  @override
  String get gestureDoesSwitchCamera => 'Switches the camera';

  @override
  String get gestureDoesNone => 'Does nothing (change it in Settings)';

  @override
  String get teleprompter => 'Teleprompter';

  @override
  String get teleprompterHint =>
      'Read a script on screen while you record a video.';

  @override
  String get teleprompterEnable => 'Show teleprompter';

  @override
  String get teleprompterScripts => 'Scripts';

  @override
  String get teleprompterNewScript => 'New script';

  @override
  String get teleprompterQuickPaste => 'Quick paste';

  @override
  String get teleprompterQuickHint => 'Temporary — erased when the app closes';

  @override
  String get teleprompterClearText => 'Clear all text';

  @override
  String get teleprompterScriptName => 'Name';

  @override
  String get teleprompterScriptText => 'Script';

  @override
  String get teleprompterSave => 'Save';

  @override
  String teleprompterDeleteConfirm(String name) {
    return 'Delete \"$name\"?';
  }

  @override
  String get teleprompterSpeed => 'Speed';

  @override
  String get teleprompterFontSize => 'Text size';

  @override
  String get teleprompterPlay => 'Play';

  @override
  String get teleprompterPause => 'Pause';

  @override
  String get teleprompterRestart => 'Back to the top';

  @override
  String get teleprompterNoScript =>
      'No script chosen yet. Paste one or create a new one.';

  @override
  String get teleprompterVoiceFollow => 'Follow my voice';

  @override
  String get beautyEdit => 'Beauty';

  @override
  String get beautyTabRetouch => 'Retouch';

  @override
  String get beautyTabFace => 'Face';

  @override
  String get beautyTabFeatures => 'Features';

  @override
  String get beautyTabMakeup => 'Makeup';

  @override
  String get beautyTabLooks => 'Looks';

  @override
  String get beautySmooth => 'Smooth';

  @override
  String get beautyBlemishesAi => 'Blemishes (AI)';

  @override
  String get beautyClarity => 'Clarity';

  @override
  String get beautyBrightEyes => 'Bright eyes';

  @override
  String get beautyDarkCircles => 'Dark circles';

  @override
  String get beautySmileLines => 'Smile lines';

  @override
  String get beautyTeeth => 'Teeth';

  @override
  String get beautyFaceSlim => 'Slim';

  @override
  String get beautySmallFace => 'Small face';

  @override
  String get beautyVShape => 'V shape';

  @override
  String get beautyFaceWidth => 'Width';

  @override
  String get beautyCheekbones => 'Cheekbones';

  @override
  String get beautyJaw => 'Jaw';

  @override
  String get beautyChin => 'Chin';

  @override
  String get beautyShorten => 'Shorten';

  @override
  String get beautyForehead => 'Forehead';

  @override
  String get beautyUpperThird => 'Upper third';

  @override
  String get beautyMiddleThird => 'Middle third';

  @override
  String get beautyLowerThird => 'Lower third';

  @override
  String get beautyEyeSize => 'Eyes: size';

  @override
  String get beautyEyeDistance => 'Eyes: distance';

  @override
  String get beautyEyeHeight => 'Eyes: height';

  @override
  String get beautyEyeSlant => 'Eyes: slant';

  @override
  String get beautyEyeInnerCorner => 'Eyes: inner corner';

  @override
  String get beautyNoseWidth => 'Nose: width';

  @override
  String get beautyNoseBridge => 'Nose: bridge';

  @override
  String get beautyNoseLength => 'Nose: length';

  @override
  String get beautyNoseRoot => 'Nose: root';

  @override
  String get beautyNoseTip => 'Nose: tip';

  @override
  String get beautyMouthSize => 'Mouth: size';

  @override
  String get beautyMouthWidth => 'Mouth: width';

  @override
  String get beautyMouthHeight => 'Mouth: height';

  @override
  String get beautySmile => 'Smile';

  @override
  String get beautyLips => 'Lips';

  @override
  String get beautyMouthLopsided => 'Crooked mouth';

  @override
  String get beautyBrowHeight => 'Brows: height';

  @override
  String get beautyBrowDistance => 'Brows: distance';

  @override
  String get beautyBrowTilt => 'Brows: tilt';

  @override
  String get beautyBrowArch => 'Brows: arch';

  @override
  String get beautyMkLips => 'Lipstick';

  @override
  String get beautyMkBlush => 'Blush';

  @override
  String get beautyMkEyeshadow => 'Eyeshadow';

  @override
  String get beautyMkEyeliner => 'Eyeliner';

  @override
  String get beautyMkBrows => 'Brows';

  @override
  String get beautyMkContour => 'Contour';

  @override
  String get beautyMkHighlight => 'Highlighter';

  @override
  String get beautyPresetNatural => 'Natural';

  @override
  String get beautyPresetSoftGlam => 'Soft Glam';

  @override
  String get beautyPresetGentleman => 'Gentleman';

  @override
  String get beautyPresetFoxyEyes => 'Foxy Eyes';

  @override
  String get beautyAllFaces => 'All';

  @override
  String beautyFaceN(int number) {
    return 'Face $number';
  }

  @override
  String get beautyDetecting => 'Detecting faces…';

  @override
  String get beautyNoFaces => 'No faces found: only Clarity applies.';

  @override
  String get beautySaving => 'Saving…';

  @override
  String get beautyCompareHint => 'Hold the photo to see the original';

  @override
  String get beautySaveFailed => 'Couldn\'t save the edited photo.';

  @override
  String get beautyAiUnavailable =>
      'AI retouch isn\'t available on this device.';

  @override
  String get beautyDiscardTitle => 'Discard your edits?';

  @override
  String get beautyDiscard => 'Discard';

  @override
  String get beautyPersistTitle => 'Keep beauty between sessions';

  @override
  String get beautyPersistHint =>
      'Off: filters and makeup start clean on every launch.';

  @override
  String get teleprompterScreenMode => 'Screen mode';

  @override
  String get teleprompterInvertColors => 'Invert colors';

  @override
  String get teleprompterHide => 'Hide teleprompter';

  @override
  String get diagnosticsTitle => 'Diagnostic report';

  @override
  String get diagnosticsHint =>
      'Share the app’s error log to help fix problems.';

  @override
  String get diagnosticsEmpty => 'No errors recorded.';

  @override
  String get welcomeTitle1 => 'Record in fragments';

  @override
  String get welcomeBody1 =>
      'Hold or tap the button to record. Pause whenever you want and keep going: the fragments join into one video. Tap a fragment to trim, redo or delete it.';

  @override
  String get welcomeTitle2 => 'Creator tools';

  @override
  String get welcomeBody2 =>
      'Filters and backgrounds, beauty, a teleprompter for your script, both cameras at once, hand gestures and reaction videos — all from the camera screen.';

  @override
  String get welcomeTitle3 => 'What do you want to make?';

  @override
  String get welcomeBody3 =>
      'Jump straight into a mode, or just start recording. When you finish: AI subtitles, speed, save or share.';

  @override
  String get welcomeNext => 'Next';

  @override
  String get quickJustRecord => 'Just record';

  @override
  String get quickTeleprompter => 'Tutorial or speech';

  @override
  String get quickTeleprompterHint => 'Read your script with the teleprompter.';

  @override
  String get quickReaction => 'React to a video';

  @override
  String get quickReactionHint => 'Your camera over a gallery video.';

  @override
  String get quickDual => 'Vlog with 2 cameras';

  @override
  String get quickDualHint => 'Front and back at the same time.';

  @override
  String get quickGuideTitle => 'Quick guide';

  @override
  String get quickGuideHint => 'See again how the app works.';

  @override
  String get openSystemSettings => 'Open Settings';
}

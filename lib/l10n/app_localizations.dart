import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('es'),
    Locale('pt'),
  ];

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @gotIt.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get gotIt;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @filters.
  ///
  /// In en, this message translates to:
  /// **'Filters'**
  String get filters;

  /// No description provided for @segmentLabel.
  ///
  /// In en, this message translates to:
  /// **'Clip {number}'**
  String segmentLabel(int number);

  /// No description provided for @segmentReplacing.
  ///
  /// In en, this message translates to:
  /// **'{label}, being replaced'**
  String segmentReplacing(String label);

  /// No description provided for @deleteAllTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete all clips?'**
  String get deleteAllTitle;

  /// No description provided for @deleteAllBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{The recorded clip will be deleted. This can\'t be undone.} other{All {count} recorded clips will be deleted. This can\'t be undone.}}'**
  String deleteAllBody(int count);

  /// No description provided for @deleteAll.
  ///
  /// In en, this message translates to:
  /// **'Delete all'**
  String get deleteAll;

  /// No description provided for @deleteAllTooltip.
  ///
  /// In en, this message translates to:
  /// **'Delete all clips'**
  String get deleteAllTooltip;

  /// No description provided for @deleteLastSegment.
  ///
  /// In en, this message translates to:
  /// **'Delete last clip'**
  String get deleteLastSegment;

  /// No description provided for @deleteSegment.
  ///
  /// In en, this message translates to:
  /// **'Delete clip {number}'**
  String deleteSegment(int number);

  /// No description provided for @torchUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Flash only with the back camera'**
  String get torchUnavailable;

  /// No description provided for @torchTurnOff.
  ///
  /// In en, this message translates to:
  /// **'Turn flash off'**
  String get torchTurnOff;

  /// No description provided for @torchTurnOn.
  ///
  /// In en, this message translates to:
  /// **'Flash while recording'**
  String get torchTurnOn;

  /// No description provided for @preparingVideo.
  ///
  /// In en, this message translates to:
  /// **'Preparing the video…'**
  String get preparingVideo;

  /// No description provided for @recordToReplace.
  ///
  /// In en, this message translates to:
  /// **'Record to replace clip {number}'**
  String recordToReplace(int number);

  /// No description provided for @finishTooltip.
  ///
  /// In en, this message translates to:
  /// **'Done: join clips'**
  String get finishTooltip;

  /// No description provided for @swapCameras.
  ///
  /// In en, this message translates to:
  /// **'Swap cameras'**
  String get swapCameras;

  /// No description provided for @switchCamera.
  ///
  /// In en, this message translates to:
  /// **'Switch camera'**
  String get switchCamera;

  /// No description provided for @dualCameras.
  ///
  /// In en, this message translates to:
  /// **'2 cameras'**
  String get dualCameras;

  /// No description provided for @dualCamerasTooltip.
  ///
  /// In en, this message translates to:
  /// **'Record with both cameras'**
  String get dualCamerasTooltip;

  /// No description provided for @gestures.
  ///
  /// In en, this message translates to:
  /// **'Gestures'**
  String get gestures;

  /// No description provided for @gesturesTurnOn.
  ///
  /// In en, this message translates to:
  /// **'Record with hand gestures'**
  String get gesturesTurnOn;

  /// No description provided for @gesturesHelpTitle.
  ///
  /// In en, this message translates to:
  /// **'Record with gestures'**
  String get gesturesHelpTitle;

  /// No description provided for @gesturesHelpBody.
  ///
  /// In en, this message translates to:
  /// **'Show your hand to the camera and hold the sign for a moment. With the back camera, the flash blinks to confirm.'**
  String get gesturesHelpBody;

  /// No description provided for @errorPermissions.
  ///
  /// In en, this message translates to:
  /// **'Camera and microphone access is needed.'**
  String get errorPermissions;

  /// No description provided for @errorBeautyNoFace.
  ///
  /// In en, this message translates to:
  /// **'No face was detected in the photo, so the beauty effects were not applied.'**
  String get errorBeautyNoFace;

  /// No description provided for @errorBeautyFailed.
  ///
  /// In en, this message translates to:
  /// **'The beauty effects could not be applied; the photo was kept as taken.'**
  String get errorBeautyFailed;

  /// No description provided for @errorBeautyVideo.
  ///
  /// In en, this message translates to:
  /// **'The beauty effects could not be rendered into the video; it was kept as recorded.'**
  String get errorBeautyVideo;

  /// No description provided for @errorCameraOpen.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the camera or microphone.'**
  String get errorCameraOpen;

  /// No description provided for @errorStart.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start recording. Try again.'**
  String get errorStart;

  /// No description provided for @errorStop.
  ///
  /// In en, this message translates to:
  /// **'Nothing was recorded. Hold a little longer.'**
  String get errorStop;

  /// No description provided for @errorImportTooLong.
  ///
  /// In en, this message translates to:
  /// **'The video is longer than the time left.'**
  String get errorImportTooLong;

  /// No description provided for @errorImport.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t use that video.'**
  String get errorImport;

  /// No description provided for @errorBackground.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t apply the background.'**
  String get errorBackground;

  /// No description provided for @errorDualUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This phone can\'t use both cameras at once.'**
  String get errorDualUnsupported;

  /// No description provided for @errorDualResolution.
  ///
  /// In en, this message translates to:
  /// **'This phone can\'t record in {resolution} with both cameras. Lower the resolution in Settings.'**
  String errorDualResolution(String resolution);

  /// No description provided for @errorDualFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t use both cameras at once.'**
  String get errorDualFailed;

  /// No description provided for @replaceSegmentTitle.
  ///
  /// In en, this message translates to:
  /// **'Replace clip {number}'**
  String replaceSegmentTitle(int number);

  /// No description provided for @rerecord.
  ///
  /// In en, this message translates to:
  /// **'Record it again'**
  String get rerecord;

  /// No description provided for @rerecordHint.
  ///
  /// In en, this message translates to:
  /// **'Your next recording takes its place'**
  String get rerecordHint;

  /// No description provided for @fromGallery.
  ///
  /// In en, this message translates to:
  /// **'Video from the gallery'**
  String get fromGallery;

  /// No description provided for @useOtherSegment.
  ///
  /// In en, this message translates to:
  /// **'Use another clip'**
  String get useOtherSegment;

  /// No description provided for @trimHint.
  ///
  /// In en, this message translates to:
  /// **'Drag the ends to cut the start or the end.'**
  String get trimHint;

  /// No description provided for @trimStart.
  ///
  /// In en, this message translates to:
  /// **'Start {time}'**
  String trimStart(String time);

  /// No description provided for @trimKeeps.
  ///
  /// In en, this message translates to:
  /// **'Keeps {duration}'**
  String trimKeeps(String duration);

  /// No description provided for @trimEnd.
  ///
  /// In en, this message translates to:
  /// **'End {time}'**
  String trimEnd(String time);

  /// No description provided for @useWholeSegment.
  ///
  /// In en, this message translates to:
  /// **'Use the whole clip'**
  String get useWholeSegment;

  /// No description provided for @trimSegmentTitle.
  ///
  /// In en, this message translates to:
  /// **'Trim clip {number}'**
  String trimSegmentTitle(int number);

  /// No description provided for @segmentTitle.
  ///
  /// In en, this message translates to:
  /// **'Clip {number} · {duration}'**
  String segmentTitle(int number, String duration);

  /// No description provided for @replace.
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get replace;

  /// No description provided for @trim.
  ///
  /// In en, this message translates to:
  /// **'Trim'**
  String get trim;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @apply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get apply;

  /// No description provided for @keep.
  ///
  /// In en, this message translates to:
  /// **'Keep'**
  String get keep;

  /// No description provided for @recordingValue.
  ///
  /// In en, this message translates to:
  /// **'Recording'**
  String get recordingValue;

  /// No description provided for @recordButtonHint.
  ///
  /// In en, this message translates to:
  /// **'Tap to record or press and hold; slide up to zoom'**
  String get recordButtonHint;

  /// No description provided for @pipLabel.
  ///
  /// In en, this message translates to:
  /// **'Second camera: tap to swap, drag to move it'**
  String get pipLabel;

  /// No description provided for @yourVideo.
  ///
  /// In en, this message translates to:
  /// **'Your video'**
  String get yourVideo;

  /// No description provided for @newVideo.
  ///
  /// In en, this message translates to:
  /// **'New video'**
  String get newVideo;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @saved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get saved;

  /// No description provided for @speedLabel.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get speedLabel;

  /// No description provided for @reactionPill.
  ///
  /// In en, this message translates to:
  /// **'React'**
  String get reactionPill;

  /// No description provided for @reactionTooltip.
  ///
  /// In en, this message translates to:
  /// **'React to a gallery video: it plays full screen while your camera records in the small window'**
  String get reactionTooltip;

  /// No description provided for @reactionNotice.
  ///
  /// In en, this message translates to:
  /// **'Reacting to video'**
  String get reactionNotice;

  /// No description provided for @joiningSegments.
  ///
  /// In en, this message translates to:
  /// **'Joining clips…'**
  String get joiningSegments;

  /// No description provided for @errorExport.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t export the video.'**
  String get errorExport;

  /// No description provided for @noSpeech.
  ///
  /// In en, this message translates to:
  /// **'No speech was found in the video.'**
  String get noSpeech;

  /// No description provided for @errorCaptions.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t generate the subtitles.'**
  String get errorCaptions;

  /// No description provided for @errorGeneric.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong. Try again.'**
  String get errorGeneric;

  /// No description provided for @errorSave.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the video.'**
  String get errorSave;

  /// No description provided for @savedToPhotos.
  ///
  /// In en, this message translates to:
  /// **'Video saved to Photos: in {app}, pick the newest one from your gallery.'**
  String savedToPhotos(String app);

  /// No description provided for @appNotInstalled.
  ///
  /// In en, this message translates to:
  /// **'{app} isn\'t installed; choose where to share.'**
  String appNotInstalled(String app);

  /// No description provided for @generatingCaptions.
  ///
  /// In en, this message translates to:
  /// **'Generating subtitles…'**
  String get generatingCaptions;

  /// No description provided for @generateCaptions.
  ///
  /// In en, this message translates to:
  /// **'Generate subtitles with AI'**
  String get generateCaptions;

  /// No description provided for @captionsInVideo.
  ///
  /// In en, this message translates to:
  /// **'Subtitles in the video'**
  String get captionsInVideo;

  /// No description provided for @captionsOnHint.
  ///
  /// In en, this message translates to:
  /// **'They\'ll show in the video you save or share.'**
  String get captionsOnHint;

  /// No description provided for @captionsOffHint.
  ///
  /// In en, this message translates to:
  /// **'The video will be saved without subtitles.'**
  String get captionsOffHint;

  /// No description provided for @editText.
  ///
  /// In en, this message translates to:
  /// **'Edit text'**
  String get editText;

  /// No description provided for @shareOn.
  ///
  /// In en, this message translates to:
  /// **'Share on'**
  String get shareOn;

  /// No description provided for @more.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get more;

  /// No description provided for @changeSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Change settings?'**
  String get changeSettingsTitle;

  /// No description provided for @changeSettingsBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{All clips in a video must have the same resolution and fps. 1 clip will be deleted.} other{All clips in a video must have the same resolution and fps. {count} clips will be deleted.}}'**
  String changeSettingsBody(int count);

  /// No description provided for @change.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get change;

  /// No description provided for @videoResolution.
  ///
  /// In en, this message translates to:
  /// **'Video resolution'**
  String get videoResolution;

  /// No description provided for @no4kEffects.
  ///
  /// In en, this message translates to:
  /// **'This phone can\'t record in 4K with effects.'**
  String get no4kEffects;

  /// No description provided for @no4kDual.
  ///
  /// In en, this message translates to:
  /// **'This phone doesn\'t record in 4K with both cameras.'**
  String get no4kDual;

  /// No description provided for @resolutionHint.
  ///
  /// In en, this message translates to:
  /// **'More resolution = more quality and bigger files.'**
  String get resolutionHint;

  /// No description provided for @beautyCapHint.
  ///
  /// In en, this message translates to:
  /// **'With beauty or makeup on, video records at 1080p · 30 fps; your choice returns when they are off.'**
  String get beautyCapHint;

  /// No description provided for @beautyCappedNotice.
  ///
  /// In en, this message translates to:
  /// **'Beauty on: recording at 1080p · 30 fps'**
  String get beautyCappedNotice;

  /// No description provided for @beautyCapRestoredNotice.
  ///
  /// In en, this message translates to:
  /// **'Beauty off: back to your configured quality'**
  String get beautyCapRestoredNotice;

  /// No description provided for @frameRateTitle.
  ///
  /// In en, this message translates to:
  /// **'Frames per second'**
  String get frameRateTitle;

  /// No description provided for @frameRateHint.
  ///
  /// In en, this message translates to:
  /// **'24 fps: film look · 30 fps: standard · 60 fps: smoother motion.'**
  String get frameRateHint;

  /// No description provided for @no60fps.
  ///
  /// In en, this message translates to:
  /// **'This phone doesn\'t record at 60 fps in {resolution}.'**
  String no60fps(String resolution);

  /// No description provided for @backgrounds.
  ///
  /// In en, this message translates to:
  /// **'Backgrounds'**
  String get backgrounds;

  /// No description provided for @filtersHint.
  ///
  /// In en, this message translates to:
  /// **'Remove or blur the background behind you, or swap it for a photo or a video.'**
  String get filtersHint;

  /// No description provided for @backgroundNone.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get backgroundNone;

  /// No description provided for @backgroundPhoto.
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get backgroundPhoto;

  /// No description provided for @backgroundVideo.
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get backgroundVideo;

  /// No description provided for @backgroundBlur.
  ///
  /// In en, this message translates to:
  /// **'Blur'**
  String get backgroundBlur;

  /// No description provided for @blurAmount.
  ///
  /// In en, this message translates to:
  /// **'Blur {percent} %'**
  String blurAmount(int percent);

  /// No description provided for @beauty.
  ///
  /// In en, this message translates to:
  /// **'Beauty'**
  String get beauty;

  /// No description provided for @beautyHint.
  ///
  /// In en, this message translates to:
  /// **'Soften your skin and brighten your face.'**
  String get beautyHint;

  /// No description provided for @beautySmoothing.
  ///
  /// In en, this message translates to:
  /// **'Smooth'**
  String get beautySmoothing;

  /// No description provided for @beautyBrightness.
  ///
  /// In en, this message translates to:
  /// **'Brighten'**
  String get beautyBrightness;

  /// No description provided for @beautyReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get beautyReset;

  /// No description provided for @beautyLookHint.
  ///
  /// In en, this message translates to:
  /// **'Applied to each photo right when you take it.'**
  String get beautyLookHint;

  /// No description provided for @beautyAppearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get beautyAppearance;

  /// No description provided for @beautyOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get beautyOff;

  /// No description provided for @beautyAmount.
  ///
  /// In en, this message translates to:
  /// **'{filter} {percent} %'**
  String beautyAmount(String filter, int percent);

  /// No description provided for @editCaptions.
  ///
  /// In en, this message translates to:
  /// **'Edit subtitles'**
  String get editCaptions;

  /// No description provided for @noCaptionsLeft.
  ///
  /// In en, this message translates to:
  /// **'No subtitles left.'**
  String get noCaptionsLeft;

  /// No description provided for @removePhrase.
  ///
  /// In en, this message translates to:
  /// **'Remove this phrase'**
  String get removePhrase;

  /// No description provided for @modeVideo.
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get modeVideo;

  /// No description provided for @modePhoto.
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get modePhoto;

  /// No description provided for @takePhoto.
  ///
  /// In en, this message translates to:
  /// **'Take photo'**
  String get takePhoto;

  /// No description provided for @countdownCancelHint.
  ///
  /// In en, this message translates to:
  /// **'Tap to cancel'**
  String get countdownCancelHint;

  /// No description provided for @photoSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved to Photos'**
  String get photoSaved;

  /// No description provided for @photoSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the photo.'**
  String get photoSaveFailed;

  /// No description provided for @photoShare.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get photoShare;

  /// No description provided for @photoSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get photoSave;

  /// No description provided for @photoDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get photoDelete;

  /// No description provided for @photoLabel.
  ///
  /// In en, this message translates to:
  /// **'Photo {number}'**
  String photoLabel(int number);

  /// No description provided for @deleteAllPhotosTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete all photos?'**
  String get deleteAllPhotosTitle;

  /// No description provided for @deleteAllPhotosBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{The photo will be deleted. Photos already saved to your gallery stay there.} other{All {count} photos will be deleted. Photos already saved to your gallery stay there.}}'**
  String deleteAllPhotosBody(int count);

  /// No description provided for @deleteAllPhotosTooltip.
  ///
  /// In en, this message translates to:
  /// **'Delete all photos'**
  String get deleteAllPhotosTooltip;

  /// No description provided for @saveAllPhotosTooltip.
  ///
  /// In en, this message translates to:
  /// **'Save all photos'**
  String get saveAllPhotosTooltip;

  /// No description provided for @photosSavedCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo saved} other{{count} photos saved}}'**
  String photosSavedCount(int count);

  /// No description provided for @photosSaveFailedCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo couldn\'t be saved} other{{count} photos couldn\'t be saved}}'**
  String photosSaveFailedCount(int count);

  /// No description provided for @deletePhotoLabel.
  ///
  /// In en, this message translates to:
  /// **'Delete photo {number}'**
  String deletePhotoLabel(int number);

  /// No description provided for @deleteSegmentLabel.
  ///
  /// In en, this message translates to:
  /// **'Delete fragment {number}'**
  String deleteSegmentLabel(int number);

  /// No description provided for @errorPhoto.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t take the photo. Try again.'**
  String get errorPhoto;

  /// No description provided for @gestureActionsHint.
  ///
  /// In en, this message translates to:
  /// **'Pick a sign for each action; each sign does only one thing. The same sign records and stops.'**
  String get gestureActionsHint;

  /// No description provided for @tourSkip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get tourSkip;

  /// No description provided for @tourStepOf.
  ///
  /// In en, this message translates to:
  /// **'{current} of {total}'**
  String tourStepOf(int current, int total);

  /// No description provided for @tourRecordTitle.
  ///
  /// In en, this message translates to:
  /// **'Record your first fragment'**
  String get tourRecordTitle;

  /// No description provided for @tourRecordBody.
  ///
  /// In en, this message translates to:
  /// **'Tap the button to start recording and tap it again to stop. You can also hold it down.'**
  String get tourRecordBody;

  /// No description provided for @tourDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete what you don\'t like'**
  String get tourDeleteTitle;

  /// No description provided for @tourDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'Every fragment shows up here. Tap the ✕ on the thumbnail to delete the test one.'**
  String get tourDeleteBody;

  /// No description provided for @tourPhotoModeTitle.
  ///
  /// In en, this message translates to:
  /// **'It takes photos too'**
  String get tourPhotoModeTitle;

  /// No description provided for @tourPhotoModeBody.
  ///
  /// In en, this message translates to:
  /// **'Tap Photo to switch modes.'**
  String get tourPhotoModeBody;

  /// No description provided for @tourShutterTitle.
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get tourShutterTitle;

  /// No description provided for @tourShutterBody.
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter. Photos get their own strip, with an ✕ to delete and a button to save them all.'**
  String get tourShutterBody;

  /// No description provided for @tourToolsTitle.
  ///
  /// In en, this message translates to:
  /// **'Your tools'**
  String get tourToolsTitle;

  /// No description provided for @tourToolsBody.
  ///
  /// In en, this message translates to:
  /// **'Filters and beauty, the teleprompter, both cameras at once and reacting to a video all live here.'**
  String get tourToolsBody;

  /// No description provided for @tourSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'All set'**
  String get tourSettingsTitle;

  /// No description provided for @tourSettingsBody.
  ///
  /// In en, this message translates to:
  /// **'Settings holds quality, FPS and the hand signs (✋ ✌️ 👍 and more) to control the camera without touching it. When you\'re done, ✓ merges your fragments.'**
  String get tourSettingsBody;

  /// No description provided for @crashNoticeTitle.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong last time'**
  String get crashNoticeTitle;

  /// No description provided for @crashNoticeBody.
  ///
  /// In en, this message translates to:
  /// **'The app recorded an error in the previous session. Share the diagnostics report so it can be fixed; nothing leaves your phone unless you pick a destination.'**
  String get crashNoticeBody;

  /// No description provided for @crashNoticeShare.
  ///
  /// In en, this message translates to:
  /// **'Share report'**
  String get crashNoticeShare;

  /// No description provided for @crashNoticeLater.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get crashNoticeLater;

  /// No description provided for @gestureActionCapture.
  ///
  /// In en, this message translates to:
  /// **'Capture / Stop'**
  String get gestureActionCapture;

  /// No description provided for @gestureActionSwitchCamera.
  ///
  /// In en, this message translates to:
  /// **'Switch camera'**
  String get gestureActionSwitchCamera;

  /// No description provided for @gestureNoSign.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get gestureNoSign;

  /// No description provided for @gestureActionNone.
  ///
  /// In en, this message translates to:
  /// **'Nothing'**
  String get gestureActionNone;

  /// No description provided for @gestureDoesCapture.
  ///
  /// In en, this message translates to:
  /// **'Starts or stops the fragment; in photo mode it starts or cancels the countdown'**
  String get gestureDoesCapture;

  /// No description provided for @gestureDoesSwitchCamera.
  ///
  /// In en, this message translates to:
  /// **'Switches the camera'**
  String get gestureDoesSwitchCamera;

  /// No description provided for @gestureDoesNone.
  ///
  /// In en, this message translates to:
  /// **'Does nothing (change it in Settings)'**
  String get gestureDoesNone;

  /// No description provided for @teleprompter.
  ///
  /// In en, this message translates to:
  /// **'Teleprompter'**
  String get teleprompter;

  /// No description provided for @teleprompterHint.
  ///
  /// In en, this message translates to:
  /// **'Read a script on screen while you record a video.'**
  String get teleprompterHint;

  /// No description provided for @teleprompterEnable.
  ///
  /// In en, this message translates to:
  /// **'Show teleprompter'**
  String get teleprompterEnable;

  /// No description provided for @teleprompterScripts.
  ///
  /// In en, this message translates to:
  /// **'Scripts'**
  String get teleprompterScripts;

  /// No description provided for @teleprompterNewScript.
  ///
  /// In en, this message translates to:
  /// **'New script'**
  String get teleprompterNewScript;

  /// No description provided for @teleprompterQuickPaste.
  ///
  /// In en, this message translates to:
  /// **'Quick paste'**
  String get teleprompterQuickPaste;

  /// No description provided for @teleprompterQuickHint.
  ///
  /// In en, this message translates to:
  /// **'Temporary — erased when the app closes'**
  String get teleprompterQuickHint;

  /// No description provided for @teleprompterClearText.
  ///
  /// In en, this message translates to:
  /// **'Clear all text'**
  String get teleprompterClearText;

  /// No description provided for @teleprompterScriptName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get teleprompterScriptName;

  /// No description provided for @teleprompterScriptText.
  ///
  /// In en, this message translates to:
  /// **'Script'**
  String get teleprompterScriptText;

  /// No description provided for @teleprompterSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get teleprompterSave;

  /// No description provided for @teleprompterDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete \"{name}\"?'**
  String teleprompterDeleteConfirm(String name);

  /// No description provided for @teleprompterSpeed.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get teleprompterSpeed;

  /// No description provided for @teleprompterFontSize.
  ///
  /// In en, this message translates to:
  /// **'Text size'**
  String get teleprompterFontSize;

  /// No description provided for @teleprompterPlay.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get teleprompterPlay;

  /// No description provided for @teleprompterPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get teleprompterPause;

  /// No description provided for @teleprompterRestart.
  ///
  /// In en, this message translates to:
  /// **'Back to the top'**
  String get teleprompterRestart;

  /// No description provided for @teleprompterNoScript.
  ///
  /// In en, this message translates to:
  /// **'No script chosen yet. Paste one or create a new one.'**
  String get teleprompterNoScript;

  /// No description provided for @teleprompterVoiceFollow.
  ///
  /// In en, this message translates to:
  /// **'Follow my voice'**
  String get teleprompterVoiceFollow;

  /// No description provided for @beautyEdit.
  ///
  /// In en, this message translates to:
  /// **'Beauty'**
  String get beautyEdit;

  /// No description provided for @beautyTabRetouch.
  ///
  /// In en, this message translates to:
  /// **'Retouch'**
  String get beautyTabRetouch;

  /// No description provided for @beautyTabFace.
  ///
  /// In en, this message translates to:
  /// **'Face'**
  String get beautyTabFace;

  /// No description provided for @beautyTabFeatures.
  ///
  /// In en, this message translates to:
  /// **'Features'**
  String get beautyTabFeatures;

  /// No description provided for @beautyTabMakeup.
  ///
  /// In en, this message translates to:
  /// **'Makeup'**
  String get beautyTabMakeup;

  /// No description provided for @beautyTabLooks.
  ///
  /// In en, this message translates to:
  /// **'Looks'**
  String get beautyTabLooks;

  /// No description provided for @beautySmooth.
  ///
  /// In en, this message translates to:
  /// **'Smooth'**
  String get beautySmooth;

  /// No description provided for @beautyBlemishesAi.
  ///
  /// In en, this message translates to:
  /// **'Blemishes (AI)'**
  String get beautyBlemishesAi;

  /// No description provided for @beautyClarity.
  ///
  /// In en, this message translates to:
  /// **'Clarity'**
  String get beautyClarity;

  /// No description provided for @beautyBrightEyes.
  ///
  /// In en, this message translates to:
  /// **'Bright eyes'**
  String get beautyBrightEyes;

  /// No description provided for @beautyDarkCircles.
  ///
  /// In en, this message translates to:
  /// **'Dark circles'**
  String get beautyDarkCircles;

  /// No description provided for @beautySmileLines.
  ///
  /// In en, this message translates to:
  /// **'Smile lines'**
  String get beautySmileLines;

  /// No description provided for @beautyTeeth.
  ///
  /// In en, this message translates to:
  /// **'Teeth'**
  String get beautyTeeth;

  /// No description provided for @beautyFaceSlim.
  ///
  /// In en, this message translates to:
  /// **'Slim'**
  String get beautyFaceSlim;

  /// No description provided for @beautySmallFace.
  ///
  /// In en, this message translates to:
  /// **'Small face'**
  String get beautySmallFace;

  /// No description provided for @beautyVShape.
  ///
  /// In en, this message translates to:
  /// **'V shape'**
  String get beautyVShape;

  /// No description provided for @beautyFaceWidth.
  ///
  /// In en, this message translates to:
  /// **'Width'**
  String get beautyFaceWidth;

  /// No description provided for @beautyCheekbones.
  ///
  /// In en, this message translates to:
  /// **'Cheekbones'**
  String get beautyCheekbones;

  /// No description provided for @beautyJaw.
  ///
  /// In en, this message translates to:
  /// **'Jaw'**
  String get beautyJaw;

  /// No description provided for @beautyChin.
  ///
  /// In en, this message translates to:
  /// **'Chin'**
  String get beautyChin;

  /// No description provided for @beautyShorten.
  ///
  /// In en, this message translates to:
  /// **'Shorten'**
  String get beautyShorten;

  /// No description provided for @beautyForehead.
  ///
  /// In en, this message translates to:
  /// **'Forehead'**
  String get beautyForehead;

  /// No description provided for @beautyUpperThird.
  ///
  /// In en, this message translates to:
  /// **'Upper third'**
  String get beautyUpperThird;

  /// No description provided for @beautyMiddleThird.
  ///
  /// In en, this message translates to:
  /// **'Middle third'**
  String get beautyMiddleThird;

  /// No description provided for @beautyLowerThird.
  ///
  /// In en, this message translates to:
  /// **'Lower third'**
  String get beautyLowerThird;

  /// No description provided for @beautyEyeSize.
  ///
  /// In en, this message translates to:
  /// **'Eyes: size'**
  String get beautyEyeSize;

  /// No description provided for @beautyEyeDistance.
  ///
  /// In en, this message translates to:
  /// **'Eyes: distance'**
  String get beautyEyeDistance;

  /// No description provided for @beautyEyeHeight.
  ///
  /// In en, this message translates to:
  /// **'Eyes: height'**
  String get beautyEyeHeight;

  /// No description provided for @beautyEyeSlant.
  ///
  /// In en, this message translates to:
  /// **'Eyes: slant'**
  String get beautyEyeSlant;

  /// No description provided for @beautyEyeInnerCorner.
  ///
  /// In en, this message translates to:
  /// **'Eyes: inner corner'**
  String get beautyEyeInnerCorner;

  /// No description provided for @beautyNoseWidth.
  ///
  /// In en, this message translates to:
  /// **'Nose: width'**
  String get beautyNoseWidth;

  /// No description provided for @beautyNoseBridge.
  ///
  /// In en, this message translates to:
  /// **'Nose: bridge'**
  String get beautyNoseBridge;

  /// No description provided for @beautyNoseLength.
  ///
  /// In en, this message translates to:
  /// **'Nose: length'**
  String get beautyNoseLength;

  /// No description provided for @beautyNoseRoot.
  ///
  /// In en, this message translates to:
  /// **'Nose: root'**
  String get beautyNoseRoot;

  /// No description provided for @beautyNoseTip.
  ///
  /// In en, this message translates to:
  /// **'Nose: tip'**
  String get beautyNoseTip;

  /// No description provided for @beautyMouthSize.
  ///
  /// In en, this message translates to:
  /// **'Mouth: size'**
  String get beautyMouthSize;

  /// No description provided for @beautyMouthWidth.
  ///
  /// In en, this message translates to:
  /// **'Mouth: width'**
  String get beautyMouthWidth;

  /// No description provided for @beautyMouthHeight.
  ///
  /// In en, this message translates to:
  /// **'Mouth: height'**
  String get beautyMouthHeight;

  /// No description provided for @beautySmile.
  ///
  /// In en, this message translates to:
  /// **'Smile'**
  String get beautySmile;

  /// No description provided for @beautyLips.
  ///
  /// In en, this message translates to:
  /// **'Lips'**
  String get beautyLips;

  /// No description provided for @beautyMouthLopsided.
  ///
  /// In en, this message translates to:
  /// **'Crooked mouth'**
  String get beautyMouthLopsided;

  /// No description provided for @beautyBrowHeight.
  ///
  /// In en, this message translates to:
  /// **'Brows: height'**
  String get beautyBrowHeight;

  /// No description provided for @beautyBrowDistance.
  ///
  /// In en, this message translates to:
  /// **'Brows: distance'**
  String get beautyBrowDistance;

  /// No description provided for @beautyBrowTilt.
  ///
  /// In en, this message translates to:
  /// **'Brows: tilt'**
  String get beautyBrowTilt;

  /// No description provided for @beautyBrowArch.
  ///
  /// In en, this message translates to:
  /// **'Brows: arch'**
  String get beautyBrowArch;

  /// No description provided for @beautyMkLips.
  ///
  /// In en, this message translates to:
  /// **'Lipstick'**
  String get beautyMkLips;

  /// No description provided for @beautyMkBlush.
  ///
  /// In en, this message translates to:
  /// **'Blush'**
  String get beautyMkBlush;

  /// No description provided for @beautyMkEyeshadow.
  ///
  /// In en, this message translates to:
  /// **'Eyeshadow'**
  String get beautyMkEyeshadow;

  /// No description provided for @beautyMkEyeliner.
  ///
  /// In en, this message translates to:
  /// **'Eyeliner'**
  String get beautyMkEyeliner;

  /// No description provided for @beautyMkBrows.
  ///
  /// In en, this message translates to:
  /// **'Brows'**
  String get beautyMkBrows;

  /// No description provided for @beautyMkContour.
  ///
  /// In en, this message translates to:
  /// **'Contour'**
  String get beautyMkContour;

  /// No description provided for @beautyMkHighlight.
  ///
  /// In en, this message translates to:
  /// **'Highlighter'**
  String get beautyMkHighlight;

  /// No description provided for @beautyPresetNatural.
  ///
  /// In en, this message translates to:
  /// **'Natural'**
  String get beautyPresetNatural;

  /// No description provided for @beautyPresetSoftGlam.
  ///
  /// In en, this message translates to:
  /// **'Soft Glam'**
  String get beautyPresetSoftGlam;

  /// No description provided for @beautyPresetGentleman.
  ///
  /// In en, this message translates to:
  /// **'Gentleman'**
  String get beautyPresetGentleman;

  /// No description provided for @beautyPresetFoxyEyes.
  ///
  /// In en, this message translates to:
  /// **'Foxy Eyes'**
  String get beautyPresetFoxyEyes;

  /// No description provided for @beautyAllFaces.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get beautyAllFaces;

  /// No description provided for @beautyFaceN.
  ///
  /// In en, this message translates to:
  /// **'Face {number}'**
  String beautyFaceN(int number);

  /// No description provided for @beautyDetecting.
  ///
  /// In en, this message translates to:
  /// **'Detecting faces…'**
  String get beautyDetecting;

  /// No description provided for @beautyNoFaces.
  ///
  /// In en, this message translates to:
  /// **'No faces found: only Clarity applies.'**
  String get beautyNoFaces;

  /// No description provided for @beautySaving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get beautySaving;

  /// No description provided for @beautyCompareHint.
  ///
  /// In en, this message translates to:
  /// **'Hold the photo to see the original'**
  String get beautyCompareHint;

  /// No description provided for @beautySaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the edited photo.'**
  String get beautySaveFailed;

  /// No description provided for @beautyAiUnavailable.
  ///
  /// In en, this message translates to:
  /// **'AI retouch isn\'t available on this device.'**
  String get beautyAiUnavailable;

  /// No description provided for @beautyDiscardTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard your edits?'**
  String get beautyDiscardTitle;

  /// No description provided for @beautyDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get beautyDiscard;

  /// No description provided for @beautyPersistTitle.
  ///
  /// In en, this message translates to:
  /// **'Keep beauty between sessions'**
  String get beautyPersistTitle;

  /// No description provided for @beautyPersistHint.
  ///
  /// In en, this message translates to:
  /// **'Off: filters and makeup start clean on every launch.'**
  String get beautyPersistHint;

  /// No description provided for @teleprompterScreenMode.
  ///
  /// In en, this message translates to:
  /// **'Screen mode'**
  String get teleprompterScreenMode;

  /// No description provided for @teleprompterInvertColors.
  ///
  /// In en, this message translates to:
  /// **'Invert colors'**
  String get teleprompterInvertColors;

  /// No description provided for @teleprompterHide.
  ///
  /// In en, this message translates to:
  /// **'Hide teleprompter'**
  String get teleprompterHide;

  /// No description provided for @diagnosticsTitle.
  ///
  /// In en, this message translates to:
  /// **'Diagnostic report'**
  String get diagnosticsTitle;

  /// No description provided for @diagnosticsHint.
  ///
  /// In en, this message translates to:
  /// **'Share the app’s error log to help fix problems.'**
  String get diagnosticsHint;

  /// No description provided for @diagnosticsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No errors recorded.'**
  String get diagnosticsEmpty;

  /// No description provided for @welcomeTitle1.
  ///
  /// In en, this message translates to:
  /// **'Record in fragments'**
  String get welcomeTitle1;

  /// No description provided for @welcomeBody1.
  ///
  /// In en, this message translates to:
  /// **'Hold or tap the button to record. Pause whenever you want and keep going: the fragments join into one video. Tap a fragment to trim, redo or delete it.'**
  String get welcomeBody1;

  /// No description provided for @welcomeTitle2.
  ///
  /// In en, this message translates to:
  /// **'Creator tools'**
  String get welcomeTitle2;

  /// No description provided for @welcomeBody2.
  ///
  /// In en, this message translates to:
  /// **'Filters and backgrounds, beauty, a teleprompter for your script, both cameras at once, hand gestures and reaction videos — all from the camera screen.'**
  String get welcomeBody2;

  /// No description provided for @welcomeTitle3.
  ///
  /// In en, this message translates to:
  /// **'What do you want to make?'**
  String get welcomeTitle3;

  /// No description provided for @welcomeBody3.
  ///
  /// In en, this message translates to:
  /// **'Jump straight into a mode, or just start recording. When you finish: AI subtitles, speed, save or share.'**
  String get welcomeBody3;

  /// No description provided for @welcomeNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get welcomeNext;

  /// No description provided for @quickJustRecord.
  ///
  /// In en, this message translates to:
  /// **'Just record'**
  String get quickJustRecord;

  /// No description provided for @quickTeleprompter.
  ///
  /// In en, this message translates to:
  /// **'Tutorial or speech'**
  String get quickTeleprompter;

  /// No description provided for @quickTeleprompterHint.
  ///
  /// In en, this message translates to:
  /// **'Read your script with the teleprompter.'**
  String get quickTeleprompterHint;

  /// No description provided for @quickReaction.
  ///
  /// In en, this message translates to:
  /// **'React to a video'**
  String get quickReaction;

  /// No description provided for @quickReactionHint.
  ///
  /// In en, this message translates to:
  /// **'Your camera over a gallery video.'**
  String get quickReactionHint;

  /// No description provided for @quickDual.
  ///
  /// In en, this message translates to:
  /// **'Vlog with 2 cameras'**
  String get quickDual;

  /// No description provided for @quickDualHint.
  ///
  /// In en, this message translates to:
  /// **'Front and back at the same time.'**
  String get quickDualHint;

  /// No description provided for @quickGuideTitle.
  ///
  /// In en, this message translates to:
  /// **'Quick guide'**
  String get quickGuideTitle;

  /// No description provided for @quickGuideHint.
  ///
  /// In en, this message translates to:
  /// **'See again how the app works.'**
  String get quickGuideHint;

  /// No description provided for @openSystemSettings.
  ///
  /// In en, this message translates to:
  /// **'Open Settings'**
  String get openSystemSettings;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'es', 'pt'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'pt':
      return AppLocalizationsPt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}

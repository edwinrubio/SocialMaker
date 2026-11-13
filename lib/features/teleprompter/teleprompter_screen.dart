import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../l10n/app_localizations.dart';
import '../recorder/recorder_controller.dart';
import 'teleprompter_overlay.dart';
import 'teleprompter_sheet.dart';

/// The camera-free prompter: the script alone on a solid black (or white)
/// screen, readable from a distance while something else films. Landscape
/// works here (the rest of the app is portrait-only) and the screen stays
/// awake while it is up. The caller suspends and resumes the camera.
class TeleprompterScreen extends StatefulWidget {
  const TeleprompterScreen({super.key, required this.controller});

  final RecorderController controller;

  @override
  State<TeleprompterScreen> createState() => _TeleprompterScreenState();
}

class _TeleprompterScreenState extends State<TeleprompterScreen> {
  RecorderController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.setPrompterScreenActive(true);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    WakelockPlus.enable();
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _c.setPrompterScreenActive(false);
    super.dispose();
  }

  Future<void> _openScripts() => showTeleprompterSheet(context, _c);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final dark = _c.prompterDarkTheme;
        final style = dark ? TeleprompterStyle.dark : TeleprompterStyle.light;
        final onBackground = dark ? Colors.white70 : Colors.black54;
        return Scaffold(
          backgroundColor: dark ? Colors.black : Colors.white,
          body: SafeArea(
            child: Stack(
              fit: StackFit.expand,
              children: [
                TeleprompterOverlay(
                  controller: _c,
                  style: style,
                  onOpenScripts: _openScripts,
                  // Hiding here would leave a blank screen; close leaves.
                  showHideButton: false,
                ),
                Positioned(
                  left: 4,
                  top: 4,
                  child: IconButton(
                    key: const Key('prompter-close'),
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    color: onBackground,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close),
                  ),
                ),
                Positioned(
                  left: 4,
                  bottom: 4,
                  child: IconButton(
                    key: const Key('prompter-theme'),
                    tooltip: l.teleprompterInvertColors,
                    color: onBackground,
                    onPressed: () => _c.setPrompterDarkTheme(!dark),
                    icon: const Icon(Icons.invert_colors),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

/// Photo mode's button: one tap takes the photo right away, even while a
/// gesture countdown runs (the tap ends it and shoots; cancelling stays on
/// the 👌 sign or a tap outside the button). Same footprint as the record
/// button, so the row doesn't move when the mode changes.
class ShutterButton extends StatefulWidget {
  const ShutterButton({
    super.key,
    required this.enabled,
    required this.onCapture,
  });

  /// False while a photo is being written (or the camera isn't ready).
  final bool enabled;
  final VoidCallback onCapture;

  @override
  State<ShutterButton> createState() => _ShutterButtonState();
}

class _ShutterButtonState extends State<ShutterButton> {
  bool _pressed = false;

  bool get _active => widget.enabled;

  void _tap() {
    if (widget.enabled) widget.onCapture();
  }

  void _press(bool pressed) {
    if (_active && pressed != _pressed) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final active = _active;
    return Semantics(
      button: true,
      enabled: active,
      label: l.takePhoto,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onTap: _tap,
        // White disc in a thin white ring; it dips while pressed.
        child: SizedBox.square(
          dimension: 112,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: active ? 0.8 : 0.3),
                    width: 6,
                  ),
                ),
              ),
              AnimatedScale(
                scale: _pressed ? 0.85 : 1,
                duration: const Duration(milliseconds: 100),
                curve: Curves.easeOut,
                child: Container(
                  key: const Key('shutter-button-core'),
                  width: 70,
                  height: 70,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: active ? 1 : 0.4),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

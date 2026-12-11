import 'package:flutter/material.dart';

import '../brand.dart';
import 'tokens.dart';

/// Translucent stadium button over the camera: icon plus label, pink icon
/// while its feature is on.
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
    this.busy = false,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final bool active;

  /// Shows a spinner in place of the icon while the change takes effect.
  final bool busy;
  final String? tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: Tokens.scrim,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Tokens.space4,
            vertical: 10,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                const SizedBox.square(
                  dimension: 20,
                  child: Padding(
                    padding: EdgeInsets.all(2),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                Icon(
                  icon,
                  size: 20,
                  color: active ? Brand.pink : Tokens.textHigh,
                ),
              const SizedBox(width: Tokens.space2),
              Text(
                label,
                style: TextStyle(
                  color: onPressed == null && !busy
                      ? Tokens.textLow
                      : Tokens.textHigh,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final tooltip = this.tooltip;
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}

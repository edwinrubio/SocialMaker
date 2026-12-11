import 'package:flutter/material.dart';

import 'tokens.dart';

/// Bare icon button drawn straight over the camera, kept readable by a
/// small shadow instead of a background.
class ControlButton extends StatelessWidget {
  const ControlButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = Tokens.textHigh,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: 32,
      color: color,
      disabledColor: Colors.white30,
      icon: Icon(icon, shadows: Tokens.textShadows),
    );
  }
}

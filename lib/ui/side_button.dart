import 'package:flutter/material.dart';

import '../brand.dart';
import 'tokens.dart';

/// Round side-column button over the camera: icon in a dark circle with a
/// small label below; pink when its feature is on.
class SideButton extends StatelessWidget {
  const SideButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 32,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Tokens.scrim,
                border: Border.all(
                  color: active ? Brand.pink : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Icon(icon, size: 24, color: Tokens.textHigh),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: active ? Brand.pink : Tokens.textHigh,
                shadows: const [Shadow(blurRadius: 4)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

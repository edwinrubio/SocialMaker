import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

/// What the user picked on the welcome guide's last step.
enum WelcomeAction { teleprompter, reaction, dual }

/// Three-step first-run guide: fragments, tools, and quick-start modes.
/// Resolves to the mode the user picked, or null to just record.
Future<WelcomeAction?> showWelcomeSheet(
  BuildContext context, {
  required bool dualSupported,
}) {
  return showModalBottomSheet<WelcomeAction>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _WelcomeSheet(dualSupported: dualSupported),
  );
}

class _WelcomeSheet extends StatefulWidget {
  const _WelcomeSheet({required this.dualSupported});

  final bool dualSupported;

  @override
  State<_WelcomeSheet> createState() => _WelcomeSheetState();
}

class _WelcomeSheetState extends State<_WelcomeSheet> {
  int _step = 0;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final (icon, title, body) = switch (_step) {
      0 => (Icons.fiber_manual_record, l.welcomeTitle1, l.welcomeBody1),
      1 => (Icons.auto_awesome, l.welcomeTitle2, l.welcomeBody2),
      _ => (Icons.rocket_launch_outlined, l.welcomeTitle3, l.welcomeBody3),
    };
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(icon, size: 40, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                body,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              if (_step == 2) ...[
                _ModeCard(
                  key: const Key('quick-teleprompter'),
                  icon: Icons.subject,
                  title: l.quickTeleprompter,
                  hint: l.quickTeleprompterHint,
                  onTap: () =>
                      Navigator.pop(context, WelcomeAction.teleprompter),
                ),
                _ModeCard(
                  key: const Key('quick-reaction'),
                  icon: Icons.video_camera_front_outlined,
                  title: l.quickReaction,
                  hint: l.quickReactionHint,
                  onTap: () => Navigator.pop(context, WelcomeAction.reaction),
                ),
                if (widget.dualSupported)
                  _ModeCard(
                    key: const Key('quick-dual'),
                    icon: Icons.picture_in_picture_alt_outlined,
                    title: l.quickDual,
                    hint: l.quickDualHint,
                    onTap: () => Navigator.pop(context, WelcomeAction.dual),
                  ),
                const SizedBox(height: 8),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < 3; i++)
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.symmetric(
                        horizontal: 3,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i == _step
                            ? theme.colorScheme.primary
                            : Colors.white24,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              FilledButton(
                key: const Key('welcome-next'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _step < 2
                    ? () => setState(() => _step++)
                    : () => Navigator.pop(context),
                child: Text(_step < 2 ? l.welcomeNext : l.quickJustRecord),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One tappable quick-start mode on the guide's last step.
class _ModeCard extends StatelessWidget {
  const _ModeCard({
    super.key,
    required this.icon,
    required this.title,
    required this.hint,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: Colors.white10,
      child: ListTile(
        leading: Icon(icon, color: theme.colorScheme.primary),
        title: Text(title),
        subtitle: Text(
          hint,
          style: theme.textTheme.bodySmall?.copyWith(color: Colors.white60),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

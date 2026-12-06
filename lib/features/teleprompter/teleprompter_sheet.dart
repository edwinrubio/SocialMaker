import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../recorder/recorder_controller.dart';
import 'script.dart';

/// Turns the teleprompter on or off and picks what it shows: a quick pasted
/// text (kept only until the app closes) or one of the saved scripts, which
/// can also be created, edited and deleted here.
Future<void> showTeleprompterSheet(
  BuildContext context,
  RecorderController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xEE161616),
    showDragHandle: true,
    builder: (_) => _TeleprompterSheet(controller: controller),
  );
}

/// What the script editor resolves to.
typedef ScriptDraft = ({String name, String text});

/// Edits a script's name and text; with [quick], only the text (a quick
/// script has no name). Resolves to the result, or null if cancelled.
Future<ScriptDraft?> showScriptEditor(
  BuildContext context, {
  String name = '',
  String text = '',
  bool quick = false,
}) {
  return showModalBottomSheet<ScriptDraft>(
    context: context,
    isScrollControlled: true,
    // Full width in landscape too (Material caps sheets at 640 px).
    constraints: const BoxConstraints(),
    backgroundColor: const Color(0xFF161616),
    showDragHandle: MediaQuery.orientationOf(context) == Orientation.portrait,
    builder: (_) => _ScriptEditor(name: name, text: text, quick: quick),
  );
}

class _TeleprompterSheet extends StatelessWidget {
  const _TeleprompterSheet({required this.controller});

  final RecorderController controller;

  /// Choosing a script also turns the teleprompter on: that is what the
  /// user is here for.
  Future<void> _enable() async {
    if (!controller.teleprompterEnabled) {
      await controller.setTeleprompterEnabled(true);
    }
  }

  /// Opens the quick editor with whatever text is on the clipboard (that is
  /// what "paste" means), or the current quick text when there is none.
  Future<void> _editQuick(BuildContext context) async {
    String? copied;
    try {
      copied = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (e) {
      debugPrint('reading the clipboard failed: $e');
    }
    if (!context.mounted) return;
    final draft = await showScriptEditor(
      context,
      text: copied != null && copied.trim().isNotEmpty
          ? copied
          : controller.quickScriptText ?? '',
      quick: true,
    );
    if (draft == null) return;
    await controller.setQuickScript(draft.text);
    await _enable();
  }

  Future<void> _edit(BuildContext context, [Script? script]) async {
    final draft = await showScriptEditor(
      context,
      name: script?.name ?? '',
      text: script?.text ?? '',
    );
    if (draft == null) return;
    await controller.saveScript(
      id: script?.id,
      name: draft.name,
      text: draft.text,
    );
    await _enable();
  }

  Future<void> _select(Script script) async {
    await controller.selectScript(script.id);
    await _enable();
  }

  Future<void> _delete(BuildContext context, Script script) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.teleprompterDeleteConfirm(script.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.cancel),
          ),
          FilledButton(
            key: const Key('confirm-delete-script'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.delete),
          ),
        ],
      ),
    );
    if (confirmed == true) await controller.deleteScript(script.id);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final hint = theme.textTheme.bodySmall?.copyWith(color: Colors.white60);
    final selectedColor = theme.colorScheme.primary;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final selected = c.selectedScriptId;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.teleprompter, style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(l.teleprompterHint, style: hint),
                  SwitchListTile(
                    key: const Key('teleprompter-enabled'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(l.teleprompterEnable),
                    value: c.teleprompterEnabled,
                    onChanged: c.setTeleprompterEnabled,
                  ),
                  if (c.activeScriptText == null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(l.teleprompterNoScript, style: hint),
                    ),
                  ListTile(
                    key: const Key('teleprompter-quick'),
                    contentPadding: EdgeInsets.zero,
                    selected: selected == '',
                    selectedColor: selectedColor,
                    leading: const Icon(Icons.hourglass_empty),
                    title: Text(l.teleprompterQuickPaste),
                    subtitle: Text(
                      l.teleprompterQuickHint,
                      style: hint?.copyWith(fontStyle: FontStyle.italic),
                    ),
                    trailing: selected == ''
                        ? Icon(Icons.check, color: selectedColor)
                        : const Icon(Icons.content_paste),
                    onTap: () => _editQuick(context),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    l.teleprompterScripts,
                    style: theme.textTheme.titleSmall,
                  ),
                  for (final script in c.scripts)
                    ListTile(
                      key: Key('script-${script.id}'),
                      contentPadding: EdgeInsets.zero,
                      selected: selected == script.id,
                      selectedColor: selectedColor,
                      leading: Icon(
                        selected == script.id
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                      ),
                      title: Text(script.name),
                      subtitle: Text(
                        script.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: hint,
                      ),
                      onTap: () => _select(script),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: Key('edit-script-${script.id}'),
                            tooltip: l.editText,
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => _edit(context, script),
                          ),
                          IconButton(
                            key: Key('delete-script-${script.id}'),
                            tooltip: l.delete,
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _delete(context, script),
                          ),
                        ],
                      ),
                    ),
                  ListTile(
                    key: const Key('teleprompter-new'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.add),
                    title: Text(l.teleprompterNewScript),
                    onTap: () => _edit(context),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ScriptEditor extends StatefulWidget {
  const _ScriptEditor({
    required this.name,
    required this.text,
    required this.quick,
  });

  final String name;
  final String text;
  final bool quick;

  @override
  State<_ScriptEditor> createState() => _ScriptEditorState();
}

class _ScriptEditorState extends State<_ScriptEditor> {
  /// Below this much screen height (keyboard ignored) the editor goes
  /// compact: phones in landscape. It must not depend on the keyboard, or
  /// the keyboard coming up would switch layouts and close itself again.
  static const _compactHeight = 500.0;

  /// Room left above a compact editor so the sheet never reaches the top.
  static const _compactTopGap = 8.0;

  late final _name = TextEditingController(text: widget.name);
  late final _text = TextEditingController(text: widget.text);
  final _textFocus = FocusNode();

  // Keep the fields (and their focus) when the layout switches, e.g. on a
  // rotation with the keyboard up.
  final _textKey = GlobalKey();
  final _nameKey = GlobalKey();

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  /// Empties the text in one tap; nothing is lost until Save.
  void _clear() {
    _text.clear();
    _textFocus.requestFocus();
  }

  /// A script saved without a name is called by its first line.
  static String _nameFrom(String text) {
    final line = text.trim().split('\n').first.trim();
    return line.length <= 30 ? line : '${line.substring(0, 30)}…';
  }

  void _save() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final name = _name.text.trim();
    Navigator.pop<ScriptDraft>(context, (
      name: widget.quick || name.isNotEmpty ? name : _nameFrom(text),
      text: text,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    // What is left above the keyboard, minus the status bar. The sheet route
    // strips the top padding from MediaQuery, so it is read from the view.
    final view = View.of(context);
    final statusBar = view.padding.top / view.devicePixelRatio;
    final screen = media.size.height - statusBar;
    final available = screen - keyboard;
    // Landscape leaves a strip above the keyboard: the field fills it and
    // the buttons move up next to the title.
    final compact = screen < _compactHeight;
    final clear = ListenableBuilder(
      listenable: _text,
      builder: (context, _) => IconButton(
        key: const Key('script-clear'),
        tooltip: l.teleprompterClearText,
        icon: const Icon(Icons.delete_sweep_outlined),
        onPressed: _text.text.isEmpty ? null : _clear,
      ),
    );
    final actions = [
      TextButton(
        key: const Key('script-cancel'),
        onPressed: () => Navigator.pop(context),
        child: Text(l.cancel),
      ),
      const SizedBox(width: 8),
      ListenableBuilder(
        listenable: _text,
        builder: (context, _) => FilledButton(
          key: const Key('script-save'),
          onPressed: _text.text.trim().isEmpty ? null : _save,
          child: Text(l.teleprompterSave),
        ),
      ),
    ];
    final field = KeyedSubtree(
      key: _textKey,
      child: TextField(
        key: const Key('script-text'),
        controller: _text,
        focusNode: _textFocus,
        autofocus: widget.quick,
        minLines: compact ? null : 6,
        maxLines: null,
        expands: compact,
        textAlignVertical: TextAlignVertical.top,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: compact ? null : l.teleprompterScriptText,
          hintText: compact ? l.teleprompterScriptText : null,
          alignLabelWithHint: true,
          filled: true,
          border: const OutlineInputBorder(),
          isDense: compact,
        ),
      ),
    );
    final name = KeyedSubtree(
      key: _nameKey,
      child: TextField(
        key: const Key('script-name'),
        controller: _name,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: l.teleprompterScriptName,
          filled: true,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: SafeArea(
        child: compact
            ? SizedBox(
                height: available - _compactTopGap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          if (widget.quick) ...[
                            const Icon(Icons.hourglass_empty, size: 20),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: widget.quick
                                ? Text(
                                    l.teleprompterQuickPaste,
                                    style: theme.textTheme.titleMedium,
                                    overflow: TextOverflow.ellipsis,
                                  )
                                : name,
                          ),
                          clear,
                          ...actions,
                        ],
                      ),
                      const SizedBox(height: 8),
                      Expanded(child: field),
                    ],
                  ),
                ),
              )
            : ConstrainedBox(
                constraints: BoxConstraints(maxHeight: available * 0.95),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          if (widget.quick) ...[
                            const Icon(Icons.hourglass_empty, size: 20),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(
                              widget.quick
                                  ? l.teleprompterQuickPaste
                                  : l.teleprompterScriptText,
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                          clear,
                        ],
                      ),
                      if (widget.quick)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            l.teleprompterQuickHint,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: Colors.white60,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      if (!widget.quick) ...[name, const SizedBox(height: 12)],
                      Flexible(child: field),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: actions,
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

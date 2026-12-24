import 'dart:io';

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/app_localizations.dart';
import '../beauty/beauty_editor_screen.dart';
import 'photo_decision.dart';
import 'photo_revisions.dart';

/// Shows the photos of the photo strip full screen, starting at
/// [PhotoPreviewScreen.initialIndex]; swiping pages between them. The photo
/// on screen can be saved to the gallery, shared or deleted.
///
/// Photos stay in the app's photos folder (and in the strip) until the user
/// deletes them, so closing this screen keeps them. Delete pops
/// [DeletePhoto] with the photo on screen; the caller removes the files.
/// Closing pops null. The beauty editor rewrites the photo on screen in
/// place, so it keeps its path and its place in the strip.
class PhotoPreviewScreen extends StatefulWidget {
  const PhotoPreviewScreen({
    super.key,
    required this.photos,
    required this.initialIndex,
    this.saveImage,
    this.shareImage,
    this.openBeautyEditor,
  }) : assert(initialIndex >= 0 && initialIndex < photos.length);

  final List<CapturedPhoto> photos;
  final int initialIndex;

  /// Injected by tests; [Gal.putImage] otherwise.
  @visibleForTesting
  final Future<void> Function(String path)? saveImage;

  /// Injected by tests; the system share sheet otherwise.
  @visibleForTesting
  final Future<void> Function(String path, Rect? origin)? shareImage;

  /// Injected by tests; pushes [BeautyEditorScreen] otherwise. Completes
  /// with true when the photo was edited.
  @visibleForTesting
  final Future<bool?> Function(BuildContext context, CapturedPhoto photo)?
  openBeautyEditor;

  @override
  State<PhotoPreviewScreen> createState() => _PhotoPreviewScreenState();
}

class _PhotoPreviewScreenState extends State<PhotoPreviewScreen> {
  bool _busy = false;

  late final _pages = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  CapturedPhoto get _photo => widget.photos[_index];

  /// Paths saved during this visit: their button shows they already are.
  final Set<String> _saved = {};

  AppLocalizations get _l => AppLocalizations.of(context);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on PlatformException catch (e) {
      debugPrint('photo share/save failed: ${e.message}');
      _snack(_l.errorGeneric);
    } on GalException catch (e) {
      debugPrint('photo save failed: ${e.type.message}');
      _snack(_l.photoSaveFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run(() async {
    final path = _photo.path;
    await (widget.saveImage ?? Gal.putImage)(path);
    // No snackbar on success: it would cover the buttons while the user
    // saves the next photos; the button itself turns into "Saved ✓".
    if (mounted) setState(() => _saved.add(path));
  });

  Future<void> _share() => _run(() async {
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    await (widget.shareImage ?? _systemShare)(_photo.path, origin);
  });

  Future<void> _beauty() async {
    setState(() => _busy = true);
    try {
      final edited = await (widget.openBeautyEditor ?? _pushEditor)(
        context,
        _photo,
      );
      // The editor already evicted the cached decodes; rebuilding resolves
      // the rewritten file.
      if (edited == true && mounted) setState(() => _saved.remove(_photo.path));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static Future<bool?> _pushEditor(BuildContext context, CapturedPhoto photo) =>
      Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => BeautyEditorScreen(photo: photo)),
      );

  static Future<void> _systemShare(String path, Rect? origin) =>
      SharePlus.instance.share(
        ShareParams(
          files: [XFile(path, mimeType: 'image/jpeg')],
          sharePositionOrigin: origin,
        ),
      );

  /// Long labels (Portuguese) shrink instead of overflowing on small phones.
  static Widget _fit(Widget label) =>
      FittedBox(fit: BoxFit.scaleDown, child: label);

  void _snack(String message) {
    if (!mounted) return;
    // Floating and short, so it never sits on the action buttons.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    final ready = !_busy;
    final saved = _saved.contains(_photo.path);
    // Deleting mid save/share would remove the file while it is still being
    // read, so the screen cannot pop while busy.
    return PopScope(
      canPop: ready,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          leading: IconButton(
            key: const Key('photo-close'),
            icon: const Icon(Icons.close),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: ready ? () => Navigator.pop(context) : null,
          ),
          title: Text(
            widget.photos.length == 1 ? l.modePhoto : l.photoLabel(_index + 1),
          ),
          actions: [
            IconButton(
              key: const Key('photo-beauty'),
              icon: const Icon(Icons.auto_fix_high),
              tooltip: l.beautyEdit,
              onPressed: ready ? _beauty : null,
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: PageView.builder(
                key: const Key('photo-pages'),
                controller: _pages,
                // The photo on screen is the one being saved or shared.
                physics: ready ? null : const NeverScrollableScrollPhysics(),
                itemCount: widget.photos.length,
                onPageChanged: (index) => setState(() => _index = index),
                itemBuilder: (context, index) {
                  final path = widget.photos[index].path;
                  return Center(
                    child: ListenableBuilder(
                      listenable: PhotoRevisions.instance,
                      // A new Image state per edit: the old one would keep
                      // the frame it already resolved.
                      builder: (context, _) => KeyedSubtree(
                        key: ValueKey(PhotoRevisions.instance.of(path)),
                        child: Image.file(
                          File(path),
                          key: ValueKey('photo-preview-$path'),
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.broken_image_outlined,
                            size: 64,
                            color: Colors.white38,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('photo-delete'),
                        onPressed: ready
                            ? () => Navigator.pop(context, DeletePhoto(_photo))
                            : null,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        icon: const Icon(Icons.delete_outline),
                        label: _fit(Text(l.photoDelete)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('photo-share'),
                        onPressed: ready ? _share : null,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        icon: const Icon(Icons.ios_share),
                        label: _fit(Text(l.photoShare)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('photo-save'),
                        onPressed: ready && !saved ? _save : null,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        icon: _busy
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(saved ? Icons.check : Icons.download),
                        label: _fit(Text(saved ? l.saved : l.photoSave)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

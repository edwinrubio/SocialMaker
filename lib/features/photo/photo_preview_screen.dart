import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';

import '../../brand.dart';
import '../../l10n/app_localizations.dart';
import 'photo_decision.dart';

/// Shows a photo from the photo strip, to save it to the gallery, share it
/// or delete it.
///
/// The photo stays in the app's photos folder (and in the strip) until the
/// user deletes it, so closing this screen keeps it. Delete pops
/// [DeletePhoto]; the caller removes the files. Closing pops null.
class PhotoPreviewScreen extends StatefulWidget {
  const PhotoPreviewScreen({
    super.key,
    required this.path,
    this.saveImage,
    this.shareImage,
  });

  final String path;

  /// Injected by tests; [Gal.putImage] otherwise.
  @visibleForTesting
  final Future<void> Function(String path)? saveImage;

  /// Injected by tests; the system share sheet otherwise.
  @visibleForTesting
  final Future<void> Function(String path, Rect? origin)? shareImage;

  @override
  State<PhotoPreviewScreen> createState() => _PhotoPreviewScreenState();
}

class _PhotoPreviewScreenState extends State<PhotoPreviewScreen> {
  bool _busy = false;

  /// Only for this visit: the button shows the photo is already saved.
  bool _saved = false;

  AppLocalizations get _l => AppLocalizations.of(context);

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
    await (widget.saveImage ?? Gal.putImage)(widget.path);
    if (mounted) setState(() => _saved = true);
    _snack(_l.photoSaved);
  });

  Future<void> _share() => _run(() async {
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    await (widget.shareImage ?? _systemShare)(widget.path, origin);
  });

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
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    final ready = !_busy;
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
          title: Text(l.modePhoto),
        ),
        body: Column(
          children: [
            Expanded(
              child: Center(
                child: Image.file(
                  File(widget.path),
                  key: const Key('photo-preview'),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    size: 64,
                    color: Colors.white38,
                  ),
                ),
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
                            ? () => Navigator.pop(context, const DeletePhoto())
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
                        onPressed: ready && !_saved ? _save : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: Brand.pink,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        icon: _busy
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(_saved ? Icons.check : Icons.download),
                        label: _fit(Text(_saved ? l.saved : l.photoSave)),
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

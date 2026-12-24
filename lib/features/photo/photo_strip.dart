import 'dart:io';

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';

import '../../ui/tokens.dart';

import '../../brand.dart';
import '../../l10n/app_localizations.dart';
import 'photo_revisions.dart';

/// Thumbnails of the photos taken and not saved or deleted yet, shown under
/// the camera preview in photo mode. Tapping one opens it.
class PhotoStrip extends StatelessWidget {
  const PhotoStrip({
    super.key,
    required this.photos,
    required this.selectedIndex,
    required this.onTap,
    this.onDelete,
    this.isProcessing,
  });

  final List<CapturedPhoto> photos;
  final int? selectedIndex;
  final ValueChanged<int> onTap;

  /// Shows a small ✕ on each thumbnail that deletes that photo; hidden
  /// when null (while recording or processing).
  final ValueChanged<int>? onDelete;

  /// True while a beauty look is still being applied to that photo's file
  /// (a spinner covers its number meanwhile).
  final bool Function(String path)? isProcessing;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 76,
      decoration: BoxDecoration(
        color: Colors.black38,
        borderRadius: BorderRadius.circular(16),
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(8),
        itemCount: photos.length,
        itemBuilder: (context, index) => Padding(
          key: ValueKey(photos[index].path),
          padding: EdgeInsets.only(right: index == photos.length - 1 ? 0 : 8),
          child: _Thumbnail(
            photo: photos[index],
            number: index + 1,
            selected: index == selectedIndex,
            processing: isProcessing?.call(photos[index].path) ?? false,
            onTap: () => onTap(index),
            onDelete: onDelete == null ? null : () => onDelete!(index),
          ),
        ),
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    required this.photo,
    required this.number,
    required this.selected,
    required this.processing,
    required this.onTap,
    required this.onDelete,
  });

  final CapturedPhoto photo;
  final int number;
  final bool selected;
  final bool processing;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // A new tile grows in; existing ones keep their state (keyed by path),
    // so the animation runs only once per photo.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.6, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: Semantics(
        button: true,
        selected: selected,
        label: l.photoLabel(number),
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 45,
            height: 60,
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: selected ? Brand.pink : Colors.transparent,
                width: 2.5,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Rebuilt from scratch when the beauty editor rewrites
                  // the photo (same path, new pixels).
                  ListenableBuilder(
                    listenable: PhotoRevisions.instance,
                    builder: (context, _) => Image.file(
                      File(photo.thumbnailPath ?? photo.path),
                      key: ValueKey(PhotoRevisions.instance.of(photo.path)),
                      fit: BoxFit.cover,
                      cacheWidth: PhotoRevisions.thumbnailCacheWidth,
                      errorBuilder: (_, _, _) =>
                          const ColoredBox(color: Colors.white24),
                    ),
                  ),
                  if (selected) const ColoredBox(color: Tokens.selectedTint),
                  Center(
                    child: processing
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            '$number',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              shadows: [Shadow(blurRadius: 4)],
                            ),
                          ),
                  ),
                  if (onDelete != null && !processing)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Semantics(
                        button: true,
                        label: l.deletePhotoLabel(number),
                        child: GestureDetector(
                          key: ValueKey('delete-photo-$number'),
                          behavior: HitTestBehavior.opaque,
                          onTap: onDelete,
                          child: const Padding(
                            padding: EdgeInsets.all(2),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              child: Padding(
                                padding: EdgeInsets.all(2),
                                child: Icon(Icons.close, size: 12),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

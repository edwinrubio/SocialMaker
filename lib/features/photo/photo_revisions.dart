import 'dart:io';

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/widgets.dart';

/// Tracks photos edited in place (same path, new pixels).
///
/// An `Image` widget keeps showing the frame it already resolved even after
/// its file changes, so widgets that show a photo key their image by
/// [of] and rebuild on [markEdited], which also drops the cached decodes.
class PhotoRevisions extends ChangeNotifier {
  PhotoRevisions._();

  static final instance = PhotoRevisions._();

  /// `cacheWidth` of the photo strip thumbnails: their cache key includes it.
  static const thumbnailCacheWidth = 120;

  final Map<String, int> _revisions = {};

  /// Bumped every time the photo at [path] is rewritten.
  int of(String path) => _revisions[path] ?? 0;

  /// Evicts every cached decode of [photo] (full image and thumbnail) and
  /// notifies listeners so they resolve the files again.
  Future<void> markEdited(CapturedPhoto photo) async {
    final thumb = photo.thumbnailPath;
    try {
      await FileImage(File(photo.path)).evict();
      if (thumb != null) await FileImage(File(thumb)).evict();
      await ResizeImage(
        FileImage(File(thumb ?? photo.path)),
        width: thumbnailCacheWidth,
      ).evict();
    } finally {
      // Even with a stale cache entry left, new Image states read again.
      _revisions[photo.path] = of(photo.path) + 1;
      notifyListeners();
    }
  }
}

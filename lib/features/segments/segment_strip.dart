import 'dart:io';

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';

import '../../ui/tokens.dart';

import '../../brand.dart';
import '../../l10n/app_localizations.dart';

/// Thumbnails of the recorded fragments, shown under the camera preview.
/// A long press picks one up to drag it to another place.
class SegmentStrip extends StatelessWidget {
  const SegmentStrip({
    super.key,
    required this.segments,
    required this.selectedIndex,
    required this.onTap,
    this.onDelete,
    this.onReorder,
    this.replacingIndex,
    this.progressOf,
  });

  final List<RecordedSegment> segments;
  final int? selectedIndex;
  final ValueChanged<int> onTap;

  /// Shows a small ✕ on each thumbnail that deletes that fragment; hidden
  /// when null (while recording or processing).
  final ValueChanged<int>? onDelete;

  /// 0..1 while the beauty effects are being rendered into that segment's
  /// file (a progress ring covers its number), or null when idle.
  final double? Function(String path)? progressOf;

  /// Gets the fragment's old and new index; null while fragments can't
  /// move (e.g. recording).
  final ReorderCallback? onReorder;

  /// Fragment the next recording replaces, outlined in orange.
  final int? replacingIndex;

  @override
  Widget build(BuildContext context) {
    final onReorder = this.onReorder;
    return Container(
      height: 76,
      decoration: BoxDecoration(
        color: Colors.black38,
        borderRadius: BorderRadius.circular(16),
      ),
      child: ReorderableListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(8),
        buildDefaultDragHandles: onReorder != null,
        onReorderItem: onReorder ?? (_, _) {},
        proxyDecorator: (child, _, animation) => ScaleTransition(
          scale: Tween(begin: 1.0, end: 1.12).animate(animation),
          child: Material(color: Colors.transparent, child: child),
        ),
        itemCount: segments.length,
        itemBuilder: (context, index) => Padding(
          key: ValueKey(segments[index].path),
          padding: EdgeInsets.only(right: index == segments.length - 1 ? 0 : 8),
          child: _Thumbnail(
            segment: segments[index],
            number: index + 1,
            selected: index == selectedIndex,
            replacing: index == replacingIndex,
            progress: progressOf?.call(segments[index].path),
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
    required this.segment,
    required this.number,
    required this.selected,
    required this.replacing,
    required this.progress,
    required this.onTap,
    required this.onDelete,
  });

  final RecordedSegment segment;
  final int number;
  final bool selected;
  final bool replacing;
  final double? progress;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final thumbnail = segment.thumbnailPath;
    final label = l.segmentLabel(number);
    return Semantics(
      button: true,
      selected: selected,
      label: replacing ? l.segmentReplacing(label) : label,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 45,
          height: 60,
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: replacing
                  ? Brand.orange
                  : selected
                  ? Brand.pink
                  : Colors.transparent,
              width: 2.5,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (thumbnail != null)
                  Image.file(File(thumbnail), fit: BoxFit.cover)
                else
                  const ColoredBox(color: Colors.white24),
                if (selected) const ColoredBox(color: Tokens.selectedTint),
                if (replacing) const ColoredBox(color: Tokens.replacingTint),
                Center(
                  child: progress != null
                      ? SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            value: progress,
                            strokeWidth: 2.5,
                            color: Brand.pink,
                            backgroundColor: Colors.white24,
                          ),
                        )
                      : replacing
                      ? const Icon(Icons.autorenew, size: 22)
                      : Text(
                          '$number',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            shadows: [Shadow(blurRadius: 4)],
                          ),
                        ),
                ),
                // Hidden while the segment is being replaced or retouched:
                // deleting it mid-write would race the file.
                if (onDelete != null && !replacing && progress == null)
                  Positioned(
                    top: 0,
                    right: 0,
                    child: Semantics(
                      button: true,
                      label: l.deleteSegmentLabel(number),
                      child: GestureDetector(
                        key: ValueKey('delete-segment-$number'),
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
    );
  }
}

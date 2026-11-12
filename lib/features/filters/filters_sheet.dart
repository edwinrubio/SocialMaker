import 'package:beauty_engine/beauty_engine.dart' show kCatalog, kPresets;
import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../brand.dart';
import '../../l10n/app_localizations.dart';
import '../beauty/beauty_labels.dart';

/// Chosen background: a type plus the file for image/video backgrounds.
typedef BackgroundChoice = ({BackgroundType type, String? path});

/// TikTok-style filter panel. Choices apply immediately while the panel stays
/// open over the live preview.
Future<void> showFiltersSheet(
  BuildContext context, {
  required BackgroundType current,
  required Future<void> Function(BackgroundChoice choice) onBackground,
  required double blurStrength,
  required SliderValueCallback onBlurStrength,
  required double beautySmoothing,
  required SliderValueCallback onBeautySmoothing,
  required double beautyBrightness,
  required SliderValueCallback onBeautyBrightness,
  required String beautyLook,
  required Future<void> Function(String name) onBeautyLook,
  required Map<String, double> beautyPhotoParams,
  required BeautyParamCallback onBeautyPhotoParam,
  required Future<void> Function() onBeautyReset,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xEE161616),
    barrierColor: Colors.transparent,
    showDragHandle: true,
    builder: (_) => _FiltersSheet(
      current: current,
      onBackground: onBackground,
      blurStrength: blurStrength,
      onBlurStrength: onBlurStrength,
      beautySmoothing: beautySmoothing,
      onBeautySmoothing: onBeautySmoothing,
      beautyBrightness: beautyBrightness,
      onBeautyBrightness: onBeautyBrightness,
      beautyLook: beautyLook,
      onBeautyLook: onBeautyLook,
      beautyPhotoParams: beautyPhotoParams,
      onBeautyPhotoParam: onBeautyPhotoParam,
      onBeautyReset: onBeautyReset,
    ),
  );
}

/// Called while a slider moves, and with [done] when released.
typedef SliderValueCallback = Future<void> Function(double value, {bool done});

/// Like [SliderValueCallback], for one engine slider (photo capture).
typedef BeautyParamCallback =
    Future<void> Function(String key, double value, {bool done});

enum _Category { backgrounds, beauty }

class _FiltersSheet extends StatefulWidget {
  const _FiltersSheet({
    required this.current,
    required this.onBackground,
    required this.blurStrength,
    required this.onBlurStrength,
    required this.beautySmoothing,
    required this.onBeautySmoothing,
    required this.beautyBrightness,
    required this.onBeautyBrightness,
    required this.beautyLook,
    required this.onBeautyLook,
    required this.beautyPhotoParams,
    required this.onBeautyPhotoParam,
    required this.onBeautyReset,
  });

  final BackgroundType current;
  final Future<void> Function(BackgroundChoice choice) onBackground;
  final double blurStrength;
  final SliderValueCallback onBlurStrength;
  final double beautySmoothing;
  final SliderValueCallback onBeautySmoothing;
  final double beautyBrightness;
  final SliderValueCallback onBeautyBrightness;
  final String beautyLook;
  final Future<void> Function(String name) onBeautyLook;
  final Map<String, double> beautyPhotoParams;
  final BeautyParamCallback onBeautyPhotoParam;
  final Future<void> Function() onBeautyReset;

  @override
  State<_FiltersSheet> createState() => _FiltersSheetState();
}

class _FiltersSheetState extends State<_FiltersSheet> {
  late BackgroundType _selected = widget.current;
  late double _blurStrength = widget.blurStrength;
  late double _beautySmoothing = widget.beautySmoothing;
  late double _beautyBrightness = widget.beautyBrightness;
  late String _beautyLook = widget.beautyLook;
  late final Map<String, double> _photoParams = Map.of(
    widget.beautyPhotoParams,
  );
  String _group = kCatalog.first.key;
  late String _selectedKey = kCatalog.first.items.first.key;
  var _category = _Category.backgrounds;
  bool _applying = false;

  Future<void> _choose(BackgroundType type) async {
    String? path;
    if (type == BackgroundType.image || type == BackgroundType.video) {
      final picker = ImagePicker();
      final file = type == BackgroundType.image
          ? await picker.pickImage(source: ImageSource.gallery)
          : await picker.pickVideo(source: ImageSource.gallery);
      if (file == null) return;
      path = file.path;
    }
    setState(() => _applying = true);
    try {
      await widget.onBackground((type: type, path: path));
      if (mounted) setState(() => _selected = type);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SafeArea(
      // The beauty category grew past small screens: the sheet scrolls.
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(l.filters, style: Theme.of(context).textTheme.titleLarge),
                const Spacer(),
                if (_applying)
                  const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (category, label) in [
                    (_Category.backgrounds, l.backgrounds),
                    (_Category.beauty, l.beauty),
                  ]) ...[
                    ChoiceChip(
                      label: Text(label),
                      selected: _category == category,
                      onSelected: (_) => setState(() => _category = category),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            ...switch (_category) {
              _Category.backgrounds => _backgrounds(l),
              _Category.beauty => _beauty(l),
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _backgrounds(AppLocalizations l) => [
    Text(
      l.filtersHint,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Colors.white60),
    ),
    const SizedBox(height: 12),
    Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        for (final (type, icon, label) in [
          (BackgroundType.none, Icons.block, l.backgroundNone),
          (BackgroundType.image, Icons.image_outlined, l.backgroundPhoto),
          (BackgroundType.video, Icons.movie_outlined, l.backgroundVideo),
          (BackgroundType.blur, Icons.blur_on, l.backgroundBlur),
        ])
          _FilterOption(
            icon: icon,
            label: label,
            selected: _selected == type,
            onTap: _applying ? null : () => _choose(type),
          ),
      ],
    ),
    if (_selected == BackgroundType.blur) ...[
      const SizedBox(height: 16),
      Row(
        children: [
          const Icon(Icons.blur_linear, size: 20),
          Expanded(
            child: Slider(
              key: const Key('blur-strength'),
              value: _blurStrength,
              activeColor: Brand.pink,
              semanticFormatterCallback: (v) => l.blurAmount((v * 100).round()),
              onChanged: (value) {
                setState(() => _blurStrength = value);
                widget.onBlurStrength(value);
              },
              onChangeEnd: (value) => widget.onBlurStrength(value, done: true),
            ),
          ),
          const Icon(Icons.blur_on, size: 24),
        ],
      ),
    ],
  ];

  List<Widget> _beauty(AppLocalizations l) => [
    Row(
      children: [
        Expanded(
          child: Text(
            l.beautyHint,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Colors.white60),
          ),
        ),
        TextButton(
          key: const Key('beauty-reset'),
          onPressed:
              _beautySmoothing == 0 &&
                  _beautyBrightness == 0 &&
                  _beautyLook.isEmpty &&
                  _photoParams.isEmpty
              ? null
              : () {
                  setState(() {
                    _beautySmoothing = 0;
                    _beautyBrightness = 0;
                    _beautyLook = '';
                    _photoParams.clear();
                  });
                  widget.onBeautyReset();
                },
          child: Text(l.beautyReset),
        ),
      ],
    ),
    const SizedBox(height: 8),
    _BeautySlider(
      key: const Key('beauty-smoothing'),
      icon: Icons.face_retouching_natural,
      label: l.beautySmoothing,
      value: _beautySmoothing,
      onChanged: (value) {
        setState(() => _beautySmoothing = value);
        widget.onBeautySmoothing(value);
      },
      onChangeEnd: (value) => widget.onBeautySmoothing(value, done: true),
    ),
    _BeautySlider(
      key: const Key('beauty-brightness'),
      icon: Icons.wb_sunny_outlined,
      label: l.beautyBrightness,
      value: _beautyBrightness,
      onChanged: (value) {
        setState(() => _beautyBrightness = value);
        widget.onBeautyBrightness(value);
      },
      onChangeEnd: (value) => widget.onBeautyBrightness(value, done: true),
    ),
    const SizedBox(height: 12),
    Text(
      l.beautyLookHint,
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: Colors.white60),
    ),
    const SizedBox(height: 8),
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final group in kCatalog) ...[
            ChoiceChip(
              key: Key('beauty-group-${group.key}'),
              label: Text(beautyGroupLabel(l, group.key)),
              selected: _group == group.key,
              onSelected: (_) => setState(() {
                _group = group.key;
                _selectedKey = group.items.first.key;
              }),
            ),
            if (group != kCatalog.last) const SizedBox(width: 8),
          ],
        ],
      ),
    ),
    const SizedBox(height: 8),
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final spec
              in kCatalog.firstWhere((g) => g.key == _group).items) ...[
            ChoiceChip(
              key: Key('beauty-param-${spec.key}'),
              label: Text(beautySliderLabel(l, spec.key)),
              selected: _selectedKey == spec.key,
              // A dot marks sliders already in use.
              avatar: (_photoParams[spec.key] ?? 0).abs() > 1e-3
                  ? const Icon(Icons.circle, size: 8, color: Brand.pink)
                  : null,
              onSelected: (_) => setState(() => _selectedKey = spec.key),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    ),
    _paramSlider(l),
    const SizedBox(height: 12),
    Text(l.beautyTabLooks, style: Theme.of(context).textTheme.titleSmall),
    const SizedBox(height: 8),
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ChoiceChip(
            key: const Key('beauty-look-none'),
            label: Text(l.backgroundNone),
            selected: _beautyLook.isEmpty,
            onSelected: (_) => _chooseLook(''),
          ),
          for (final preset in kPresets) ...[
            const SizedBox(width: 8),
            ChoiceChip(
              key: Key('beauty-look-${preset.name}'),
              label: Text(_lookLabel(l, preset.name)),
              selected: _beautyLook == preset.name,
              onSelected: (_) => _chooseLook(preset.name),
            ),
          ],
        ],
      ),
    ),
  ];

  /// The slider for the engine key picked in the chips; signed keys
  /// (reshape both ways) center at 0.
  Widget _paramSlider(AppLocalizations l) {
    final spec = kCatalog
        .firstWhere((g) => g.key == _group)
        .items
        .firstWhere((s) => s.key == _selectedKey);
    final value = (_photoParams[spec.key] ?? 0).clamp(spec.min, spec.max);
    final label = beautySliderLabel(l, spec.key);
    return Slider(
      key: const Key('beauty-param-slider'),
      value: value.toDouble(),
      min: spec.min,
      max: spec.max,
      activeColor: Brand.pink,
      semanticFormatterCallback: (v) =>
          l.beautyAmount(label, (v * 100).round()),
      onChanged: (v) {
        setState(() {
          if (v.abs() < 1e-3) {
            _photoParams.remove(spec.key);
          } else {
            _photoParams[spec.key] = v;
          }
          // Manual values are custom: no look chip stays selected.
          _beautyLook = '';
        });
        widget.onBeautyPhotoParam(spec.key, v);
      },
      onChangeEnd: (v) => widget.onBeautyPhotoParam(spec.key, v, done: true),
    );
  }

  void _chooseLook(String name) {
    setState(() {
      _beautyLook = name;
      _photoParams.clear();
      final preset = kPresets.where((p) => p.name == name).firstOrNull;
      if (preset != null) _photoParams.addAll(preset.values);
    });
    widget.onBeautyLook(name);
  }

  static String _lookLabel(AppLocalizations l, String name) =>
      beautyPresetLabel(l, name);
}

/// One labelled beauty intensity, 0 (off) to 1.
class _BeautySlider extends StatelessWidget {
  const _BeautySlider({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final IconData icon;
  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Row(
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 8),
        SizedBox(width: 80, child: Text(label)),
        Expanded(
          child: Slider(
            value: value,
            activeColor: Brand.pink,
            semanticFormatterCallback: (v) =>
                l.beautyAmount(label, (v * 100).round()),
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
      ],
    );
  }
}

class _FilterOption extends StatelessWidget {
  const _FilterOption({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const accent = Brand.pink;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 40,
        child: Column(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white10,
                border: Border.all(
                  color: selected ? accent : Colors.transparent,
                  width: 2.5,
                ),
              ),
              child: Icon(icon, size: 28),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: selected ? accent : Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:beauty_engine/beauty_engine.dart' show Fx, kCatalog, kPresets;
import 'package:flutter/material.dart';

import '../../brand.dart';
import '../../l10n/app_localizations.dart';
import '../filters/filters_sheet.dart' show BeautyParamCallback,
    SliderValueCallback;
import 'beauty_labels.dart';

/// TikTok-style beauty panel: tabs on top (Appearance / Makeup / Looks),
/// a row of round effect buttons, and a slider for the selected effect.
/// It opens over the live preview (transparent barrier) so changes are
/// visible while adjusting. Smooth and Brighten run live on the camera;
/// everything else runs over each captured photo.
Future<void> showBeautyPanel(
  BuildContext context, {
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
    builder: (_) => _BeautyPanel(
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

enum _Tab { appearance, makeup, looks }

/// The two live effects get their own pseudo-keys in the button row.
const _liveSmoothing = 'live.smoothing';
const _liveBrightness = 'live.brightness';

class _BeautyPanel extends StatefulWidget {
  const _BeautyPanel({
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
  State<_BeautyPanel> createState() => _BeautyPanelState();
}

class _BeautyPanelState extends State<_BeautyPanel> {
  /// Appearance keys: the live sliders first, then the engine's retouch
  /// (minus smooth, covered live) and every reshape slider.
  static final _appearanceKeys = [
    _liveSmoothing,
    _liveBrightness,
    for (final group in kCatalog)
      if (group.key != 'makeup')
        for (final spec in group.items)
          if (spec.key != Fx.smooth) spec.key,
  ];

  static final _makeupKeys = [
    for (final spec in kCatalog.firstWhere((g) => g.key == 'makeup').items)
      spec.key,
  ];

  late double _smoothing = widget.beautySmoothing;
  late double _brightness = widget.beautyBrightness;
  late String _look = widget.beautyLook;
  late final Map<String, double> _params = Map.of(widget.beautyPhotoParams);

  var _tab = _Tab.appearance;
  String? _selected;

  double _valueOf(String key) => switch (key) {
    _liveSmoothing => _smoothing,
    _liveBrightness => _brightness,
    _ => _params[key] ?? 0,
  };

  (double, double) _rangeOf(String key) {
    if (key == _liveSmoothing || key == _liveBrightness) return (0, 1);
    for (final group in kCatalog) {
      for (final spec in group.items) {
        if (spec.key == key) return (spec.min, spec.max);
      }
    }
    return (0, 1);
  }

  void _setValue(String key, double value, {bool done = false}) {
    setState(() {
      switch (key) {
        case _liveSmoothing:
          _smoothing = value;
        case _liveBrightness:
          _brightness = value;
        default:
          if (value.abs() < 1e-3) {
            _params.remove(key);
          } else {
            _params[key] = value;
          }
          // Manual values are custom: no look chip stays selected.
          _look = '';
      }
    });
    switch (key) {
      case _liveSmoothing:
        widget.onBeautySmoothing(value, done: done);
      case _liveBrightness:
        widget.onBeautyBrightness(value, done: done);
      default:
        widget.onBeautyPhotoParam(key, value, done: done);
    }
  }

  /// Turns off every effect of the open tab.
  void _turnOffTab() {
    final keys = _tab == _Tab.makeup ? _makeupKeys : _appearanceKeys;
    for (final key in keys) {
      if (_valueOf(key).abs() > 1e-3) _setValue(key, 0, done: true);
    }
    setState(() => _selected = null);
  }

  void _reset() {
    setState(() {
      _smoothing = 0;
      _brightness = 0;
      _look = '';
      _params.clear();
      _selected = null;
    });
    widget.onBeautyReset();
  }

  void _chooseLook(String name) {
    setState(() {
      _look = name;
      _params.clear();
      final preset = kPresets.where((p) => p.name == name).firstOrNull;
      if (preset != null) _params.addAll(preset.values);
    });
    widget.onBeautyLook(name);
  }

  bool get _anythingOn =>
      _smoothing > 0 || _brightness > 0 || _look.isNotEmpty || _params.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final selected = _selected;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                for (final (tab, label) in [
                  (_Tab.appearance, l.beautyAppearance),
                  (_Tab.makeup, l.beautyTabMakeup),
                  (_Tab.looks, l.beautyTabLooks),
                ])
                  _TabButton(
                    key: Key('beauty-tab-${tab.name}'),
                    label: label,
                    selected: _tab == tab,
                    onTap: () => setState(() {
                      _tab = tab;
                      _selected = null;
                    }),
                  ),
                const Spacer(),
                IconButton(
                  key: const Key('beauty-panel-reset'),
                  icon: const Icon(Icons.restart_alt),
                  tooltip: l.beautyReset,
                  onPressed: _anythingOn ? _reset : null,
                ),
              ],
            ),
            if (_tab != _Tab.looks && selected != null) ...[
              Row(
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(
                      _labelOf(l, selected),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  Expanded(child: _slider(l, selected)),
                  SizedBox(
                    width: 36,
                    child: Text(
                      '${(_valueOf(selected) * 100).round()}',
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
              ),
            ] else
              const SizedBox(height: 12),
            SizedBox(
              height: 92,
              child: switch (_tab) {
                _Tab.looks => _looksRow(l),
                _ => _effectsRow(
                  l,
                  _tab == _Tab.makeup ? _makeupKeys : _appearanceKeys,
                ),
              },
            ),
          ],
        ),
      ),
    );
  }

  String _labelOf(AppLocalizations l, String key) => switch (key) {
    _liveSmoothing => l.beautySmoothing,
    _liveBrightness => l.beautyBrightness,
    _ => beautySliderLabel(l, key),
  };

  Widget _slider(AppLocalizations l, String key) {
    final (min, max) = _rangeOf(key);
    final value = _valueOf(key).clamp(min, max).toDouble();
    final label = _labelOf(l, key);
    return Slider(
      key: const Key('beauty-panel-slider'),
      value: value,
      min: min,
      max: max,
      activeColor: Brand.pink,
      semanticFormatterCallback: (v) =>
          l.beautyAmount(label, (v * 100).round()),
      onChanged: (v) => _setValue(key, v),
      onChangeEnd: (v) => _setValue(key, v, done: true),
    );
  }

  Widget _effectsRow(AppLocalizations l, List<String> keys) {
    return ListView(
      scrollDirection: Axis.horizontal,
      children: [
        _EffectButton(
          key: Key('beauty-off-${_tab.name}'),
          icon: Icons.block,
          label: l.beautyOff,
          active: false,
          selected: false,
          onTap: _turnOffTab,
        ),
        const SizedBox(width: 10),
        for (final key in keys) ...[
          _EffectButton(
            key: Key('beauty-effect-$key'),
            icon: switch (key) {
              _liveSmoothing => Icons.face_retouching_natural,
              _liveBrightness => Icons.wb_sunny_outlined,
              _ => beautyEffectIcon(key),
            },
            label: _labelOf(l, key),
            active: _valueOf(key).abs() > 1e-3,
            selected: _selected == key,
            onTap: () => setState(() => _selected = key),
          ),
          const SizedBox(width: 10),
        ],
      ],
    );
  }

  Widget _looksRow(AppLocalizations l) {
    return ListView(
      scrollDirection: Axis.horizontal,
      children: [
        _EffectButton(
          key: const Key('beauty-look-none'),
          icon: Icons.block,
          label: l.beautyOff,
          active: false,
          selected: _look.isEmpty,
          onTap: () => _chooseLook(''),
        ),
        const SizedBox(width: 10),
        for (final preset in kPresets) ...[
          _EffectButton(
            key: Key('beauty-look-${preset.name}'),
            icon: Icons.auto_awesome,
            label: beautyPresetLabel(l, preset.name),
            active: _look == preset.name,
            selected: _look == preset.name,
            onTap: () => _chooseLook(preset.name),
          ),
          const SizedBox(width: 10),
        ],
      ],
    );
  }
}

/// Underlined text tab, TikTok style.
class _TabButton extends StatelessWidget {
  const _TabButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                color: selected ? Colors.white : Colors.white60,
              ),
            ),
            const SizedBox(height: 3),
            Container(
              height: 2,
              width: 28,
              color: selected ? Colors.white : Colors.transparent,
            ),
          ],
        ),
      ),
    );
  }
}

/// Round effect button with its label below; a pink ring marks an effect in
/// use and a filled ring the one being adjusted.
class _EffectButton extends StatelessWidget {
  const _EffectButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 34,
        child: SizedBox(
          width: 60,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? Brand.pink.withValues(alpha: 0.25) : Colors.white10,
                  border: Border.all(
                    color: active || selected ? Brand.pink : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: Icon(icon, size: 24),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  color: active || selected ? Brand.pink : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

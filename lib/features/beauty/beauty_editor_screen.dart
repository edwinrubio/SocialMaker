import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:beauty_engine/beauty_engine.dart';
import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';

import '../../brand.dart';
import '../../l10n/app_localizations.dart';
import '../photo/photo_revisions.dart';

/// Longest side of the image the sliders render on.
const _previewMax = 1280;

/// Longest side of the saved photo. A 4K frame keeps ~250 MB of textures
/// alive through the chain (vs ~85 MB here). The JPEG written back loses its
/// EXIF metadata.
const _saveMax = 2160;

const _blemishModel = 'packages/beauty_engine/assets/models/blemish.onnx';

/// Retouch, reshape and makeup over a captured photo, saved in place.
///
/// Pops `true` once the photo file (and its thumbnail) were rewritten, and
/// `false` or null when closed without saving.
class BeautyEditorScreen extends StatefulWidget {
  const BeautyEditorScreen({
    super.key,
    required this.photo,
    this.detectFaces,
    this.updatePhoto,
    this.loadPipeline,
  });

  final CapturedPhoto photo;

  /// Injected by tests; [BgCamera.detectFaces] otherwise. Returns the raw
  /// landmarks JSON for [parseFaces], in pixels of the encoded image.
  @visibleForTesting
  final Future<String> Function(Uint8List imageBytes)? detectFaces;

  /// Injected by tests; [BgCamera.updatePhoto] otherwise.
  @visibleForTesting
  final Future<void> Function(String path, Uint8List png)? updatePhoto;

  /// Injected by tests (no shader assets there); the package shaders plus
  /// the blemish model otherwise.
  @visibleForTesting
  final Future<BeautyPipeline> Function()? loadPipeline;

  @override
  State<BeautyEditorScreen> createState() => _BeautyEditorScreenState();

  /// Shaders and the ONNX session are loaded once per app run.
  static Future<BeautyPipeline>? _shared;

  static Future<BeautyPipeline> _sharedPipeline() async {
    try {
      return await (_shared ??= _createPipeline());
    } catch (_) {
      _shared = null;
      rethrow;
    }
  }

  static Future<BeautyPipeline> _createPipeline() async {
    final shaders = await Shaders.load(package: 'beauty_engine');
    final neural = <FaceGanStage>[];
    try {
      neural.add(
        FaceGanStage(
          Fx.blemishes,
          await OnnxFaceModel.fromAsset(_blemishModel),
        ),
      );
    } catch (e) {
      // The rest of the chain works without it; its slider stays inert.
      debugPrint('beauty: blemish model unavailable: $e');
    }
    return BeautyPipeline(shaders, neural: neural);
  }
}

class _BeautyEditorScreenState extends State<BeautyEditorScreen> {
  static final _allKeys = [
    for (final g in kCatalog) ...g.items.map((s) => s.key),
  ];

  BeautyPipeline? _base;
  BeautyPipeline? _pipeline;
  Uint8List? _bytes;

  /// Faces in pixels of the encoded photo.
  List<Face> _faces = const [];

  /// [_faces] in [_preview] pixels.
  List<Face> _previewFaces = const [];
  ui.Image? _preview;
  ui.Image? _result;

  BeautyParams _params = BeautyParams();
  int _faceId = BeautyParams.allFaces;
  int _tab = 0;
  String _selected = kCatalog.first.items.first.key;
  bool _showOriginal = false;
  bool _detecting = true;
  bool _failed = false;
  bool _busy = false;

  Timer? _debounce;
  int _generation = 0;

  /// The preview render chain while one runs: the pipeline never runs two
  /// applies at once, and [_preview] lives until it ends.
  Future<void>? _renderLoop;
  bool _dirty = false;
  bool _disposed = false;

  AppLocalizations get _l => AppLocalizations.of(context);

  bool get _edited => _params.any(_allKeys);

  bool get _aiAvailable =>
      _pipeline?.neural.any((s) => s.key == Fx.blemishes) ?? false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _disposed = true;
    _generation++; // an in-flight render disposes its own output
    _result?.dispose();
    // An in-flight render still reads the preview; it frees it when done.
    if (_renderLoop == null) _preview?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final bytes = await File(widget.photo.path).readAsBytes();
      final (base, faces, (preview, scale)) = await (
        (widget.loadPipeline ?? BeautyEditorScreen._sharedPipeline)(),
        _detect(bytes),
        _decode(bytes, _previewMax),
      ).wait;
      if (!mounted) {
        preview.dispose();
        return;
      }
      setState(() {
        _bytes = bytes;
        _base = _pipeline = base;
        _preview = preview;
        _faces = faces;
        _previewFaces = _scaleFaces(faces, scale);
        _detecting = false;
      });
    } catch (e) {
      debugPrint('beauty: load failed: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<List<Face>> _detect(Uint8List bytes) async {
    try {
      final raw = await (widget.detectFaces ?? BgCamera().detectFaces)(bytes);
      return mainFaces(parseFaces(raw));
    } catch (e) {
      // Without faces only the global effects apply.
      debugPrint('beauty: face detection failed: $e');
      return const [];
    }
  }

  /// Decodes [bytes] with its longest side capped at [maxSide]; returns the
  /// image and its scale from the encoded image's pixels.
  ///
  /// Our photos are written by our own native pipeline with upright pixels
  /// and no EXIF orientation tag, so the native landmarker (in
  /// [BgCamera.detectFaces]) and this decoder see the same orientation and
  /// the landmarks only need scaling. [Face.matrix] is left unscaled: the
  /// engine only reads its (normalized) rotation, for the head-yaw fade of
  /// the reshape.
  static Future<(ui.Image, double)> _decode(
    Uint8List bytes,
    int maxSide,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    var longest = 0;
    // Takes ownership of [buffer]: it disposes it whether or not the codec
    // is created.
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) {
        longest = math.max(width, height);
        final s = math.min(1.0, maxSide / longest);
        return ui.TargetImageSize(
          width: (width * s).round(),
          height: (height * s).round(),
        );
      },
    );
    try {
      final image = (await codec.getNextFrame()).image;
      return (image, math.max(image.width, image.height) / longest);
    } finally {
      codec.dispose();
    }
  }

  static List<Face> _scaleFaces(List<Face> faces, double s) => [
    for (final f in faces)
      Face(
        id: f.id,
        points: [for (final p in f.points) p * s],
        blendshapes: f.blendshapes,
        matrix: f.matrix,
      ),
  ];

  /// Clarity is a global effect: it only reads the "all faces" value.
  int _faceFor(String key) =>
      key == Fx.clarity ? BeautyParams.allFaces : _faceId;

  /// Whether moving the slider of [key] can change the photo.
  bool _works(String key) {
    if (key == Fx.blemishes && !_aiAvailable) return false;
    return key == Fx.clarity || _faces.isNotEmpty;
  }

  void _set(String key, double v) {
    setState(() => _params = _params.set(key, v, faceId: _faceFor(key)));
    _scheduleRender();
  }

  void _scheduleRender() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 60), _render);
  }

  /// Renders the current settings over the preview. Runs one chain at a
  /// time; a result superseded by a newer request is dropped. Saving stops
  /// the chain after the render in flight.
  void _render() {
    if (_busy || _disposed) return;
    _generation++;
    if (_renderLoop != null) {
      _dirty = true;
      return;
    }
    _renderLoop = _runRenders();
  }

  Future<void> _runRenders() async {
    try {
      do {
        _dirty = false;
        await _renderOnce();
      } while (_dirty && !_disposed && !_busy);
    } finally {
      _renderLoop = null;
      if (_disposed) _preview?.dispose();
    }
  }

  Future<void> _renderOnce() async {
    final pipeline = _pipeline, src = _preview;
    if (pipeline == null || src == null) return;
    final gen = _generation;
    final ui.Image out;
    try {
      out = await pipeline.applyAsync(src, _previewFaces, _params);
    } catch (e) {
      debugPrint('beauty: render failed: $e');
      return;
    }
    if (gen != _generation || _disposed) {
      if (!identical(out, src)) out.dispose();
      return;
    }
    setState(() {
      final old = _result;
      _result = identical(out, src) ? null : out;
      old?.dispose();
    });
  }

  void _applyPreset(BeautyPreset preset) {
    final base = _base;
    if (base == null) return;
    setState(() {
      _pipeline = base.withMakeupColors(preset.colors);
      // A look replaces every edit and applies to all faces; select them so
      // the sliders show its values.
      _params = preset.apply(BeautyParams());
      _faceId = BeautyParams.allFaces;
    });
    _scheduleRender();
  }

  void _reset() {
    setState(() {
      _pipeline = _base;
      _params = BeautyParams();
    });
    _scheduleRender();
  }

  Future<void> _save() async {
    final pipeline = _pipeline, bytes = _bytes;
    if (pipeline == null || bytes == null || _busy) return;
    _debounce?.cancel();
    setState(() => _busy = true);
    // [_busy] stops the preview chain; wait for the render in flight so the
    // pipeline never runs two applies at once.
    await _renderLoop;
    try {
      final (full, scale) = await _decode(bytes, _saveMax);
      final Uint8List png;
      try {
        final out = await pipeline.applyAsync(
          full,
          _scaleFaces(_faces, scale),
          _params,
        );
        try {
          final data = await out.toByteData(format: ui.ImageByteFormat.png);
          png = data!.buffer.asUint8List();
        } finally {
          if (!identical(out, full)) out.dispose();
        }
      } finally {
        full.dispose();
      }
      await (widget.updatePhoto ?? BgCamera().updatePhoto)(
        widget.photo.path,
        png,
      );
    } catch (e) {
      debugPrint('beauty: save failed: $e');
      if (!mounted) return;
      setState(() => _busy = false);
      _dirty = false;
      _scheduleRender(); // a request may have been dropped while saving
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_l.beautySaveFailed)));
      return;
    }
    // The file is rewritten: whatever happens next, callers must re-read it.
    try {
      await PhotoRevisions.instance.markEdited(widget.photo);
    } catch (e) {
      debugPrint('beauty: cache refresh failed: $e');
    }
    if (!mounted) return;
    setState(() => _busy = false);
    Navigator.pop(context, true);
  }

  Future<void> _confirmDiscard() async {
    final l = _l;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.beautyDiscardTitle),
        actions: [
          TextButton(
            key: const Key('beauty-keep-editing'),
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.cancel),
          ),
          TextButton(
            key: const Key('beauty-discard'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.beautyDiscard),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context, false);
  }

  String _groupLabel(String key) => switch (key) {
    'retouch' => _l.beautyTabRetouch,
    'face' => _l.beautyTabFace,
    'features' => _l.beautyTabFeatures,
    'makeup' => _l.beautyTabMakeup,
    _ => key,
  };

  String _sliderLabel(String key) {
    final l = _l;
    return switch (key) {
      Fx.smooth => l.beautySmooth,
      Fx.blemishes => l.beautyBlemishesAi,
      Fx.clarity => l.beautyClarity,
      Fx.brightEye => l.beautyBrightEyes,
      Fx.darkCircles => l.beautyDarkCircles,
      Fx.smileLines => l.beautySmileLines,
      Fx.teeth => l.beautyTeeth,
      Rs.slim => l.beautyFaceSlim,
      Rs.smallFace => l.beautySmallFace,
      Rs.vShape => l.beautyVShape,
      Rs.width => l.beautyFaceWidth,
      Rs.cheekbones => l.beautyCheekbones,
      Rs.jaw => l.beautyJaw,
      Rs.chin => l.beautyChin,
      Rs.shorten => l.beautyShorten,
      Rs.forehead => l.beautyForehead,
      Rs.upperThird => l.beautyUpperThird,
      Rs.middleThird => l.beautyMiddleThird,
      Rs.lowerThird => l.beautyLowerThird,
      Rs.eyeSize => l.beautyEyeSize,
      Rs.eyeDistance => l.beautyEyeDistance,
      Rs.eyePosition => l.beautyEyeHeight,
      Rs.eyeSlant => l.beautyEyeSlant,
      Rs.eyeInnerCorner => l.beautyEyeInnerCorner,
      Rs.noseWidth => l.beautyNoseWidth,
      Rs.noseBridge => l.beautyNoseBridge,
      Rs.noseLength => l.beautyNoseLength,
      Rs.noseRoot => l.beautyNoseRoot,
      Rs.noseTip => l.beautyNoseTip,
      Rs.mouthSize => l.beautyMouthSize,
      Rs.mouthWidth => l.beautyMouthWidth,
      Rs.mouthPosition => l.beautyMouthHeight,
      Rs.smile => l.beautySmile,
      Rs.lipsPlump => l.beautyLips,
      Rs.mouthLopsided => l.beautyMouthLopsided,
      Rs.browPosition => l.beautyBrowHeight,
      Rs.browDistance => l.beautyBrowDistance,
      Rs.browTilt => l.beautyBrowTilt,
      Rs.browArch => l.beautyBrowArch,
      Mk.lips => l.beautyMkLips,
      Mk.blush => l.beautyMkBlush,
      Mk.eyeshadow => l.beautyMkEyeshadow,
      Mk.eyeliner => l.beautyMkEyeliner,
      Mk.brows => l.beautyMkBrows,
      Mk.contour => l.beautyMkContour,
      Mk.highlight => l.beautyMkHighlight,
      _ => key,
    };
  }

  String _presetLabel(BeautyPreset preset) => switch (preset.name) {
    'Natural' => _l.beautyPresetNatural,
    'Soft Glam' => _l.beautyPresetSoftGlam,
    'Gentleman' => _l.beautyPresetGentleman,
    'Foxy Eyes' => _l.beautyPresetFoxyEyes,
    _ => preset.name,
  };

  @override
  Widget build(BuildContext context) {
    final l = _l;
    final ready = _preview != null && !_busy;
    return PopScope(
      canPop: !_busy && !_edited,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _confirmDiscard();
      },
      child: Scaffold(
        backgroundColor: Brand.night,
        appBar: AppBar(
          backgroundColor: Brand.night,
          leading: IconButton(
            key: const Key('beauty-close'),
            icon: const Icon(Icons.close),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: _busy ? null : () => Navigator.maybePop(context),
          ),
          title: Text(l.beautyEdit),
          actions: [
            IconButton(
              key: const Key('beauty-reset'),
              icon: const Icon(Icons.restart_alt),
              tooltip: l.beautyReset,
              onPressed: ready && _edited ? _reset : null,
            ),
            IconButton(
              key: const Key('beauty-save'),
              icon: const Icon(Icons.check),
              color: Brand.pink,
              tooltip: l.save,
              onPressed: ready && _edited ? _save : null,
            ),
          ],
        ),
        body: Stack(
          children: [
            Column(
              children: [
                Expanded(child: _canvas()),
                if (_status() case final status?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text(
                      status,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                if (_preview != null) ...[
                  if (_faces.length > 1) _faceSelector(),
                  _tabBar(),
                  SizedBox(
                    height: 120,
                    child: _tab < kCatalog.length
                        ? _sliders(kCatalog[_tab])
                        : _looks(),
                  ),
                ],
                SizedBox(height: MediaQuery.paddingOf(context).bottom),
              ],
            ),
            if (_busy)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black54,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(color: Brand.pink),
                        const SizedBox(height: 16),
                        Text(l.beautySaving),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String? _status() {
    final l = _l;
    if (_failed) return l.errorGeneric;
    if (_detecting) return l.beautyDetecting;
    if (_faces.isEmpty) return l.beautyNoFaces;
    if (_tab < kCatalog.length && _selected == Fx.blemishes && !_aiAvailable) {
      return l.beautyAiUnavailable;
    }
    if (_edited) return l.beautyCompareHint;
    return null;
  }

  Widget _canvas() {
    final preview = _preview;
    if (preview == null) {
      return _failed
          ? const Center(
              child: Icon(
                Icons.broken_image_outlined,
                size: 64,
                color: Colors.white38,
              ),
            )
          : const Center(child: CircularProgressIndicator(color: Brand.pink));
    }
    final image = _showOriginal ? preview : (_result ?? preview);
    return GestureDetector(
      key: const Key('beauty-canvas'),
      onLongPressStart: (_) => setState(() => _showOriginal = true),
      onLongPressEnd: (_) => setState(() => _showOriginal = false),
      onLongPressCancel: () => setState(() => _showOriginal = false),
      child: Center(
        child: RawImage(
          key: const Key('beauty-image'),
          image: image,
          fit: BoxFit.contain,
        ),
      ),
    );
  }

  Widget _chip({
    Key? key,
    required String label,
    required bool selected,
    required VoidCallback? onSelected,
    Widget? avatar,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: ChoiceChip(
      key: key,
      label: Text(label),
      avatar: avatar,
      selected: selected,
      selectedColor: Brand.pink,
      showCheckmark: false,
      onSelected: onSelected == null ? null : (_) => onSelected(),
    ),
  );

  Widget _faceSelector() => SizedBox(
    height: 48,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      children: [
        for (final id in [BeautyParams.allFaces, ..._faces.map((f) => f.id)])
          _chip(
            key: Key('beauty-face-$id'),
            label: id == BeautyParams.allFaces
                ? _l.beautyAllFaces
                : _l.beautyFaceN(id + 1),
            selected: _faceId == id,
            onSelected: _busy ? null : () => setState(() => _faceId = id),
          ),
      ],
    ),
  );

  Widget _tabBar() {
    final labels = [
      for (final g in kCatalog) (g.key, _groupLabel(g.key)),
      ('looks', _l.beautyTabLooks),
    ];
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          for (var i = 0; i < labels.length; i++)
            TextButton(
              key: Key('beauty-tab-${labels[i].$1}'),
              onPressed: () => setState(() {
                _tab = i;
                if (i < kCatalog.length) {
                  _selected = kCatalog[i].items.first.key;
                }
              }),
              child: Text(
                labels[i].$2,
                style: TextStyle(
                  color: _tab == i ? Colors.white : Colors.white54,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sliders(SliderGroup group) {
    final spec = group.items.firstWhere(
      (s) => s.key == _selected,
      orElse: () => group.items.first,
    );
    final value = _params.value(spec.key, _faceFor(spec.key));
    final works = _works(spec.key) && !_busy;
    return Column(
      children: [
        Slider(
          key: const Key('beauty-slider'),
          value: value.clamp(spec.min, spec.max),
          min: spec.min,
          max: spec.max,
          divisions: spec.signed ? 200 : 100,
          label: (value * 100).round().toString(),
          activeColor: Brand.pink,
          onChanged: works ? (v) => _set(spec.key, v) : null,
        ),
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final s in group.items)
                Center(
                  child: _chip(
                    key: Key('beauty-chip-${s.key}'),
                    label: _sliderLabel(s.key),
                    selected: s.key == spec.key,
                    avatar: _params.value(s.key, _faceFor(s.key)) != 0
                        ? const Icon(Icons.circle, size: 8)
                        : null,
                    onSelected: () => setState(() => _selected = s.key),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _looks() => ListView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.all(12),
    children: [
      for (var i = 0; i < kPresets.length; i++)
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ActionChip(
              key: Key('beauty-preset-$i'),
              label: Text(_presetLabel(kPresets[i])),
              onPressed: _busy ? null : () => _applyPreset(kPresets[i]),
            ),
          ),
        ),
    ],
  );
}

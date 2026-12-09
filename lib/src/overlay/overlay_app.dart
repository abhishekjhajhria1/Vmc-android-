import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

import '../comfort/comfort_nudge.dart';
import '../cues/cue_layer.dart';
import '../engine/motion.dart';
import '../settings.dart';
import 'overlay_port.dart';

/// The plugin exposes a single-subscription stream; share it so the overlay
/// widget can be re-created (hot restart, tests) without "already listened".
final Stream<dynamic> _overlayMessages = FlutterOverlayWindow.overlayListener.asBroadcastStream();

/// Runs in the overlay's own Dart isolate (entry point `overlayMain`) and
/// draws cues in a transparent, touch-through window above every app.
///
/// The plugin starts this isolate as soon as the app opens, long before the
/// window is shown, so it stays dormant until told to start.
class OverlayApp extends StatefulWidget {
  const OverlayApp({super.key, this.store, this.source});

  final SettingsStore? store;
  final MotionSource? source;

  @override
  State<OverlayApp> createState() => _OverlayAppState();
}

class _OverlayAppState extends State<OverlayApp> {
  late final SettingsStore _store = widget.store ?? PrefsSettingsStore();
  late final MotionSource _source = widget.source ?? NativeMotionSource.shared;
  CueSettings _settings = const CueSettings(mode: CueMode.always);
  bool _showing = false;
  StreamSubscription<dynamic>? _messages;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _reload();
    try {
      _messages = _overlayMessages.listen(_onMessage);
      FlutterOverlayWindow.isActive().then((active) {
        if (active) _start();
      }, onError: (_) {});
    } on MissingPluginException {
      // Not running under the overlay plugin (e.g. in tests).
    }
    // The plugin resumes this engine when it puts the window on screen.
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed) _start();
      },
    );
  }

  @override
  void dispose() {
    _messages?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final settings = await _store.load();
    if (mounted) setState(() => _settings = settings);
  }

  void _start() {
    if (!mounted) return;
    _reload();
    setState(() => _showing = true);
  }

  void _onMessage(dynamic message) {
    if (message is! Map || !mounted) return;
    switch (message[OverlayMessage.type]) {
      case OverlayMessage.settings:
        setState(() => _settings = CueSettings.fromJson(message[OverlayMessage.settings]));
      case OverlayMessage.start:
        setState(() => _showing = true);
      case OverlayMessage.stop:
        setState(() => _showing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: _showing && _settings.mode != CueMode.off
          ? Stack(
              fit: StackFit.expand,
              children: [
                CueLayer(settings: _settings, source: _source),
                ComfortNudge(source: _source, enabled: _settings.comfortPrompts),
              ],
            )
          : const SizedBox.shrink(),
    );
  }
}

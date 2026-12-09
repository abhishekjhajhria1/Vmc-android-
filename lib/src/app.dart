import 'package:material_ui/material_ui.dart';

import 'engine/motion.dart';
import 'overlay/overlay_port.dart';
import 'settings.dart';
import 'ui/home_page.dart';

class VmcApp extends StatelessWidget {
  const VmcApp({super.key, this.source, this.store, this.overlay});

  /// Overridable for tests; defaults to the Rust engine, shared_preferences
  /// and the system overlay.
  final MotionSource? source;
  final SettingsStore? store;
  final OverlayPort? overlay;

  static const seed = Color(0xFF2F6BFF);

  static ThemeData theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
    return ThemeData(
      colorScheme: scheme,
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      sliderTheme: const SliderThemeData(showValueIndicator: ShowValueIndicator.onDrag),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Motion Cues',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: HomePage(
        source: source ?? NativeMotionSource.shared,
        store: store ?? PrefsSettingsStore(),
        overlay: overlay ?? SystemOverlayPort(),
      ),
    );
  }
}

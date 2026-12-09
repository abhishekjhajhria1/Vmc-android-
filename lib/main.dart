import 'package:flutter/widgets.dart';

import 'src/app.dart';
import 'src/overlay/overlay_app.dart';

void main() {
  runApp(const VmcApp());
}

/// Entry point of the overlay window that draws cues over other apps.
/// Started by the flutter_overlay_window plugin in its own isolate.
@pragma('vm:entry-point')
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OverlayApp());
}

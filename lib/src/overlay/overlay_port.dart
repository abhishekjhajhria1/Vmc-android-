import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

import '../settings.dart';

/// Messages from the app to the overlay isolate (see overlay_app.dart).
abstract final class OverlayMessage {
  static const type = 'type';
  static const settings = 'settings';
  static const start = 'start';
  static const stop = 'stop';
}

/// Controls the system overlay that draws cues over other apps.
abstract interface class OverlayPort {
  Future<bool> hasPermission();

  /// Opens Android's "Display over other apps" screen. Returns whether the
  /// permission is granted afterwards.
  Future<bool> requestPermission();

  /// Show, update or close the overlay to match `settings`.
  Future<void> apply(CueSettings settings);
}

/// [OverlayPort] backed by the flutter_overlay_window plugin.
class SystemOverlayPort implements OverlayPort {
  CueSettings? _pending;
  Future<void>? _running;

  @override
  Future<bool> hasPermission() async {
    try {
      return await FlutterOverlayWindow.isPermissionGranted();
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      return await FlutterOverlayWindow.requestPermission() ?? false;
    } on PlatformException catch (error) {
      debugPrint('Overlay permission request failed: $error');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Calls are coalesced: while one update is in flight, only the latest
  /// requested settings are applied next (slider drags send many).
  @override
  Future<void> apply(CueSettings settings) {
    _pending = settings;
    return _running ??= _drain().whenComplete(() => _running = null);
  }

  Future<void> _drain() async {
    while (_pending != null) {
      final settings = _pending!;
      _pending = null;
      try {
        await _applyNow(settings);
      } on MissingPluginException {
        return;
      } catch (error) {
        debugPrint('Overlay update failed: $error');
      }
    }
  }

  Future<void> _applyNow(CueSettings settings) async {
    final active = await FlutterOverlayWindow.isActive();
    if (settings.mode == CueMode.off) {
      if (active) {
        await _send({OverlayMessage.type: OverlayMessage.stop});
        await FlutterOverlayWindow.closeOverlay();
      }
      return;
    }
    if (!await hasPermission()) return;

    final note = settings.mode == CueMode.automatic
        ? 'Cues appear when you are in a moving vehicle'
        : 'Showing cues over other apps';
    if (!active) {
      await FlutterOverlayWindow.showOverlay(
        height: WindowSize.fullCover,
        width: WindowSize.matchParent,
        alignment: OverlayAlignment.center,
        flag: OverlayFlag.clickThrough,
        enableDrag: false,
        positionGravity: PositionGravity.none,
        overlayTitle: 'Motion Cues',
        overlayContent: note,
        visibility: NotificationVisibility.visibilityPublic,
      );
    } else {
      await FlutterOverlayWindow.updateNotification(content: note);
    }
    await _send({
      OverlayMessage.type: OverlayMessage.settings,
      OverlayMessage.settings: settings.toJson(),
    });
    await _send({OverlayMessage.type: OverlayMessage.start});
  }

  Future<void> _send(Map<String, Object> message) async {
    try {
      await FlutterOverlayWindow.shareData(message);
    } on PlatformException catch (error) {
      debugPrint('Could not reach the overlay: $error');
    }
  }
}

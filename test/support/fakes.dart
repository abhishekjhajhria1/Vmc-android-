import 'package:vmc/src/engine/motion.dart';
import 'package:vmc/src/overlay/overlay_port.dart';
import 'package:vmc/src/settings.dart';

/// Scriptable motion source.
class FakeMotionSource implements MotionSource {
  FakeMotionSource({this.frame = MotionFrame.rest, this.available = true});

  MotionFrame frame;
  int users = 0;
  int reads = 0;
  double? sensitivity;
  double? anticipation;
  bool? landscape;
  bool simulating = false;

  @override
  final bool available;

  @override
  void start() => users++;

  @override
  void stop() => users--;

  @override
  MotionFrame read() {
    reads++;
    return frame;
  }

  @override
  void setSensitivity(double value) => sensitivity = value;

  @override
  void setAnticipation(double value) => anticipation = value;

  @override
  void setLandscape(bool landscape) => this.landscape = landscape;

  @override
  void setSimulation(bool on) => simulating = on;
}

class FakeOverlayPort implements OverlayPort {
  FakeOverlayPort({this.permission = true, this.grantOnRequest = true});

  bool permission;
  bool grantOnRequest;
  int permissionRequests = 0;
  final List<CueSettings> applied = [];

  @override
  Future<bool> hasPermission() async => permission;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    permission = grantOnRequest;
    return permission;
  }

  @override
  Future<void> apply(CueSettings settings) async => applied.add(settings);
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/motion.dart';
import '../overlay/overlay_port.dart';
import '../settings.dart';
import 'preview_card.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.source, required this.store, required this.overlay});

  final MotionSource source;
  final SettingsStore store;
  final OverlayPort overlay;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  CueSettings _settings = const CueSettings();
  bool _loaded = false;
  bool? _permission;
  bool _demo = false;
  MotionFrame _status = MotionFrame.rest;
  Timer? _statusTimer;
  Timer? _saveTimer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume, onHide: _onHide);
    _statusTimer = Timer.periodic(const Duration(milliseconds: 250), (_) => _pollStatus());
    _init();
  }

  Future<void> _init() async {
    final settings = await widget.store.load();
    final permission = await widget.overlay.hasPermission();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _permission = permission;
      _loaded = true;
    });
    // Bring the overlay back after the app was closed or the phone restarted.
    if (settings.mode != CueMode.off) unawaited(widget.overlay.apply(settings));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _statusTimer?.cancel();
    _saveTimer?.cancel();
    if (_demo) widget.source.setSimulation(false);
    super.dispose();
  }

  Future<void> _onResume() async {
    // The user may be coming back from the system permission screen.
    final permission = await widget.overlay.hasPermission();
    if (!mounted) return;
    setState(() => _permission = permission);
    if (_loaded && _settings.mode != CueMode.off) unawaited(widget.overlay.apply(_settings));
  }

  void _onHide() {
    // Never leave the demo drive running behind the user's back.
    if (_demo) _setDemo(false);
  }

  void _pollStatus() {
    final next = widget.source.read();
    final changed =
        next.inVehicle != _status.inVehicle ||
        next.simulating != _status.simulating ||
        next.sensors != _status.sensors ||
        next.live != _status.live ||
        (next.vehicleConfidence * 20).round() != (_status.vehicleConfidence * 20).round();
    if (changed && mounted) setState(() => _status = next);
  }

  void _update(CueSettings settings) {
    setState(() => _settings = settings);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 250), () async {
      await widget.store.save(settings);
      await widget.overlay.apply(settings);
    });
  }

  Future<void> _setMode(CueMode mode) async {
    _update(_settings.copyWith(mode: mode));
    if (mode != CueMode.off && _permission != true) await _askPermission();
  }

  Future<void> _askPermission() async {
    final granted = await widget.overlay.requestPermission();
    if (!mounted) return;
    setState(() => _permission = granted);
    if (granted) unawaited(widget.overlay.apply(_settings));
  }

  void _setDemo(bool on) {
    widget.source.setSimulation(on);
    setState(() => _demo = on);
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          const SliverAppBar.large(title: Text('Motion Cues')),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            sliver: SliverList.list(
              children: [
                Text(
                  'Dots that move with the car, so your eyes and inner ear agree. '
                  'Fewer queasy rides while you read or watch.',
                  style: Theme.of(context).textTheme.bodyLarge
                      ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                PreviewCard(
                  settings: s,
                  source: widget.source,
                  status: _status,
                  engineAvailable: widget.source.available,
                  demo: _demo,
                  onDemoChanged: _setDemo,
                ),
                const SizedBox(height: 24),
                _Section(
                  title: 'Show cues over other apps',
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<CueMode>(
                        key: const ValueKey('mode'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: CueMode.off, label: Text('Off')),
                          ButtonSegment(value: CueMode.automatic, label: Text('Automatic')),
                          ButtonSegment(value: CueMode.always, label: Text('Always')),
                        ],
                        selected: {s.mode},
                        onSelectionChanged: _loaded ? (v) => _setMode(v.first) : null,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(switch (s.mode) {
                      CueMode.off => 'Cues only appear in the preview above.',
                      CueMode.automatic =>
                        'Cues appear on their own when your phone senses a moving '
                            'vehicle and fade away after you get out.',
                      CueMode.always => 'Cues are shown over every app until you turn them off.',
                    }),
                    if (s.mode != CueMode.off && _permission == false) ...[
                      const SizedBox(height: 12),
                      _PermissionBanner(onAllow: _askPermission),
                    ],
                  ],
                ),
                _Section(
                  title: 'Appearance',
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<CueStyle>(
                        key: const ValueKey('style'),
                        segments: const [
                          ButtonSegment(
                            value: CueStyle.dots,
                            label: Text('Dots'),
                            icon: Icon(Icons.more_vert),
                          ),
                          ButtonSegment(
                            value: CueStyle.field,
                            label: Text('Field'),
                            icon: Icon(Icons.grain),
                          ),
                          ButtonSegment(
                            value: CueStyle.horizon,
                            label: Text('Horizon'),
                            icon: Icon(Icons.horizontal_rule),
                          ),
                        ],
                        selected: {s.style},
                        onSelectionChanged: (v) => _update(s.copyWith(style: v.first)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _PaletteRow(
                      selected: s.palette,
                      onChanged: (p) => _update(s.copyWith(palette: p)),
                    ),
                    const SizedBox(height: 8),
                    _LabeledSlider(
                      label: 'Size',
                      value: s.size,
                      min: CueSettings.minSize,
                      max: CueSettings.maxSize,
                      divisions: 12,
                      format: (v) => '${v.round()} px',
                      onChanged: (v) => _update(s.copyWith(size: v)),
                    ),
                    _LabeledSlider(
                      label: s.style == CueStyle.horizon ? 'Spacing' : 'Amount',
                      value: s.density.toDouble(),
                      min: CueSettings.minDensity.toDouble(),
                      max: CueSettings.maxDensity.toDouble(),
                      divisions: CueSettings.maxDensity - CueSettings.minDensity,
                      format: (v) => '${v.round()}',
                      onChanged: (v) => _update(s.copyWith(density: v.round())),
                    ),
                    _LabeledSlider(
                      label: 'Opacity',
                      value: s.opacity,
                      min: CueSettings.minOpacity,
                      max: CueSettings.maxOpacity,
                      divisions: 15,
                      format: (v) => '${(v * 100).round()}%',
                      onChanged: (v) => _update(s.copyWith(opacity: v)),
                    ),
                  ],
                ),
                _Section(
                  title: 'Motion',
                  children: [
                    _LabeledSlider(
                      label: 'Sensitivity',
                      value: s.sensitivity,
                      min: CueSettings.minSensitivity,
                      max: CueSettings.maxSensitivity,
                      divisions: 11,
                      format: (v) => '${v.toStringAsFixed(2)}×',
                      onChanged: (v) => _update(s.copyWith(sensitivity: v)),
                    ),
                    SwitchListTile(
                      key: const ValueKey('fade'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Fade out at steady speed'),
                      subtitle: const Text(
                        'Cues step aside on a smooth road and return for turns, braking and pulling away.',
                      ),
                      value: s.fadeWhenSteady,
                      onChanged: (v) => _update(s.copyWith(fadeWhenSteady: v)),
                    ),
                  ],
                ),
                const _AboutCard(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionBanner extends StatelessWidget {
  const _PermissionBanner({required this.onAllow});

  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.layers_outlined, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Allow "Display over other apps" so cues can appear in every app.',
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(onPressed: onAllow, child: const Text('Allow')),
        ],
      ),
    );
  }
}

class _PaletteRow extends StatelessWidget {
  const _PaletteRow({required this.selected, required this.onChanged});

  final CuePalette selected;
  final ValueChanged<CuePalette> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final p in CuePalette.values)
          Semantics(
            button: true,
            selected: p == selected,
            label: '${p.label} cues',
            child: InkResponse(
              onTap: () => onChanged(p),
              radius: 24,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: p == CuePalette.auto ? null : p.color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: p == selected ? scheme.primary : scheme.outlineVariant,
                    width: p == selected ? 3 : 1,
                  ),
                  gradient: p == CuePalette.auto
                      ? const SweepGradient(
                          colors: [Color(0xFF1C1C1E), Color(0xFFFFFFFF), Color(0xFF1C1C1E)],
                        )
                      : null,
                ),
                child: p == selected
                    ? Icon(
                        Icons.check,
                        size: 20,
                        color: p.color.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                      )
                    : null,
              ),
            ),
          ),
      ],
    );
  }
}

class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.format,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double) format;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 92, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            label: format(value),
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            format(value),
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Card(
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          shape: const RoundedRectangleBorder(),
          leading: const Icon(Icons.info_outline),
          title: const Text('How it works'),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Motion sickness comes from a mismatch: your inner ear feels the car '
              'move while your eyes see a still screen. The cues move the way your '
              'body is pushed: up when braking, down when pulling away, and '
              'sideways in curves.',
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'A Rust engine reads the accelerometer and gyroscope, removes '
              'gravity, and detects vehicle motion. Everything stays on your phone: '
              'no location, no account, no internet.',
              style: textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

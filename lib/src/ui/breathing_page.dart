import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../comfort/breathing.dart';

/// Full-screen paced breathing: six breaths a minute, with a light tap at
/// each change so it can be followed with eyes closed or on the horizon.
class BreathingPage extends StatefulWidget {
  const BreathingPage({super.key});

  @override
  State<BreathingPage> createState() => _BreathingPageState();
}

class _BreathingPageState extends State<BreathingPage> {
  int _breaths = 0;
  bool _haptics = true;

  void _onPhase(bool inhaling) {
    if (_haptics) HapticFeedback.lightImpact();
    if (inhaling) setState(() => _breaths++);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Breathe'),
        actions: [
          IconButton(
            tooltip: _haptics ? 'Turn off vibration' : 'Turn on vibration',
            icon: Icon(_haptics ? Icons.vibration : Icons.mobile_off),
            onPressed: () => setState(() => _haptics = !_haptics),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Spacer(),
              BreathingPacer(
                size: 240,
                color: scheme.primary,
                labelStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
                onPhaseChanged: _onPhase,
              ),
              const SizedBox(height: 24),
              Text(
                _breaths == 0 ? 'Follow the circle' : 'Breath $_breaths',
                style: text.titleMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const Spacer(),
              Text(
                'Breathe in through your nose as the circle grows (4 s) and slowly out as '
                'it shrinks (6 s), letting your belly rise and fall. Slow breathing like '
                'this eased motion sickness in studies. Even better, look up at the '
                'horizon while you do it.',
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

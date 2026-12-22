import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// "Setting the scene" placeholder from reference 075: a square field of dots
/// whose size and colour drift in a slow diagonal wave while the image model
/// works. Reduced-motion users get the static grid.
class SceneLoader extends StatefulWidget {
  const SceneLoader({super.key, required this.size});
  final double size;

  @override
  State<SceneLoader> createState() => _SceneLoaderState();
}

class _SceneLoaderState extends State<SceneLoader>
    with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _wave.stop();
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Semantics(
      liveRegion: true,
      label: 'Creating image',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Text(
              'Setting the scene',
              style: TextStyle(color: muted, fontSize: 17),
            ),
          ),
          const SizedBox(height: 18),
          RepaintBoundary(
            child: CustomPaint(
              size: Size.square(widget.size),
              painter: _Dots(_wave, const Color(0xff3884f5)),
            ),
          ),
        ],
      ),
    );
  }
}

class _Dots extends CustomPainter {
  _Dots(this.t, this.color) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const n = 22;
    final step = size.width / n;
    final paint = Paint();
    final phase = t.value * 2 * math.pi;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        // Strongest towards the middle-right, as in the reference, with a
        // travelling wave so the field looks alive.
        final dx = (x - n * .62) / n, dy = (y - n * .5) / n;
        final focus = math.max(0.0, 1 - math.sqrt(dx * dx + dy * dy) * 1.9);
        final wave = .5 + .5 * math.sin(phase - (x + y) * .32);
        final k = (focus * (.55 + .45 * wave)).clamp(.06, 1.0);
        paint.color = color.withValues(alpha: .18 + .82 * k);
        canvas.drawCircle(
          Offset(step * (x + .5), step * (y + .5)),
          step * (.07 + .17 * k),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Dots old) => old.color != color;
}

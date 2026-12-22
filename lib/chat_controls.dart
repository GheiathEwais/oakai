import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The same floating surface is used by the navigation, search and composer.
class FloatSurface extends StatelessWidget {
  const FloatSurface({
    super.key,
    required this.child,
    this.fill,
    this.radius = 30,
    this.elevated = true,
  });
  final Widget child;
  final Color? fill;
  final double radius;
  final bool elevated;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill ?? (dark ? const Color(0xff252525) : Colors.white),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? .09 : .75),
          width: .8,
        ),
        boxShadow: elevated
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? .26 : .09),
                  blurRadius: 26,
                  offset: const Offset(0, 5),
                ),
              ]
            : null,
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

class ChatGlyph extends StatelessWidget {
  const ChatGlyph(this.kind, {super.key, this.color, this.size = 24});
  final String kind;
  final Color? color;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: _Glyph(kind, color ?? Theme.of(context).colorScheme.onSurface),
    ),
  );
}

class _Glyph extends CustomPainter {
  const _Glyph(this.kind, this.color);
  final String kind;
  final Color color;
  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / 24);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.15
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (kind) {
      case 'menu':
        c.drawLine(const Offset(2.5, 7), const Offset(21.5, 7), p);
        c.drawLine(const Offset(2.5, 17), const Offset(14.5, 17), p);
      case 'temporary':
        const r = Rect.fromLTWH(1.5, 2, 21, 20);
        for (final a in [-2.38, -.26, 2.48]) {
          c.drawArc(r, a, a == 2.48 ? .92 : 1.58, false, p);
        }
        c.drawPath(
          Path()
            ..moveTo(3.7, 18)
            ..lineTo(2.6, 22)
            ..lineTo(6.8, 20.9)
            ..quadraticBezierTo(8, 21.5, 10, 21.85),
          p,
        );
      case 'wave':
        for (int i = 0; i < 5; i++) {
          final h = [2.0, 7.0, 4.5, 6.0, 1.9][i];
          c.drawLine(
            Offset(2.4 + 4.8 * i, 12 - h),
            Offset(2.4 + 4.8 * i, 12 + h),
            p..strokeWidth = 2.3,
          );
        }
      case 'star':
        final path = Path()..moveTo(12, 1);
        for (int i = 0; i < 4; i++) {
          final a = i * math.pi / 2;
          Offset rotate(double x, double y) => Offset(
            12 + x * math.cos(a) - y * math.sin(a),
            12 + x * math.sin(a) + y * math.cos(a),
          );
          final x = rotate(1.6, -3.9), y = rotate(3.9, -1.6), z = rotate(11, 0);
          path.cubicTo(x.dx, x.dy, y.dx, y.dy, z.dx, z.dy);
        }
        c.drawPath(path, p..style = PaintingStyle.fill);
    }
  }

  @override
  bool shouldRepaint(_Glyph old) => old.kind != kind || old.color != color;
}

Widget chatButton(
  String label,
  Widget icon,
  VoidCallback? tap, {
  double size = 48,
  bool? selected,
}) => IconButton(
  tooltip: label,
  onPressed: tap,
  // Toggle-style actions (ratings) announce their state to screen readers.
  // The flag must sit inside the button so it merges into the button's node.
  icon: selected == null ? icon : Semantics(selected: selected, child: icon),
  style: IconButton.styleFrom(
    padding: EdgeInsets.zero,
    minimumSize: Size.square(size),
    maximumSize: Size.square(size),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  ),
);

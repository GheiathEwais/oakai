import 'package:material_ui/material_ui.dart';

class OakaiMark extends StatelessWidget {
  const OakaiMark({required this.size, super.key});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size.square(size),
      painter: _Mark(Theme.of(context).colorScheme.onSurface),
    ),
  );
}

class _Mark extends CustomPainter {
  const _Mark(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 48, size.height / 48);
    final ink = Paint()..color = color;
    canvas.drawPath(
      Path()
        ..moveTo(22, 10)
        ..cubicTo(22, 4, 28, 1, 36, 1)
        ..cubicTo(35, 7, 30, 11, 22, 10)
        ..close()
        ..moveTo(5, 22)
        ..cubicTo(6, 8, 42, 8, 43, 22)
        ..quadraticBezierTo(24, 18, 5, 22)
        ..close()
        ..moveTo(8, 25)
        ..quadraticBezierTo(24, 21, 40, 25)
        ..cubicTo(40, 37, 33, 40, 24, 47)
        ..cubicTo(15, 40, 8, 37, 8, 25)
        ..close(),
      ink,
    );
  }

  @override
  bool shouldRepaint(_Mark oldDelegate) => oldDelegate.color != color;
}

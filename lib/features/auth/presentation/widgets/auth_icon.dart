import 'package:flutter/material.dart';

enum AuthGlyph {
  mail,
  lock,
  lockCheck,
  eye,
  eyeOff,
  arrow,
  person,
  phone,
  shield,
  card,
}

class AuthIcon extends StatelessWidget {
  const AuthIcon(this.glyph, {this.size = 20, this.color, super.key});

  final AuthGlyph glyph;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Center(
    widthFactor: 1,
    heightFactor: 1,
    child: CustomPaint(
      size: Size.square(size),
      painter: _AuthIconPainter(glyph, color ?? IconTheme.of(context).color!),
    ),
  );
}

class _AuthIconPainter extends CustomPainter {
  const _AuthIconPainter(this.glyph, this.color);

  final AuthGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();

    switch (glyph) {
      case AuthGlyph.mail:
        path.addRRect(_roundedRect(3, 5, 21, 19));
        path
          ..moveTo(3.6, 7)
          ..lineTo(12, 13)
          ..lineTo(20.4, 7);
      case AuthGlyph.lock:
      case AuthGlyph.lockCheck:
        path
          ..addRRect(_roundedRect(5, 10, 19, 21))
          ..moveTo(8, 10)
          ..lineTo(8, 7)
          ..cubicTo(8, 1.8, 16, 1.8, 16, 7)
          ..lineTo(16, 10);
        if (glyph == AuthGlyph.lockCheck) {
          path
            ..moveTo(9, 15.5)
            ..lineTo(11, 17.5)
            ..lineTo(15, 13.5);
        } else {
          path
            ..moveTo(12, 14.5)
            ..lineTo(12, 16.5);
        }
      case AuthGlyph.eye:
      case AuthGlyph.eyeOff:
        path
          ..moveTo(2.5, 12)
          ..cubicTo(7, 4, 17, 4, 21.5, 12)
          ..cubicTo(17, 20, 7, 20, 2.5, 12)
          ..close();
        if (glyph == AuthGlyph.eye) {
          canvas.drawCircle(const Offset(12, 12), 2.7, stroke);
        } else {
          path
            ..moveTo(4, 4)
            ..lineTo(20, 20);
        }
      case AuthGlyph.arrow:
        path
          ..moveTo(4.5, 12)
          ..lineTo(19, 12)
          ..moveTo(13.5, 6.5)
          ..lineTo(19, 12)
          ..lineTo(13.5, 17.5);
      case AuthGlyph.person:
        canvas.drawCircle(const Offset(12, 7.5), 3.5, stroke);
        path
          ..moveTo(4.5, 20)
          ..cubicTo(4.5, 12, 19.5, 12, 19.5, 20);
      case AuthGlyph.phone:
        path
          ..moveTo(5, 3)
          ..lineTo(8.5, 3)
          ..lineTo(10.2, 7.6)
          ..lineTo(7.9, 9.8)
          ..quadraticBezierTo(10.1, 13.9, 14.2, 16.1)
          ..lineTo(16.4, 13.8)
          ..lineTo(21, 15.5)
          ..lineTo(21, 19)
          ..quadraticBezierTo(21, 21.5, 18, 21)
          ..quadraticBezierTo(4, 19, 3, 6)
          ..quadraticBezierTo(2.8, 3, 5, 3)
          ..close();
      case AuthGlyph.shield:
        path
          ..moveTo(12, 3)
          ..lineTo(20, 6)
          ..lineTo(20, 11)
          ..quadraticBezierTo(20, 17.5, 12, 21)
          ..quadraticBezierTo(4, 17.5, 4, 11)
          ..lineTo(4, 6)
          ..close();
      case AuthGlyph.card:
        path
          ..addRRect(_roundedRect(3, 5, 21, 19))
          ..moveTo(12, 10)
          ..lineTo(17.5, 10)
          ..moveTo(12, 14)
          ..lineTo(16, 14);
        canvas.drawCircle(const Offset(7.6, 12), 1.5, stroke);
    }

    canvas.drawPath(path, stroke);
  }

  RRect _roundedRect(double left, double top, double right, double bottom) =>
      RRect.fromLTRBR(left, top, right, bottom, const Radius.circular(2.5));

  @override
  bool shouldRepaint(_AuthIconPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.glyph != glyph;
}

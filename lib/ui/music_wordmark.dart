import 'package:flutter/material.dart';

import 'palette.dart';

class MusicWordmark extends StatelessWidget {
    const MusicWordmark({super.key});

    @override
    Widget build(BuildContext context) => Semantics(
        header: true,
        label: 'music',
        child: const SizedBox(
            height: 48,
            child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: CustomPaint(size: Size(127, 34), painter: _WordmarkPainter()),
            ),
        ),
    );
}

class _WordmarkPainter extends CustomPainter {
    const _WordmarkPainter();

    // Draw on a shared baseline. The clipped shoulders keep the counters open at small sizes.
    static final _letters = Path()
        // m
        ..moveTo(3, 30)..lineTo(3, 13)..lineTo(7, 9)..lineTo(14, 9)
        ..lineTo(18, 13)..lineTo(22, 9)..lineTo(29, 9)..lineTo(33, 13)..lineTo(33, 30)
        ..moveTo(18, 13)..lineTo(18, 30)
        // u
        ..moveTo(42, 9)..lineTo(42, 24)..lineTo(46, 28)..lineTo(54, 28)
        ..lineTo(59, 23)..moveTo(59, 9)..lineTo(59, 30)
        // s
        ..moveTo(86, 9)..lineTo(70, 9)..lineTo(67, 12)..lineTo(67, 15)
        ..lineTo(70, 18)..lineTo(80, 18)..lineTo(83, 21)..lineTo(83, 25)
        ..lineTo(80, 28)..lineTo(64, 28)
        // i
        ..moveTo(93, 11)..lineTo(93, 30)
        // c
        ..moveTo(120, 9)..lineTo(107, 9)..lineTo(102, 14)..lineTo(102, 24)
        ..lineTo(106, 28)..lineTo(119, 28);

    @override
    void paint(Canvas canvas, Size size) {
        canvas.save();
        canvas.translate(5, 1);
        canvas.skew(-0.14, 0);
        final strokes = Paint()
            ..color = ShiyinColors.text
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.bevel
            ..strokeWidth = 4;
        canvas.drawPath(_letters, strokes);
        canvas.drawRect(const Rect.fromLTWH(90, 0, 6, 6), Paint()..color = ShiyinColors.cyan);
        canvas.restore();
    }

    @override
    bool shouldRepaint(_WordmarkPainter oldDelegate) => false;
}

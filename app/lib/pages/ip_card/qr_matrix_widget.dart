import 'package:flutter/material.dart';

/// Offline QR matrix renderer built for crisp Flutter paint & RepaintBoundary PNG export.
class QrMatrixWidget extends StatelessWidget {
  const QrMatrixWidget({
    super.key,
    required this.matrix,
    this.size = 96,
    this.foreground = const Color(0xFF141413),
    this.background = Colors.white,
  });

  final List<String> matrix;
  final double size;
  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _QrMatrixPainter(matrix: matrix, foreground: foreground, background: background),
      ),
    );
  }
}

class _QrMatrixPainter extends CustomPainter {
  const _QrMatrixPainter({
    required this.matrix,
    required this.foreground,
    required this.background,
  });

  final List<String> matrix;
  final Color foreground;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = background;
    canvas.drawRect(Offset.zero & size, bgPaint);

    if (matrix.isEmpty) return;
    final rows = matrix.length;
    final cols = matrix.first.length;
    if (cols == 0) return;

    final cellW = size.width / cols;
    final cellH = size.height / rows;
    final fgPaint = Paint()
      ..color = foreground
      ..isAntiAlias = false;

    for (var r = 0; r < rows; r++) {
      final row = matrix[r];
      var c = 0;
      while (c < row.length) {
        if (row[c] == '1') {
          final start = c;
          while (c < row.length && row[c] == '1') {
            c++;
          }
          final rect = Rect.fromLTWH(
            start * cellW,
            r * cellH,
            (c - start) * cellW + 0.25,
            cellH + 0.25,
          );
          canvas.drawRect(rect, fgPaint);
        } else {
          c++;
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrMatrixPainter oldDelegate) =>
      oldDelegate.matrix != matrix || oldDelegate.foreground != foreground || oldDelegate.background != background;
}

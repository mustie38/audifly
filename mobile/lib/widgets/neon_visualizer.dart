import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

/// Şu An Çalıyor ekranı için hafif, tema uyumlu 24 çubuklu neon ses dalgası.
/// Duraklatıldığında zamanlayıcı tamamen durur (%0 boşta CPU).
class NeonVisualizer extends StatefulWidget {
  final bool playing;
  final Color color1;
  final Color color2;
  final int barCount;
  final double height;

  const NeonVisualizer({
    super.key,
    required this.playing,
    required this.color1,
    required this.color2,
    this.barCount = 24,
    this.height = 38,
  });

  @override
  State<NeonVisualizer> createState() => _NeonVisualizerState();
}

class _NeonVisualizerState extends State<NeonVisualizer> {
  late List<double> _levels;
  final Random _rng = Random();
  Timer? _timer;
  double _phase = 0;

  @override
  void initState() {
    super.initState();
    _levels = List<double>.filled(widget.barCount, 0.08);
    if (widget.playing) _start();
  }

  @override
  void didUpdateWidget(covariant NeonVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing && _timer == null) {
      _start();
    } else if (!widget.playing && _timer != null) {
      _stop();
    }
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 60), (_) {
      if (!mounted) return;
      _phase += 0.24;
      setState(() {
        for (int i = 0; i < _levels.length; i++) {
          final norm = i / (_levels.length - 1);
          final env = sin(norm * pi); // ortadaki barlar daha enerjik
          final wave = 0.5 + 0.5 * sin(_phase * 1.4 + i * 0.55);
          final target = (0.12 + env * (0.45 * wave + 0.43 * _rng.nextDouble()))
              .clamp(0.08, 1.0);
          _levels[i] = _levels[i] * 0.55 + target * 0.45;
        }
      });
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    if (mounted) {
      setState(() {
        _levels = List<double>.filled(widget.barCount, 0.08);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: CustomPaint(
        painter: _VisualizerPainter(
          levels: _levels,
          color1: widget.color1,
          color2: widget.color2,
        ),
      ),
    );
  }
}

class _VisualizerPainter extends CustomPainter {
  final List<double> levels;
  final Color color1;
  final Color color2;

  _VisualizerPainter({
    required this.levels,
    required this.color1,
    required this.color2,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final n = levels.length;
    if (n == 0 || size.width <= 0 || size.height <= 0) return;
    final slot = size.width / n;
    final barW = (slot * 0.56).clamp(2.5, 8.0);
    final shader = LinearGradient(
      colors: [color1, color2],
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
    ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final paint = Paint()
      ..shader = shader
      ..style = PaintingStyle.fill;

    for (int i = 0; i < n; i++) {
      final bh = (levels[i] * size.height).clamp(3.0, size.height);
      final left = i * slot + (slot - barW) / 2;
      final top = (size.height - bh) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, barW, bh),
          const Radius.circular(3),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VisualizerPainter oldDelegate) => true;
}

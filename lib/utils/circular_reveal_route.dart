import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A [PageRouteBuilder] that reveals [builder] with an expanding circle
/// originating from [origin] in the Navigator's coordinate space, and reverses
/// smoothly back to [origin] when popped.
class CircularRevealPageRoute<T> extends PageRouteBuilder<T> {
  final Offset origin;
  final double initialRadius;
  final Curve curve;

  CircularRevealPageRoute({
    required WidgetBuilder builder,
    required this.origin,
    this.initialRadius = 0.0,
    this.curve = Curves.easeInOutCubic,
    Duration duration = const Duration(milliseconds: 650),
    Duration reverseDuration = const Duration(milliseconds: 650),
    RouteSettings? settings,
  }) : super(
          settings: settings,
          opaque: false,
          transitionDuration: duration,
          reverseTransitionDuration: reverseDuration,
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final t = curve.transform(animation.value);
            return ClipPath(
              clipper: CircularRevealClipper(
                center: origin,
                fraction: t,
                minRadius: initialRadius,
              ),
              child: child,
            );
          },
        );
}

class CircularRevealClipper extends CustomClipper<Path> {
  final Offset center;
  final double fraction;
  final double minRadius;

  const CircularRevealClipper({
    required this.center,
    required this.fraction,
    this.minRadius = 0.0,
  });

  @override
  Path getClip(Size size) {
    if (fraction >= 1.0) {
      return Path()..addRect(Offset.zero & size);
    }
    final maxRadius = _calcMaxRadius(size, center);
    final radius =
        minRadius + (maxRadius - minRadius) * fraction.clamp(0.0, 1.0);
    return Path()
      ..addOval(
        Rect.fromCircle(center: center, radius: math.max(0.0, radius)),
      );
  }

  static double _calcMaxRadius(Size size, Offset center) {
    final dx = math.max(center.dx.abs(), (size.width - center.dx).abs());
    final dy = math.max(center.dy.abs(), (size.height - center.dy).abs());
    return math.sqrt(dx * dx + dy * dy);
  }

  @override
  bool shouldReclip(covariant CircularRevealClipper oldClipper) {
    return oldClipper.center != center ||
        oldClipper.fraction != fraction ||
        oldClipper.minRadius != minRadius;
  }
}

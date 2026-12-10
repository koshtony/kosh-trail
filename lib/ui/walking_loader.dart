import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'theme.dart';

/// The app's loader: a hiker with a cap, backpack and trekking pole walking in place
/// while the trail and distant peaks scroll past.
///
/// A bare [Ticker] feeds a seconds clock to a [CustomPainter] through `repaint`, so
/// each frame repaints one small canvas and rebuilds no widgets. With the system
/// "remove animations" setting on, it holds a still mid-stride pose.
class WalkingLoader extends StatefulWidget {
  const WalkingLoader({super.key, this.size = 96, this.label, this.color});

  /// Height of the drawing; it is 1.6 × as wide to leave room for the trail.
  final double size;

  /// Optional caption under the hiker, also used as the semantics label.
  final String? label;

  /// Colour of the figure; defaults to the theme's `onSurface`.
  final Color? color;

  @override
  State<WalkingLoader> createState() => _WalkingLoaderState();
}

class _WalkingLoaderState extends State<WalkingLoader> with SingleTickerProviderStateMixin {
  final _clock = ValueNotifier<double>(HikerPose.stillSeconds);
  late final Ticker _ticker = createTicker((elapsed) => _clock.value = elapsed.inMicroseconds / 1e6);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still && _ticker.isActive) {
      _ticker.stop();
      _clock.value = HikerPose.stillSeconds;
    } else if (!still && !_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = TrailColors.of(context);
    final label = widget.label;
    return Semantics(
      container: true,
      label: label ?? 'Loading',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              size: Size(widget.size * 1.6, widget.size),
              painter: HikerPainter(
                clock: _clock,
                figure: widget.color ?? scheme.onSurface,
                accent: scheme.primary,
                ground: colors.muted,
              ),
            ),
          ),
          if (label != null) ...[
            const SizedBox(height: 10),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.muted, fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
    );
  }
}

/// Joint positions of the hiker at one instant, in a 100-unit box (y down, facing +x,
/// hip at x = 0).
///
/// Each leg spends half the cycle planted and half swinging. The planted boot slides
/// back at a constant speed, exactly the speed the trail scrolls, so it never skids;
/// the hip rides on the planted leg, which gives the natural bob.
class HikerPose {
  HikerPose._(
    this.hip,
    this.shoulder,
    this.head,
    this.nearLeg,
    this.farLeg,
    this.nearArm,
    this.farArm,
    this.poleTip,
    this.stanceIsNear,
  );

  static const groundY = 88.0;
  static const bootHalf = 1.6; // half the boot stroke, so the sole (not its centre) sits on the line
  static const thigh = 17.0; // the shin is the same length, which keeps the knee maths closed-form
  static const upperArm = 12.5, forearm = 11.5;
  static const torso = 23.0, neck = 8.5, headR = 6.0;
  static const pole = 36.0;
  static const cycleSeconds = 1.1;
  static const _deg = math.pi / 180;
  static const _maxReach = 26 * _deg; // leg angle at heel strike and toe-off
  static const _stanceFlex = 5 * _deg;
  static const _swingFlex = 55 * _deg;
  static const _armMax = 22 * _deg;
  static const _lean = 7 * _deg;

  static double _legLength(double flex) => 2 * thigh * math.cos(flex / 2);

  /// Boot offset ahead of / behind the hip at the ends of a step.
  static final double reach = _legLength(_stanceFlex) * math.sin(_maxReach);

  /// Ground the planted boot covers in one full cycle (two steps), so the trail
  /// scrolls at exactly walking speed.
  static final double cycleStride = 4 * reach;

  /// Clock value for the still frame: legs apart, both boots down.
  static const stillSeconds = 0.0;

  final Offset hip, shoulder, head, poleTip;
  final (Offset knee, Offset foot) nearLeg, farLeg;
  final (Offset elbow, Offset hand) nearArm, farArm;
  final bool stanceIsNear;

  /// One leg at its own phase [u] in [0, 1): planted for u < 0.5, swinging after.
  /// Returns the boot's offset from the hip and the knee flex.
  static (double, double) legState(double u) {
    if (u < 0.5) return (reach * (1 - 4 * u), _stanceFlex);
    final w = (u - 0.5) * 2;
    return (-reach * math.cos(math.pi * w), _stanceFlex + _swingFlex * math.sin(math.pi * w));
  }

  /// Knee and boot for a boot offset [x] and knee [flex], hanging from [hip].
  static (Offset, Offset) _leg(Offset hip, double x, double flex) {
    final len = _legLength(flex);
    final a = math.asin((x / len).clamp(-1.0, 1.0)); // hip-to-boot direction
    final thighAngle = a + flex / 2; // knee points forward
    final knee = hip + Offset(math.sin(thighAngle), math.cos(thighAngle)) * thigh;
    return (knee, hip + Offset(math.sin(a), math.cos(a)) * len);
  }

  static (Offset, Offset) _arm(Offset shoulder, double angle) {
    final elbow = shoulder + Offset(math.sin(angle), math.cos(angle)) * upperArm;
    final bend = angle + (25 + 25 * math.max(0, angle / _armMax)) * _deg;
    return (elbow, elbow + Offset(math.sin(bend), math.cos(bend)) * forearm);
  }

  /// Pose at gait progress [u] in cycles (wraps every 1.0; one cycle is two steps).
  factory HikerPose.at(double u) {
    u %= 1.0;
    final near = legState(u);
    final far = legState((u + 0.5) % 1.0);
    final stanceIsNear = u < 0.5;

    final planted = stanceIsNear ? near : far;
    final probe = _leg(Offset.zero, planted.$1, planted.$2);
    final hip = Offset(0, groundY - bootHalf - probe.$2.dy);

    // The swinging boot may not dip below the trail.
    (Offset, Offset) leg((double, double) state) {
      final l = _leg(hip, state.$1, state.$2);
      return (l.$1, Offset(l.$2.dx, math.min(l.$2.dy, groundY - bootHalf)));
    }

    final up = Offset(math.sin(_lean), -math.cos(_lean));
    final shoulder = hip + up * torso;
    final head = shoulder + up * neck;

    // Arms swing against the same-side leg.
    final nearArmAngle = -_armMax * near.$1 / reach;
    final nearArm = _arm(shoulder, nearArmAngle);
    final farArm = _arm(shoulder, -_armMax * far.$1 / reach);

    // Trekking pole in the near hand: reaches forward to plant as the arm swings
    // forward, trails behind as it pushes back. The tip stops at the ground.
    final hand = nearArm.$2;
    final psi = (nearArmAngle >= 0 ? 0.7 : 1.3) * nearArmAngle + 8 * _deg;
    final dir = Offset(math.sin(psi), math.cos(psi));
    final poleTip = hand + dir * math.min(pole, (groundY - hand.dy) / dir.dy);

    return HikerPose._(hip, shoulder, head, leg(near), leg(far), nearArm, farArm, poleTip, stanceIsNear);
  }
}

class HikerPainter extends CustomPainter {
  HikerPainter({required this.clock, required this.figure, required this.accent, required this.ground})
    : super(repaint: clock);

  final ValueListenable<double> clock;
  final Color figure, accent, ground;

  static const _markSpacingDivisor = 4; // trail marks per cycle, so the scroll loops seamlessly

  // Drawing constants, shared with the app logo (lib/ui/logo.dart).
  static const limbWidth = 5.0, farWidth = 4.6, torsoWidth = 6.5, poleWidth = 2.2, brimWidth = 2.4;

  /// Mixes: far limbs and the pole fade toward the ground colour, the bedroll toward the figure.
  static const farMix = 0.55, poleMix = 0.3, rollMix = 0.35;

  /// Backpack and bedroll in the torso's frame (hip at the origin, shoulder straight up).
  static const pack = Rect.fromLTRB(-12, -23, -2.5, -5), packRadius = 3.0;
  static const roll = Rect.fromLTRB(-13, -27, -2, -22.5), rollRadius = 2.2;

  /// Cap brim, from the head centre.
  static const brimFrom = Offset(2, -1.2), brimTo = Offset(10, -0.4);

  /// Boot sole, from the ankle.
  static const bootBack = 1.0, bootToe = 5.5;

  /// One period of the distant peaks, above a base line 3 units over the trail.
  static const peaksPeriod = 84.0;
  static const peaks = [
    Offset(0, 0),
    Offset(20, -30),
    Offset(30, -20),
    Offset(46, -42),
    Offset(66, -14),
    Offset(74, -22),
    Offset(84, 0),
  ];
  static const peaksAlpha = 0.16;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.height / 100;
    final w = size.width / s;
    final secs = clock.value;
    final cycles = secs / HikerPose.cycleSeconds;
    final walked = cycles * HikerPose.cycleStride;

    canvas.save();
    canvas.scale(s);
    _backdrop(canvas, w, walked * 0.12);
    _trail(canvas, w, walked);
    canvas.translate(w / 2 - 4, 0);
    _hiker(canvas, HikerPose.at(cycles));
    canvas.restore();
  }

  /// Horizontal fade so scrolling scenery enters and leaves softly.
  ui.Shader _fade(double w, Color c) => ui.Gradient.linear(
    Offset.zero,
    Offset(w, 0),
    [c.withValues(alpha: 0), c, c, c.withValues(alpha: 0)],
    const [0, 0.2, 0.8, 1],
  );

  double _edgeAlpha(double x, double w) {
    final f = x / w;
    if (f <= 0 || f >= 1) return 0;
    return math.min(1, math.min(f, 1 - f) / 0.2);
  }

  void _backdrop(Canvas canvas, double w, double offset) {
    const period = peaksPeriod;
    const base = HikerPose.groundY - 3;
    final path = Path();
    for (var x0 = -(offset % period) - period; x0 < w + period; x0 += period) {
      path.addPolygon([for (final p in peaks) Offset(x0 + p.dx, base + p.dy)], true);
    }
    canvas.drawPath(path, Paint()..shader = _fade(w, ground.withValues(alpha: peaksAlpha)));
  }

  void _trail(Canvas canvas, double w, double walked) {
    const y = HikerPose.groundY;
    canvas.drawLine(
      const Offset(0, y),
      Offset(w, y),
      Paint()
        ..shader = _fade(w, ground)
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    final spacing = HikerPose.cycleStride / _markSpacingDivisor;
    final mark = Paint()
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    for (var x = -(walked % spacing); x < w; x += spacing) {
      final a = _edgeAlpha(x + 2.5, w);
      if (a <= 0) continue;
      mark.color = ground.withValues(alpha: 0.75 * a);
      canvas.drawLine(Offset(x, y + 5), Offset(x + 5, y + 5), mark);
    }
  }

  void _hiker(Canvas canvas, HikerPose pose) {
    final limb = Paint()
      ..color = figure
      ..strokeWidth = limbWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final far = Paint()
      ..color = Color.lerp(figure, ground, farMix)!
      ..strokeWidth = farWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final fill = Paint()..color = accent;

    // Contact shadow.
    canvas.drawOval(
      Rect.fromCenter(center: Offset(pose.hip.dx, HikerPose.groundY + 0.5), width: 26, height: 3.2),
      Paint()..color = figure.withValues(alpha: 0.14),
    );

    _drawLeg(canvas, pose.hip, pose.farLeg, far);
    _drawLimb(canvas, pose.shoulder, pose.farArm, far);

    // Backpack, drawn in the torso's frame (leaning forward), with a bedroll on top.
    canvas.save();
    canvas.translate(pose.hip.dx, pose.hip.dy);
    canvas.rotate(math.atan2(pose.shoulder.dx - pose.hip.dx, pose.hip.dy - pose.shoulder.dy));
    canvas.drawRRect(RRect.fromRectAndRadius(pack, const Radius.circular(packRadius)), fill);
    canvas.drawRRect(
      RRect.fromRectAndRadius(roll, const Radius.circular(rollRadius)),
      Paint()..color = Color.lerp(accent, figure, rollMix)!,
    );
    canvas.restore();

    canvas.drawLine(pose.hip, pose.shoulder, limb..strokeWidth = torsoWidth);
    limb.strokeWidth = limbWidth;
    _drawLeg(canvas, pose.hip, pose.nearLeg, limb);

    // Head and cap with a forward brim.
    canvas.drawCircle(pose.head, HikerPose.headR, Paint()..color = figure);
    final cap = Rect.fromCircle(center: pose.head.translate(0, -0.6), radius: HikerPose.headR + 0.6);
    canvas.drawArc(cap, math.pi, math.pi, true, fill);
    canvas.drawLine(
      pose.head + brimFrom,
      pose.head + brimTo,
      Paint()
        ..color = accent
        ..strokeWidth = brimWidth
        ..strokeCap = StrokeCap.round,
    );

    // Pole first so the near arm grips over it.
    canvas.drawLine(
      pose.nearArm.$2,
      pose.poleTip,
      Paint()
        ..color = Color.lerp(figure, ground, poleMix)!
        ..strokeWidth = poleWidth
        ..strokeCap = StrokeCap.round,
    );
    _drawLimb(canvas, pose.shoulder, pose.nearArm, limb);
  }

  void _drawLimb(Canvas canvas, Offset root, (Offset, Offset) joints, Paint paint) {
    canvas.drawPath(
      Path()
        ..moveTo(root.dx, root.dy)
        ..lineTo(joints.$1.dx, joints.$1.dy)
        ..lineTo(joints.$2.dx, joints.$2.dy),
      paint,
    );
  }

  void _drawLeg(Canvas canvas, Offset hip, (Offset, Offset) leg, Paint paint) {
    _drawLimb(canvas, hip, leg, paint);
    final foot = leg.$2;
    final boot = Paint()
      ..color = paint.color
      ..strokeWidth = HikerPose.bootHalf * 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(foot.translate(-bootBack, 0), foot.translate(bootToe, 0), boot);
  }

  @override
  bool shouldRepaint(HikerPainter old) =>
      old.clock != clock || old.figure != figure || old.accent != accent || old.ground != ground;
}

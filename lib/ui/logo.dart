import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'walking_loader.dart';

/// The kosh-trail mark: the loader's hiker (cap, backpack, trekking pole) mid-stride
/// on the trail, distant peaks behind, on a black badge.
///
/// The figure is computed from [HikerPose] and [HikerPainter]'s constants, so the logo
/// is the loader's pose frozen at [phase]. This file is the single source of the
/// artwork: [KoshLogo] paints it in the app, and `tool/generate_icons_test.dart` writes
/// the Android adaptive-icon vectors, the themed and notification icons, and the PNGs.
abstract final class LogoArt {
  /// Adaptive-icon grid: 108 × 108. Launchers show roughly the middle 72; the hiker
  /// sits inside the centred 66-unit safe circle.
  static const double viewport = 108;

  /// How far the in-app badge zooms in so it frames the art like a launcher does.
  static const double launcherZoom = viewport / 72;

  static const Color backgroundTop = Color(0xFF10261A);
  static const Color backgroundBottom = Color(0xFF000000);

  // The loader's colours on the dark theme.
  static const Color figure = Color(0xFFF5F5F5);
  static const Color accent = Color(0xFF32D74B);
  static const Color ground = Color(0xFF8A939E);

  /// Gait phase drawn: both boots down, the pole arm forward with the pole planted.
  static const double phase = 0.5;

  /// The hiker's farthest point from the badge centre (safe circle is 33).
  static const double reach = 30.5;

  static final HikerPose pose = HikerPose.at(phase);

  /// Pole planted: from the hand along the loader's pole angle down to the trail.
  static final Offset poleTip = () {
    final hand = pose.nearArm.$2;
    final d = pose.poleTip - hand;
    return hand + d * ((HikerPose.groundY - hand.dy) / d.dy);
  }();

  static final double _packAngle = math.atan2(pose.shoulder.dx - pose.hip.dx, pose.hip.dy - pose.shoulder.dy);

  static Offset _packPoint(Offset p) {
    final c = math.cos(_packAngle), s = math.sin(_packAngle);
    return pose.hip + Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
  }

  /// Loader units -> grid: centred on the figure, scaled so it reaches [reach].
  static final ({Offset centre, double scale}) _fit = () {
    final pts = <Offset>[
      pose.head - const Offset(0, HikerPose.headR + 1),
      pose.head + HikerPainter.brimTo,
      for (final leg in [pose.nearLeg, pose.farLeg]) ...[
        leg.$2 - const Offset(HikerPainter.bootBack, 0),
        leg.$2 + const Offset(HikerPainter.bootToe, 0),
      ],
      poleTip,
      for (final r in [HikerPainter.pack, HikerPainter.roll])
        for (final c in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) _packPoint(c),
    ];
    final box = Rect.fromPoints(pts.first, pts.first);
    final b = pts.fold(box, (r, p) => r.expandToInclude(Rect.fromPoints(p, p)));
    final far = pts.map((p) => (p - b.center).distance).reduce(math.max) + HikerPainter.torsoWidth / 2;
    return (centre: b.center, scale: reach / far);
  }();

  static double get scale => _fit.scale;
  static Offset g(Offset p) => (p - _fit.centre) * _fit.scale + const Offset(viewport / 2, viewport / 2);

  static String _n(double v) {
    final t = v.toStringAsFixed(2);
    return t.contains('.') ? t.replaceFirst(RegExp(r'\.?0+$'), '') : t;
  }

  static String _xy(Offset p) => '${_n(p.dx)},${_n(p.dy)}';

  static String _poly(List<Offset> pts) =>
      'M${_xy(g(pts.first))} ${[for (final p in pts.skip(1)) 'L${_xy(g(p))}'].join(' ')}';

  static String _ellipse(Offset c, double rx, double ry) {
    final a = g(c - Offset(rx, 0)), b = g(c + Offset(rx, 0));
    final r = '${_n(rx * scale)},${_n(ry * scale)}';
    return 'M${_xy(a)} A$r 0 1,0 ${_xy(b)} A$r 0 1,0 ${_xy(a)} Z';
  }

  /// A rounded rectangle in the torso frame (it leans with the hiker).
  static String _packRect(Rect r, double radius) {
    String p(double x, double y) => _xy(g(_packPoint(Offset(x, y))));
    final a = 'A${_n(radius * scale)},${_n(radius * scale)} 0 0,1';
    final (l, t, rt, b, k) = (r.left, r.top, r.right, r.bottom, radius);
    return 'M${p(l + k, t)} L${p(rt - k, t)} $a ${p(rt, t + k)} L${p(rt, b - k)} $a ${p(rt - k, b)} '
        'L${p(l + k, b)} $a ${p(l, b - k)} L${p(l, t + k)} $a ${p(l + k, t)} Z';
  }

  static LogoLayer _line(List<Offset> pts, Color c, double width, {double mono = 1}) =>
      LogoLayer(_poly(pts), stroke: c, strokeWidth: width * scale, mono: mono);

  /// Distant peaks, the trail and its marks, and the hiker's shadow, full-bleed.
  static final List<LogoLayer> scene = () {
    const y = HikerPose.groundY;
    // Badge edges (grid x 0 and 108) in loader units.
    final x0 = _fit.centre.dx - viewport / 2 / scale, x1 = _fit.centre.dx + viewport / 2 / scale;
    // Peaks profile clipped to the badge; a summit sits behind the hiker's back.
    final base = y - 3;
    double peakY(double x) {
      const per = HikerPainter.peaksPeriod;
      final u = (x - (pose.hip.dx - 58)) % per;
      final pk = HikerPainter.peaks;
      for (var i = 1; i < pk.length; i++) {
        if (u <= pk[i].dx) {
          final t = (u - pk[i - 1].dx) / (pk[i].dx - pk[i - 1].dx);
          return base + pk[i - 1].dy + (pk[i].dy - pk[i - 1].dy) * t;
        }
      }
      return base;
    }

    final xs = <double>{x0, x1};
    for (var k = -2; k <= 2; k++) {
      for (final p in HikerPainter.peaks) {
        final x = pose.hip.dx - 58 + k * HikerPainter.peaksPeriod + p.dx;
        if (x > x0 && x < x1) xs.add(x);
      }
    }
    final sorted = xs.toList()..sort();
    final ridge = [Offset(x0, y), for (final x in sorted) Offset(x, peakY(x)), Offset(x1, y)]; // down to the trail

    final spacing = HikerPose.cycleStride / 4;
    final marks = [
      for (var x = pose.hip.dx - spacing * 0.5 - spacing * 6; x < x1; x += spacing)
        if (x > x0) 'M${_xy(g(Offset(x, y + 5)))} L${_xy(g(Offset(math.min(x + 5, x1), y + 5)))}',
    ].join(' ');

    return [
      LogoLayer('${_poly(ridge)} Z', fill: ground.withValues(alpha: HikerPainter.peaksAlpha + 0.06), mono: 0.3),
      _line([Offset(x0, y), Offset(x1, y)], ground, 2, mono: 1),
      LogoLayer(marks, stroke: ground.withValues(alpha: 0.75), strokeWidth: 1.8 * scale, mono: 0.6),
      LogoLayer(_ellipse(Offset(pose.hip.dx, y + 0.5), 13, 1.6), fill: figure.withValues(alpha: 0.14), mono: 0),
    ];
  }();

  /// The hiker, back to front as the loader paints it.
  static final List<LogoLayer> hiker = () {
    final far = Color.lerp(figure, ground, HikerPainter.farMix)!;
    final pole = Color.lerp(figure, ground, HikerPainter.poleMix)!;
    final roll = Color.lerp(accent, figure, HikerPainter.rollMix)!;
    LogoLayer boot((Offset, Offset) leg, Color c) => _line(
      [leg.$2 - const Offset(HikerPainter.bootBack, 0), leg.$2 + const Offset(HikerPainter.bootToe, 0)],
      c,
      HikerPose.bootHalf * 2,
    );
    final head = pose.head;
    final capR = HikerPose.headR + 0.6;
    final capC = head.translate(0, -0.6);
    final cap =
        'M${_xy(g(capC - Offset(capR, 0)))} A${_n(capR * scale)},${_n(capR * scale)} 0 0,1 '
        '${_xy(g(capC + Offset(capR, 0)))} Z';
    return [
      _line([pose.hip, pose.farLeg.$1, pose.farLeg.$2], far, HikerPainter.farWidth, mono: 0.6),
      boot(pose.farLeg, far),
      _line([pose.shoulder, pose.farArm.$1, pose.farArm.$2], far, HikerPainter.farWidth, mono: 0.6),
      LogoLayer(_packRect(HikerPainter.pack, HikerPainter.packRadius), fill: accent),
      LogoLayer(_packRect(HikerPainter.roll, HikerPainter.rollRadius), fill: roll),
      _line([pose.hip, pose.shoulder], figure, HikerPainter.torsoWidth),
      _line([pose.hip, pose.nearLeg.$1, pose.nearLeg.$2], figure, HikerPainter.limbWidth),
      boot(pose.nearLeg, figure),
      LogoLayer(_ellipse(head, HikerPose.headR, HikerPose.headR), fill: figure),
      LogoLayer(cap, fill: accent),
      _line([head + HikerPainter.brimFrom, head + HikerPainter.brimTo], accent, HikerPainter.brimWidth),
      _line([pose.nearArm.$2, poleTip], pole, HikerPainter.poleWidth),
      _line([pose.shoulder, pose.nearArm.$1, pose.nearArm.$2], figure, HikerPainter.limbWidth),
    ];
  }();

  static final List<LogoLayer> layers = [...scene, ...hiker];
}

/// One filled or stroked shape of the artwork, as absolute SVG path data
/// (M, L, H, V, C, Q, A and Z, upper-case only).
@immutable
class LogoLayer {
  const LogoLayer(this.d, {this.fill, this.stroke, this.strokeWidth = 0, this.mono = 1});

  final String d;
  final Color? fill;
  final Color? stroke;
  final double strokeWidth;

  /// Opacity in the one-colour icons (themed launcher icon); 0 leaves it out.
  final double mono;

  /// The same shape in one colour (themed and notification icons).
  LogoLayer tinted(Color c, {double widthScale = 1}) => LogoLayer(
    d,
    fill: fill == null ? null : c.withValues(alpha: c.a * mono),
    stroke: stroke == null ? null : c.withValues(alpha: c.a * mono),
    strokeWidth: strokeWidth * widthScale,
    mono: mono,
  );
}

/// The app icon as a widget: the same rounded-square badge the launcher shows.
class KoshLogo extends StatelessWidget {
  const KoshLogo({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: 'kosh-trail logo',
      child: CustomPaint(size: Size.square(size), painter: LogoPainter()),
    );
  }
}

class LogoPainter extends CustomPainter {
  LogoPainter({this.background = true, this.corner = 0.23, this.zoom = LogoArt.launcherZoom});

  /// Paint the night-sky gradient behind the art.
  final bool background;

  /// Corner radius as a fraction of the side; 0 for a full square.
  final double corner;

  /// Scale of the 108 grid inside the canvas; [LogoArt.launcherZoom] frames it
  /// like a launcher, 1 shows the whole grid.
  final double zoom;

  static final List<Path> _paths = [for (final l in LogoArt.layers) parseSvgPath(l.d)];

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final rect = Offset.zero & Size.square(s);
    canvas.save();
    if (corner > 0) canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(s * corner)));
    if (background) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(Offset(s / 2, 0), Offset(s / 2, s), const [
            LogoArt.backgroundTop,
            LogoArt.backgroundBottom,
          ]),
      );
    }
    final k = s / LogoArt.viewport * zoom;
    canvas.translate(s / 2, s / 2);
    canvas.scale(k);
    canvas.translate(-LogoArt.viewport / 2, -LogoArt.viewport / 2);
    for (var i = 0; i < LogoArt.layers.length; i++) {
      final l = LogoArt.layers[i];
      if (l.fill case final c?) canvas.drawPath(_paths[i], Paint()..color = c);
      if (l.stroke case final c?) {
        canvas.drawPath(
          _paths[i],
          Paint()
            ..color = c
            ..style = PaintingStyle.stroke
            ..strokeWidth = l.strokeWidth
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LogoPainter old) => old.background != background || old.corner != corner || old.zoom != zoom;
}

/// Parses the absolute SVG path subset used by [LogoArt].
Path parseSvgPath(String d) {
  final tokens = RegExp(r'[A-Za-z]|-?\d*\.?\d+').allMatches(d).map((m) => m.group(0)!).toList();
  final path = Path();
  var i = 0;
  var cx = 0.0, cy = 0.0;
  double n() => double.parse(tokens[i++]);
  bool hasNumber() => i < tokens.length && !RegExp(r'^[A-Za-z]$').hasMatch(tokens[i]);
  while (i < tokens.length) {
    final cmd = tokens[i++];
    do {
      switch (cmd) {
        case 'M':
          path.moveTo(cx = n(), cy = n());
        case 'L':
          path.lineTo(cx = n(), cy = n());
        case 'H':
          path.lineTo(cx = n(), cy);
        case 'V':
          path.lineTo(cx, cy = n());
        case 'C':
          path.cubicTo(n(), n(), n(), n(), cx = n(), cy = n());
        case 'Q':
          path.quadraticBezierTo(n(), n(), cx = n(), cy = n());
        case 'A':
          final rx = n(), ry = n(), rot = n(), large = n() != 0, sweep = n() != 0;
          path.arcToPoint(
            Offset(cx = n(), cy = n()),
            radius: Radius.elliptical(rx, ry),
            rotation: rot,
            largeArc: large,
            clockwise: sweep,
          );
        case 'Z':
          path.close();
        default:
          throw FormatException('Unsupported path command $cmd in "$d"');
      }
    } while (cmd != 'Z' && hasNumber());
  }
  return path;
}

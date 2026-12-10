import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../core/models.dart';
import 'theme.dart';

/// Live proximity radar: north-up, centred on this phone, with guide / member range rings.
/// [full] fills the whole box (rings run out to the edges) instead of one square circle.
class GroupRadar extends StatelessWidget {
  const GroupRadar({super.key, this.full = false, this.range});

  final bool full;

  /// Fixed range in metres for the main ring (null = fit the group).
  final ValueListenable<double?>? range;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final paint = RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: RadarPainter(
          controller: c,
          colors: TrailColors.of(context),
          textColor: scheme.onSurface,
          background: scheme.surfaceContainerLowest,
          ring: scheme.outlineVariant,
          full: full,
          range: range,
        ),
      ),
    );
    return full ? SizedBox.expand(child: paint) : AspectRatio(aspectRatio: 1, child: paint);
  }
}

class RadarPainter extends CustomPainter {
  RadarPainter({
    required this.controller,
    required this.colors,
    required this.textColor,
    required this.background,
    required this.ring,
    this.full = false,
    this.range,
  }) : super(repaint: Listenable.merge([controller.group, controller.config, controller.telemetry, ?range]));

  final KoshController controller;
  final TrailColors colors;
  final Color textColor, background, ring;
  final bool full;
  final ValueListenable<double?>? range;

  static const ranges = [10.0, 25.0, 50.0, 75.0, 100.0, 150.0, 200.0, 300.0, 500.0, 750.0, 1000.0, 2000.0, 5000.0];

  /// Main ring that fits both distance limits and everyone heard.
  static double autoRange(KoshConfig cfg, GroupSnapshot g) {
    var farthest = 0.0;
    for (final p in g.peers) {
      if (p.seen && p.distM != null) farthest = math.max(farthest, p.distM!);
    }
    final want = [cfg.guideMaxM * 1.25, cfg.peerMaxM * 1.25, farthest * 1.1, 25.0].reduce(math.max);
    return ranges.firstWhere((r) => r >= want, orElse: () => ranges.last);
  }

  /// The listed range closest to [m] (on a log scale, as pinching feels).
  static double nearestRange(double m) {
    final l = math.log(math.max(m, 1));
    return ranges.reduce((a, b) => (math.log(a) - l).abs() <= (math.log(b) - l).abs() ? a : b);
  }

  /// One step in ([by] < 0, smaller range) or out from [current].
  static double stepRange(double current, int by) {
    final i = ranges.indexOf(nearestRange(current));
    return ranges[(i + by).clamp(0, ranges.length - 1)];
  }

  final _fill = Paint();
  final _stroke = Paint()..style = PaintingStyle.stroke;

  TextPainter _text(String s, double size, Color color, {FontWeight w = FontWeight.w700}) => TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(color: color, fontSize: size, fontWeight: w, fontFamily: mono, fontFeatures: tabular),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final g = controller.group.value;
    final cfg = controller.config.value;
    final selfFix = controller.telemetry.value.hasFix;
    if (size.isEmpty) return;
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2 - (full ? 22 : 14);
    final range = this.range?.value ?? autoRange(cfg, g);
    final px = radius / range;

    if (full) {
      _fullRings(canvas, size, center, radius, range);
    } else {
      canvas.drawCircle(center, radius, _fill..color = background);
      canvas.drawCircle(
        center,
        radius,
        _stroke
          ..color = ring
          ..strokeWidth = 2,
      );
      _stroke.strokeWidth = 1;
      canvas.drawLine(center - Offset(0, radius), center + Offset(0, radius), _stroke);
      canvas.drawLine(center - Offset(radius, 0), center + Offset(radius, 0), _stroke);
      for (var f = 0.25; f < 1.0; f += 0.25) {
        canvas.drawCircle(center, radius * f, _stroke..color = ring.withValues(alpha: 0.5));
      }
    }

    _dashedRing(canvas, center, cfg.guideMaxM * px, colors.guide, 'guide ${cfg.guideMaxM.round()} m', -0.9);
    _dashedRing(canvas, center, cfg.peerMaxM * px, colors.warn, 'near ${cfg.peerMaxM.round()} m', -2.2);

    final n = _text('N', 13, textColor, w: FontWeight.w900);
    n.paint(canvas, center - Offset(n.width / 2, radius - 2));
    if (!full) {
      final r = _text('${range.round()} m', 11, colors.muted);
      r.paint(canvas, center + Offset(radius - r.width - 4, 4));
    }

    // Guide palette index from the roster (stable colours per guide).
    final guideIds = <int>[
      ...cfg.roster.where((e) => e.guide).map((e) => e.id),
      if (g.selfIsGuide && !cfg.roster.any((e) => e.id == g.selfId)) g.selfId,
    ]..sort();
    int paletteIndex(int guideId) => guideId == 0 ? -1 : guideIds.indexOf(guideId);

    // Anyone past the edge sits on it (their label still gives the distance).
    double edge(Offset dir) {
      if (!full) return range * 1.04 * px;
      final hw = size.width / 2 - 20, hh = size.height / 2 - 26;
      var t = double.infinity;
      if (dir.dx.abs() > 1e-6) t = math.min(t, hw / dir.dx.abs());
      if (dir.dy.abs() > 1e-6) t = math.min(t, hh / dir.dy.abs());
      return t;
    }

    Offset? posOf(PeerInfo p) {
      if (!p.seen || p.distM == null || p.bearing == null) return null;
      final b = p.bearing! * math.pi / 180;
      final dir = Offset(math.sin(b), -math.cos(b));
      return center + dir * math.min(p.distM! * px, edge(dir));
    }

    final positions = <int, Offset>{for (final p in g.peers) p.id: ?posOf(p)};
    if (selfFix) positions[g.selfId] = center;

    // Guide -> member tethers.
    for (final p in g.peers) {
      if (p.guide || p.guideId == 0) continue;
      final a = positions[p.id], b = positions[p.guideId];
      if (a == null || b == null) continue;
      canvas.drawLine(
        a,
        b,
        _stroke
          ..color = colors.memberColor(paletteIndex(p.guideId)).withValues(alpha: 0.35)
          ..strokeWidth = 2,
      );
    }

    final alerting = g.alertingIds;
    for (final p in g.peers) {
      final o = positions[p.id];
      if (o == null) continue;
      final stale = p.stale;
      final color = stale ? colors.muted : (p.guide ? colors.guide : colors.memberColor(paletteIndex(p.guideId)));
      if (alerting.contains(p.id)) {
        canvas.drawCircle(
          o,
          17,
          _stroke
            ..color = colors.offTrail
            ..strokeWidth = 3.5,
        );
      }
      if (p.guide) {
        final path = Path()
          ..moveTo(o.dx, o.dy - 11)
          ..lineTo(o.dx + 11, o.dy)
          ..lineTo(o.dx, o.dy + 11)
          ..lineTo(o.dx - 11, o.dy)
          ..close();
        canvas.drawPath(
          path,
          stale
              ? (_stroke
                  ..color = color
                  ..strokeWidth = 2.5)
              : (_fill..color = color),
        );
      } else if (stale) {
        canvas.drawCircle(
          o,
          8,
          _stroke
            ..color = color
            ..strokeWidth = 2.5,
        );
      } else {
        canvas.drawCircle(o, 9, _fill..color = color);
      }
      final label = _text(
        '${p.label}${stale || p.fading ? ' ?' : ''} ${p.distM == null ? '' : '${p.distM!.round()}m'}',
        11.5,
        textColor,
      );
      final lp = o + Offset(-label.width / 2, 13);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(lp.dx - 3, lp.dy - 1, label.width + 6, label.height + 2),
          const Radius.circular(3),
        ),
        _fill..color = background.withValues(alpha: 0.8),
      );
      label.paint(canvas, lp);
    }

    // This phone.
    if (g.selfIsGuide) {
      final path = Path()
        ..moveTo(center.dx, center.dy - 12)
        ..lineTo(center.dx + 12, center.dy)
        ..lineTo(center.dx, center.dy + 12)
        ..lineTo(center.dx - 12, center.dy)
        ..close();
      canvas.drawPath(path, _fill..color = colors.guide);
      canvas.drawPath(
        path,
        _stroke
          ..color = textColor
          ..strokeWidth = 2,
      );
    } else {
      canvas.drawCircle(center, 10, _fill..color = textColor);
      canvas.drawCircle(center, 7, _fill..color = colors.position);
    }
    if (!selfFix) {
      final w = _text('no GPS fix', 12, colors.warn);
      _backed(canvas, w, center + Offset(-w.width / 2, 18));
    }
  }

  /// Full page: rings every quarter of the range out to the corners, the range ring
  /// strong, each whole-metre ring labelled along the longer axis.
  void _fullRings(Canvas canvas, Size size, Offset center, double radius, double range) {
    canvas.drawRect(Offset.zero & size, _fill..color = background);
    _stroke
      ..color = ring.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(center.dx, 0), Offset(center.dx, size.height), _stroke);
    canvas.drawLine(Offset(0, center.dy), Offset(size.width, center.dy), _stroke);
    final reach = (Offset(size.width, size.height) / 2).distance;
    final tall = size.height >= size.width;
    for (var q = 1; radius * q / 4 <= reach; q += q < 4 ? 1 : 2) {
      final f = q / 4;
      final main = q == 4;
      canvas.drawCircle(
        center,
        radius * f,
        _stroke
          ..color = main ? ring : ring.withValues(alpha: 0.5)
          ..strokeWidth = main ? 2 : 1,
      );
      final m = range * f;
      if (q.isOdd || m != m.roundToDouble()) continue;
      final tp = _text('${m.round()} m', 11, main ? textColor : colors.muted);
      final at = tall ? center + Offset(4, radius * f - tp.height - 2) : center + Offset(radius * f - tp.width - 4, 3);
      _backed(canvas, tp, at);
    }
  }

  void _dashedRing(Canvas canvas, Offset c, double r, Color color, String label, double labelAngle) {
    if (r <= 4) return;
    final p = _stroke
      ..color = color
      ..strokeWidth = 2.5;
    final rect = Rect.fromCircle(center: c, radius: r);
    const dashes = 48;
    const sweep = 2 * math.pi / dashes;
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, i * sweep, sweep * 0.55, false, p);
    }
    final tp = _text(label, 11, color);
    final at = c + Offset(math.cos(labelAngle) * r, math.sin(labelAngle) * r);
    _backed(canvas, tp, at + const Offset(4, -14));
  }

  /// Paints [tp] on a small background box so it stays readable over rings.
  void _backed(Canvas canvas, TextPainter tp, Offset at) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(at.dx - 3, at.dy - 1, tp.width + 6, tp.height + 2),
        const Radius.circular(3),
      ),
      _fill..color = background.withValues(alpha: 0.85),
    );
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(RadarPainter old) =>
      old.controller != controller ||
      old.colors != colors ||
      old.textColor != textColor ||
      old.background != background ||
      old.ring != ring ||
      old.full != full ||
      old.range != range;
}

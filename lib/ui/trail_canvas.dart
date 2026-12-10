import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../core/models.dart';
import '../core/trail_geometry.dart';
import 'theme.dart';
import 'walking_loader.dart';
import 'widgets.dart';

typedef MapTransform = ({Offset center, double scale});

/// Pan/zoom state for the trail canvas. Auto-fit keeps the trail and the hiker in view
/// until the user gestures; double-tap or the fit button restores it. Follow keeps the
/// hiker in the middle at the chosen zoom.
class MapViewController extends ChangeNotifier {
  MapViewController();

  /// Starts where [other] is (opening full screen keeps the view).
  MapViewController.from(MapViewController other)
    : autoFit = other.autoFit,
      followMe = other.followMe,
      center = other.center,
      scale = other.scale;

  bool autoFit = true;
  bool followMe = false;
  Offset center = Offset.zero;
  double scale = 2; // px per metre

  Offset _startFocal = Offset.zero;
  Offset _startCenter = Offset.zero;
  double _startScale = 1;

  static const double minScale = 0.02;
  static const double maxScale = 40;

  MapTransform effective(Size size, TrailGeometry g, Offset? pos, double corridorM) {
    if (followMe && pos != null) return (center: pos, scale: scale);
    if (!autoFit) return (center: center, scale: scale);
    Rect? r;
    if (!g.isEmpty) r = g.bounds;
    if (pos != null) {
      final p = Rect.fromCircle(center: pos, radius: 30);
      r = r == null ? p : r.expandToInclude(p);
    }
    if (r == null || size.isEmpty) return (center: Offset.zero, scale: 2);
    r = r.inflate(math.max(corridorM, 15));
    final s = math.min(size.width / math.max(r.width, 60), size.height / math.max(r.height, 60));
    return (center: r.center, scale: s.clamp(minScale, maxScale).toDouble());
  }

  void beginGesture(MapTransform current, Offset focal) {
    autoFit = false;
    followMe = false;
    center = current.center;
    scale = current.scale;
    _startFocal = focal;
    _startCenter = current.center;
    _startScale = current.scale;
  }

  void updateGesture(Size size, double factor, Offset focal) {
    final half = Offset(size.width / 2, size.height / 2);
    final s = (_startScale * factor).clamp(minScale, maxScale).toDouble();
    // Keep the world point under the initial focal point under the finger.
    final anchor = _startCenter + (_startFocal - half) / _startScale;
    center = anchor - (focal - half) / s;
    scale = s;
    notifyListeners();
  }

  /// Zoom buttons: the middle of the map (the hiker, when following) stays put.
  void zoomBy(MapTransform current, double factor) {
    autoFit = false;
    center = current.center;
    scale = (current.scale * factor).clamp(minScale, maxScale).toDouble();
    notifyListeners();
  }

  /// Keeps the hiker centred; zooms in to at least 1 px per metre.
  void follow(MapTransform current) {
    autoFit = false;
    followMe = true;
    center = current.center;
    scale = math.max(current.scale, 1.0).clamp(minScale, maxScale).toDouble();
    notifyListeners();
  }

  void reset() {
    autoFit = true;
    followMe = false;
    notifyListeners();
  }
}

class TrailCanvas extends StatefulWidget {
  const TrailCanvas({super.key, this.view, this.onExpand, this.fullScreen = false});

  /// View state owned by the caller (full-screen page); the canvas makes its own when null.
  final MapViewController? view;

  /// Shows a full-screen button; gets the current view so the big map starts there.
  final void Function(MapViewController view)? onExpand;

  /// Adds the follow-me button (room for it on a full screen).
  final bool fullScreen;

  @override
  State<TrailCanvas> createState() => _TrailCanvasState();
}

class _TrailCanvasState extends State<TrailCanvas> {
  late final MapViewController view = widget.view ?? MapViewController();
  Size _size = Size.zero;

  @override
  void dispose() {
    if (widget.view == null) view.dispose();
    super.dispose();
  }

  Offset? _pos(KoshController c) {
    final t = c.telemetry.value;
    final proj = c.geometry.projection;
    return (proj != null && t.hasFix && t.lat != null) ? proj.project(t.lat!, t.lon!) : null;
  }

  MapTransform _current(KoshController c) =>
      view.effective(_size, c.geometry, _pos(c), c.corridorPreview.value ?? c.config.value.offTrailM);

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    const gap = SizedBox(height: 6);
    return LayoutBuilder(
      builder: (context, box) {
        _size = box.biggest;
        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: (d) => view.beginGesture(_current(c), d.localFocalPoint),
              onScaleUpdate: (d) => view.updateGesture(_size, d.scale, d.localFocalPoint),
              onDoubleTap: view.reset,
              child: RepaintBoundary(
                child: CustomPaint(
                  isComplex: true,
                  willChange: true,
                  painter: TrailPainter(
                    controller: c,
                    view: view,
                    colors: colors,
                    textColor: scheme.onSurface,
                    background: scheme.surfaceContainerLowest,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 10,
              bottom: 10,
              child: ListenableBuilder(
                listenable: view,
                builder: (context, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.onExpand != null) ...[
                      MapButton(
                        tooltip: 'Full screen',
                        icon: Icons.open_in_full,
                        onPressed: () => widget.onExpand!(view),
                      ),
                      gap,
                    ],
                    MapButton(tooltip: 'Zoom in', icon: Icons.add, onPressed: () => view.zoomBy(_current(c), 1.6)),
                    gap,
                    MapButton(
                      tooltip: 'Zoom out',
                      icon: Icons.remove,
                      onPressed: () => view.zoomBy(_current(c), 1 / 1.6),
                    ),
                    if (widget.fullScreen) ...[
                      gap,
                      MapButton(
                        tooltip: 'Follow me',
                        icon: Icons.my_location,
                        active: view.followMe,
                        onPressed: () => view.follow(_current(c)),
                      ),
                    ],
                    if (widget.fullScreen || !view.autoFit) ...[
                      gap,
                      MapButton(
                        tooltip: 'Fit trail',
                        icon: Icons.fit_screen,
                        active: view.autoFit,
                        onPressed: view.reset,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Positioned(left: 12, right: 12, top: 12, child: _ReturnBanner()),
            const Positioned.fill(child: IgnorePointer(child: _EmptyHint())),
          ],
        );
      },
    );
  }
}

/// Big "head west · 32 m" banner while off trail.
class _ReturnBanner extends StatelessWidget {
  const _ReturnBanner();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return ValueListenableBuilder<Telemetry>(
      valueListenable: c.telemetry,
      builder: (context, t, _) {
        if (!t.offTrail || t.rejoinBearing == null) return const SizedBox.shrink();
        return Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: colors.offTrail, borderRadius: BorderRadius.circular(12)),
            child: Row(
              children: [
                Transform.rotate(
                  angle: t.rejoinBearing! * math.pi / 180,
                  child: const Icon(Icons.navigation, color: Colors.white, size: 30),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Head ${compassWord(t.rejoinBearing!)} · ${fmtMeters(t.deviationM)} to rejoin',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      fontFeatures: tabular,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return ValueListenableBuilder<Telemetry>(
      valueListenable: c.telemetry,
      builder: (context, t, _) {
        if (t.hasFix || t.trailCount > 0 || t.guideCount > 0) return const SizedBox.shrink();
        return ValueListenableBuilder<HikeStatus>(
          valueListenable: c.status,
          builder: (context, s, _) => Center(
            child: s.tracking
                ? const WalkingLoader(size: 84, label: 'Waiting for GPS fix…')
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      'Start an ascent to record your trail',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: TrailColors.of(context).muted, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class TrailPainter extends CustomPainter {
  TrailPainter({
    required this.controller,
    required this.view,
    required this.colors,
    required this.textColor,
    required this.background,
  }) : super(
         repaint: Listenable.merge([
           controller.geometry,
           controller.telemetry,
           controller.status,
           controller.config,
           controller.corridorPreview,
           view,
         ]),
       );

  final KoshController controller;
  final MapViewController view;
  final TrailColors colors;
  final Color textColor;
  final Color background;

  final _corridor = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final _fill = Paint();
  final _stroke = Paint()..style = PaintingStyle.stroke;
  final Map<String, TextPainter> _labels = {};

  static const _scaleSteps = [2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000];

  TextPainter _label(String text, double size, Color color, {FontWeight weight = FontWeight.w700}) {
    final key = '$text|$size|${color.toARGB32()}|$weight';
    return _labels.putIfAbsent(
      key,
      () => TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(color: color, fontSize: size, fontWeight: weight, fontFamily: mono),
        ),
        textDirection: TextDirection.ltr,
      )..layout(),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, _fill..color = background);
    final g = controller.geometry;
    final t = controller.telemetry.value;
    final st = controller.status.value;
    final threshold = controller.corridorPreview.value ?? controller.config.value.offTrailM;
    final proj = g.projection;
    final pos = (proj != null && t.hasFix && t.lat != null) ? proj.project(t.lat!, t.lon!) : null;

    final eff = view.effective(size, g, pos, threshold);
    final s = eff.scale;
    final c = eff.center;
    final half = Offset(size.width / 2, size.height / 2);
    Offset toScreen(Offset w) => (w - c) * s + half;

    final step = _scaleStep(s);
    _grid(canvas, size, c, s, step);

    final descending = st.mode == HikeMode.descent;
    if (!g.isEmpty) {
      canvas.save();
      canvas.translate(half.dx, half.dy);
      canvas.scale(s);
      canvas.translate(-c.dx, -c.dy);
      // Safe corridor around the line being checked, stroked at 2 x threshold metres:
      // the ascent on the way down, the followed trail on the way up.
      final checked = descending ? g.ascent : (g.guideCount >= 2 ? g.guide : g.ascent);
      if (checked.count >= 2) {
        final alerting = descending || (g.guideCount >= 2 && st.mode == HikeMode.ascent);
        _corridor
          ..strokeWidth = threshold * 2
          ..color = alerting
              ? (t.offTrail ? colors.offTrail.withValues(alpha: 0.18) : colors.corridor)
              : colors.corridor.withValues(alpha: 0.10);
        canvas.drawPath(checked.full, _corridor);
      }
      paintTrailLines(canvas, g, colors, s, _line);
      canvas.restore();
    }

    if (g.guideCount >= 2) {
      _marker(canvas, toScreen(g.guideAt(0)!), colors.route, 'START', below: true);
      _marker(canvas, toScreen(g.guideAt(g.guideCount - 1)!), colors.route, 'END', below: true);
    }
    if (g.count >= 1) {
      _marker(canvas, toScreen(g.worldAt(0)!), colors.ascent, 'BASE');
      if (g.count >= 2 && (descending || st.mode == HikeMode.idle)) {
        _marker(canvas, toScreen(g.worldAt(g.count - 1)!), colors.ascent, 'TOP');
      }
    }
    _legend(canvas, g);

    if (pos != null) {
      final p = toScreen(pos);
      if (t.offTrail && t.nearestLat != null && t.nearestLon != null) {
        _returnVector(canvas, p, toScreen(proj!.project(t.nearestLat!, t.nearestLon!)));
      }
      final dotColor = t.offTrail ? colors.offTrail : colors.position;
      final halo = math.max((t.accuracyM ?? 5) * s, 12.0);
      canvas.drawCircle(p, halo, _fill..color = dotColor.withValues(alpha: 0.18));
      canvas.drawCircle(p, 9, _fill..color = Colors.white);
      canvas.drawCircle(p, 6.5, _fill..color = dotColor);
    }

    _scaleBar(canvas, size, s, step);
    _north(canvas, size);
  }

  int _scaleStep(double s) {
    var best = _scaleSteps.first;
    for (final m in _scaleSteps) {
      if (m * s <= 130) best = m;
    }
    return best;
  }

  /// Map grid: a major line every [step] metres (the scale bar's length) and fainter
  /// minor lines between, when they are far enough apart to read.
  void _grid(Canvas canvas, Size size, Offset c, double s, int step) {
    final first = step.toString()[0];
    final minor = step / (first == '2' ? 4 : 5);
    if (minor * s >= 9) _lines(canvas, size, c, s, minor, colors.grid.withValues(alpha: colors.grid.a * 0.45), 1);
    _lines(canvas, size, c, s, step.toDouble(), colors.grid, 1.2);
  }

  void _lines(Canvas canvas, Size size, Offset c, double s, double every, Color color, double width) {
    final p = _stroke
      ..color = color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.butt;
    final halfW = size.width / 2 / s, halfH = size.height / 2 / s;
    for (var i = ((c.dx - halfW) / every).floor(); i * every <= c.dx + halfW; i++) {
      final sx = (i * every - c.dx) * s + size.width / 2;
      canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), p);
    }
    for (var i = ((c.dy - halfH) / every).floor(); i * every <= c.dy + halfH; i++) {
      final sy = (i * every - c.dy) * s + size.height / 2;
      canvas.drawLine(Offset(0, sy), Offset(size.width, sy), p);
    }
  }

  /// Colour key for the lines on the map, top left.
  void _legend(Canvas canvas, TrailGeometry g) {
    final items = <(String, Color)>[
      if (g.count >= 2) ('up', colors.ascent),
      if (g.trackCount >= 2) ('down', colors.descent),
      if (g.ascent.anyOff || g.track.anyOff) ('off', colors.offTrail),
      if (g.guideCount >= 2) ('trail', colors.route),
    ];
    if (items.isEmpty) return;
    const pad = 6.0, swatch = 14.0, gap = 10.0;
    final labels = [for (final (t, _) in items) _label(t, 11, textColor)];
    var w = pad;
    for (final l in labels) {
      w += swatch + 4 + l.width + gap;
    }
    w += pad - gap;
    final h = labels.first.height + pad * 2 - 2;
    final box = Rect.fromLTWH(10, 10, w, h);
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, const Radius.circular(6)),
      _fill..color = background.withValues(alpha: 0.85),
    );
    var x = box.left + pad;
    final cy = box.center.dy;
    final p = _stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < items.length; i++) {
      canvas.drawLine(Offset(x, cy), Offset(x + swatch, cy), p..color = items[i].$2);
      x += swatch + 4;
      labels[i].paint(canvas, Offset(x, cy - labels[i].height / 2));
      x += labels[i].width + gap;
    }
  }

  void _marker(Canvas canvas, Offset at, Color color, String text, {bool below = false}) {
    canvas.drawCircle(at, 10, _fill..color = Colors.white);
    canvas.drawCircle(at, 7, _fill..color = color);
    final tp = _label(text, 12, textColor, weight: FontWeight.w800);
    final box = Rect.fromCenter(center: at + Offset(0, below ? 22 : -22), width: tp.width + 10, height: tp.height + 4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, const Radius.circular(4)),
      _fill..color = background.withValues(alpha: 0.85),
    );
    tp.paint(canvas, box.topLeft + const Offset(5, 2));
  }

  void _returnVector(Canvas canvas, Offset from, Offset to) {
    final d = to - from;
    final len = d.distance;
    if (len < 4) return;
    final dir = d / len;
    final p = _stroke
      ..color = colors.offTrail
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const dash = 10.0, gap = 7.0;
    var t = 0.0;
    while (t < len - 14) {
      final e = math.min(t + dash, len - 14);
      canvas.drawLine(from + dir * t, from + dir * e, p);
      t += dash + gap;
    }
    final normal = Offset(-dir.dy, dir.dx);
    final head = Path()
      ..moveTo(to.dx, to.dy)
      ..lineTo((to - dir * 18 + normal * 9).dx, (to - dir * 18 + normal * 9).dy)
      ..lineTo((to - dir * 18 - normal * 9).dx, (to - dir * 18 - normal * 9).dy)
      ..close();
    canvas.drawPath(head, _fill..color = colors.offTrail);
    canvas.drawCircle(to, 5, _fill..color = Colors.white);
  }

  void _scaleBar(Canvas canvas, Size size, double s, int meters) {
    final w = meters * s;
    final y = size.height - 18;
    const x = 14.0;
    final p = _stroke
      ..color = textColor
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.butt;
    canvas.drawLine(Offset(x, y), Offset(x + w, y), p);
    canvas.drawLine(Offset(x, y - 6), Offset(x, y + 1), p);
    canvas.drawLine(Offset(x + w, y - 6), Offset(x + w, y + 1), p);
    final tp = _label('grid ${meters >= 1000 ? '${meters ~/ 1000} km' : '$meters m'}', 12, textColor);
    tp.paint(canvas, Offset(x, y - tp.height - 6));
  }

  void _north(Canvas canvas, Size size) {
    final at = Offset(size.width - 26, 30);
    final path = Path()
      ..moveTo(at.dx, at.dy - 14)
      ..lineTo(at.dx + 8, at.dy + 8)
      ..lineTo(at.dx, at.dy + 3)
      ..lineTo(at.dx - 8, at.dy + 8)
      ..close();
    canvas.drawPath(path, _fill..color = textColor);
    final tp = _label('N', 12, textColor, weight: FontWeight.w900);
    tp.paint(canvas, Offset(at.dx - tp.width / 2, at.dy + 10));
  }

  @override
  bool shouldRepaint(TrailPainter old) =>
      old.controller != controller ||
      old.view != view ||
      old.colors != colors ||
      old.textColor != textColor ||
      old.background != background;
}

/// Strokes a trail's lines in world units ([s] = pixels per metre): the followed trail
/// wide and grey underneath, the way up green, the way down yellow on top, and any part
/// walked off trail red.
void paintTrailLines(Canvas canvas, TrailGeometry g, TrailColors colors, double s, Paint line) {
  if (g.guideCount >= 2) {
    line
      ..strokeWidth = 8 / s
      ..color = colors.route.withValues(alpha: 0.55);
    canvas.drawPath(g.guide.full, line);
  }
  if (g.count >= 2) {
    line
      ..strokeWidth = 5 / s
      ..color = colors.ascent;
    canvas.drawPath(g.ascent.ok, line);
    line.color = colors.offTrail;
    canvas.drawPath(g.ascent.off, line);
  }
  if (g.trackCount >= 2) {
    line
      ..strokeWidth = 3 / s
      ..color = colors.descent;
    canvas.drawPath(g.track.ok, line);
    line.color = colors.offTrail;
    canvas.drawPath(g.track.off, line);
  }
}

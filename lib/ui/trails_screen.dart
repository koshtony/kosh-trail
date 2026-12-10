import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../core/models.dart';
import '../core/roster_tools.dart' show fmtDay;
import '../core/trail_geometry.dart';
import 'theme.dart';
import 'trail_canvas.dart' show paintTrailLines;
import 'widgets.dart';

String _summary(SavedTrail t) =>
    '${fmtDistance(t.lengthM)} · +${t.gainM.round()} m · ${fmtDay(t.hikedAt ?? t.savedAt)}';

/// Saved trails: your own hikes and trails opened from shared GPX files.
class TrailsPage extends StatefulWidget {
  const TrailsPage({super.key});

  @override
  State<TrailsPage> createState() => _TrailsPageState();
}

class _TrailsPageState extends State<TrailsPage> {
  KoshController? _c;
  Future<List<SavedTrail>>? _list;
  bool _importing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = KoshScope.of(context);
    if (!identical(c, _c)) {
      _c?.libraryRev.removeListener(_reload);
      _c = c..libraryRev.addListener(_reload);
      _list = c.listTrails();
    }
  }

  @override
  void dispose() {
    _c?.libraryRev.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    final next = _c!.listTrails();
    setState(() {
      _list = next;
    });
  }

  Future<void> _import() async {
    setState(() => _importing = true);
    final name = await _c!.importTrail();
    if (!mounted) return;
    setState(() => _importing = false);
    if (name != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Added "$name"')));
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('SAVED TRAILS')),
      body: FutureBuilder<List<SavedTrail>>(
        future: _list,
        builder: (context, snap) {
          final trails = snap.data ?? const <SavedTrail>[];
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              const PageTitle('Trails', subtitle: 'Hike one again, or share it'),
              OutlinedButton.icon(
                onPressed: _importing ? null : _import,
                icon: const Icon(Icons.file_open),
                label: const Text('OPEN A GPX FILE'),
              ),
              const SizedBox(height: 14),
              if (snap.connectionState != ConnectionState.done && trails.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (trails.isEmpty)
                const EmptyState('No trails yet. Save one after a hike.', icon: Icons.route)
              else
                ValueListenableBuilder<Telemetry>(
                  valueListenable: c.telemetry,
                  builder: (context, t, _) => Column(
                    children: [
                      for (final tr in trails)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _TrailCard(trail: tr, following: t.guideId == tr.id),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _TrailCard extends StatelessWidget {
  const _TrailCard({required this.trail, required this.following});

  final SavedTrail trail;
  final bool following;

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    final colors = TrailColors.of(context);
    return KCard(
      highlight: following,
      borderColor: following ? k.accent : null,
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TrailDetailPage(trail: trail))),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: (trail.shared ? colors.route : colors.ascent).withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              trail.shared ? Icons.download : Icons.route,
              color: trail.shared ? colors.route : colors.ascent,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  trail.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  _summary(trail),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (following) Pill('Following', color: k.accent) else if (trail.shared) Pill('Shared', color: colors.route),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right, color: k.textMuted),
        ],
      ),
    );
  }
}

/// One trail: map preview, numbers, and follow / share / rename / delete.
class TrailDetailPage extends StatefulWidget {
  const TrailDetailPage({super.key, required this.trail});

  final SavedTrail trail;

  @override
  State<TrailDetailPage> createState() => _TrailDetailPageState();
}

class _TrailDetailPageState extends State<TrailDetailPage> {
  Future<TrailGeometry?>? _preview;
  late String _name = widget.trail.name;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _preview ??= KoshScope.of(context).trailPreview(widget.trail.id);
  }

  Future<void> _run(Future<bool> Function() action, {String? done, bool close = false}) async {
    setState(() => _busy = true);
    final ok = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) return;
    final messenger = ScaffoldMessenger.of(context);
    if (close) Navigator.of(context).popUntil((r) => r.isFirst);
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
  }

  Future<void> _rename(KoshController c) async {
    final name = await promptText(context, title: 'Rename', label: 'Trail name', initial: _name);
    if (name == null) return;
    if (await c.renameTrail(widget.trail.id, name) && mounted) setState(() => _name = name);
  }

  Future<void> _delete(KoshController c) async {
    final ok = await confirmDialog(
      context,
      title: 'Delete trail?',
      message: '"$_name" will be removed from this phone.',
      confirm: 'Delete',
      danger: true,
    );
    if (!ok || !mounted) return;
    if (await c.deleteTrail(widget.trail.id) && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    final colors = TrailColors.of(context);
    final tr = widget.trail;
    return Scaffold(
      appBar: AppBar(title: const Text('TRAIL')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          PageTitle(_name, subtitle: '${tr.shared ? 'Shared' : 'Recorded'} · ${fmtDay(tr.hikedAt ?? tr.savedAt)}'),
          AspectRatio(
            aspectRatio: 1.15,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border.all(color: k.border),
                borderRadius: BorderRadius.circular(12),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: FutureBuilder<TrailGeometry?>(
                  future: _preview,
                  builder: (context, snap) => snap.data == null
                      ? const Center(child: CircularProgressIndicator())
                      : CustomPaint(
                          painter: TrailPreviewPainter(
                            snap.data!,
                            colors: colors,
                            background: Theme.of(context).colorScheme.surfaceContainerLowest,
                            textColor: k.textMain,
                          ),
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          KCard(
            child: Row(
              children: [
                Expanded(
                  child: MetricTile(label: 'Up', value: fmtDistance(tr.lengthM), color: colors.ascent),
                ),
                Expanded(
                  child: MetricTile(label: 'Climb', value: '+${tr.gainM.round()} m'),
                ),
                Expanded(
                  child: MetricTile(
                    label: 'Down',
                    value: tr.downM > 0 ? fmtDistance(tr.downM) : '—',
                    color: tr.downM > 0 ? colors.descent : null,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ValueListenableBuilder<Telemetry>(
            valueListenable: c.telemetry,
            builder: (context, t, _) => t.guideId == tr.id
                ? ActionButton(
                    label: 'Stop following',
                    icon: Icons.close,
                    busy: _busy,
                    onPressed: () => _run(c.stopFollowing, done: 'Stopped following'),
                  )
                : ActionButton(
                    label: 'Follow this trail',
                    icon: Icons.directions_walk,
                    busy: _busy,
                    onPressed: () => _run(
                      () => c.followTrail(tr.id),
                      done: 'Following "$_name". Alerts if you leave it.',
                      close: true,
                    ),
                  ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => c.shareTrail(tr.id),
            icon: const Icon(Icons.share),
            label: const Text('SHARE (GPX FILE)'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _rename(c),
                  icon: const Icon(Icons.edit),
                  label: oneLine('RENAME'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: k.danger,
                    side: BorderSide(color: k.danger),
                  ),
                  onPressed: () => _delete(c),
                  icon: const Icon(Icons.delete_outline),
                  label: oneLine('DELETE'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Static map of a saved trail, fitted to its bounds.
class TrailPreviewPainter extends CustomPainter {
  TrailPreviewPainter(this.g, {required this.colors, required this.background, required this.textColor});

  final TrailGeometry g;
  final TrailColors colors;
  final Color background, textColor;

  final _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    if (g.isEmpty || size.isEmpty) return;
    final r = g.bounds.inflate(15);
    final s = math.min(size.width / math.max(r.width, 40), size.height / math.max(r.height, 40)) * 0.9;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(s);
    canvas.translate(-r.center.dx, -r.center.dy);
    paintTrailLines(canvas, g, colors, s, _line);
    canvas.restore();
    Offset screen(Offset w) => (w - r.center) * s + Offset(size.width / 2, size.height / 2);
    if (g.count >= 1) _dot(canvas, screen(g.worldAt(0)!), colors.ascent);
    if (g.count >= 2) _dot(canvas, screen(g.worldAt(g.count - 1)!), colors.ascent, ring: true);
  }

  void _dot(Canvas canvas, Offset at, Color color, {bool ring = false}) {
    canvas.drawCircle(at, 8, Paint()..color = textColor);
    canvas.drawCircle(at, 5.5, Paint()..color = ring ? background : color);
    if (ring) canvas.drawCircle(at, 3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(TrailPreviewPainter old) => old.g != g || old.colors != colors || old.background != background;
}

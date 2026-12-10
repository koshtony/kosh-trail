import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../core/models.dart';
import '../core/roster_tools.dart' show fmtDay;
import 'theme.dart';
import 'trail_canvas.dart';
import 'trails_screen.dart';
import 'widgets.dart';

/// Trail & Descent: telemetry bar, live trail canvas, hike controls, threshold editor.
class TrailScreen extends StatelessWidget {
  const TrailScreen({super.key, required this.onOpenGroup});

  final VoidCallback onOpenGroup;

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    // The floating menu's height is in the bottom inset (the body extends behind it).
    return SafeArea(
      top: false,
      child: Column(
        children: [
          const Padding(padding: EdgeInsets.fromLTRB(12, 12, 12, 0), child: TelemetryBar()),
          _GroupAlertStrip(onTap: onOpenGroup),
          const _TrailStrip(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: Border.all(color: k.border),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: TrailCanvas(onExpand: (view) => openTrailMap(context, view, onOpenGroup: onOpenGroup)),
                ),
              ),
            ),
          ),
          const Padding(padding: EdgeInsets.fromLTRB(12, 0, 12, 4), child: TrailControls()),
        ],
      ),
    );
  }
}

/// Opens the trail map full screen, starting from [view]'s position and zoom.
void openTrailMap(BuildContext context, MapViewController view, {VoidCallback? onOpenGroup}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => TrailMapPage(view: MapViewController.from(view), onOpenGroup: onOpenGroup),
    ),
  );
}

/// The trail map on the whole screen: a slim status card on top, the map below.
class TrailMapPage extends StatefulWidget {
  const TrailMapPage({super.key, required this.view, this.onOpenGroup});

  final MapViewController view;
  final VoidCallback? onOpenGroup;

  @override
  State<TrailMapPage> createState() => _TrailMapPageState();
}

class _TrailMapPageState extends State<TrailMapPage> with FullScreenMode {
  @override
  void dispose() {
    widget.view.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.onOpenGroup;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            const Padding(padding: EdgeInsets.fromLTRB(8, 8, 8, 0), child: _MapStatus()),
            if (open != null)
              _GroupAlertStrip(
                onTap: () {
                  Navigator.of(context).pop();
                  open();
                },
              ),
            const SizedBox(height: 8),
            Expanded(child: TrailCanvas(view: widget.view, fullScreen: true)),
          ],
        ),
      ),
    );
  }
}

/// Close button, hike status and the three numbers that matter on the move.
class _MapStatus extends StatelessWidget {
  const _MapStatus();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return KCard(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 6),
      child: ValueListenableBuilder<HikeStatus>(
        valueListenable: c.status,
        builder: (context, st, _) => ValueListenableBuilder<Telemetry>(
          valueListenable: c.telemetry,
          builder: (context, t, _) {
            final (label, color, icon) = hikeBadge(st, t, colors);
            final checking = st.mode == HikeMode.descent || (st.mode == HikeMode.ascent && t.following);
            final toTop = t.following && st.mode != HikeMode.descent;
            return Row(
              children: [
                IconButton(
                  tooltip: 'Exit full screen',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_fullscreen),
                ),
                Flexible(
                  flex: 5,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: StatusBadge(label: label, color: color, icon: icon),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: MetricTile(
                    label: 'Deviation',
                    value: fmtMeters(t.deviationM),
                    color: checking ? (t.offTrail ? colors.offTrail : colors.onTrail) : null,
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: toTop
                      ? MetricTile(label: 'To end', value: fmtDistance(t.toEndM))
                      : MetricTile(label: 'To base', value: fmtDistance(t.distToBaseM)),
                ),
                Expanded(
                  flex: 3,
                  child: MetricTile(label: 'Elev', value: t.alt == null ? '—' : '${t.alt!.round()} m'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class TelemetryBar extends StatelessWidget {
  const TelemetryBar({super.key});

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return KCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: ValueListenableBuilder<HikeStatus>(
        valueListenable: c.status,
        builder: (context, st, _) => ValueListenableBuilder<Telemetry>(
          valueListenable: c.telemetry,
          builder: (context, t, _) {
            final (label, color, icon) = hikeBadge(st, t, colors);
            final checking = st.mode == HikeMode.descent || (st.mode == HikeMode.ascent && t.following);
            final toTop = t.following && st.mode != HikeMode.descent;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: StatusBadge(label: label, color: color, icon: icon),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 4,
                      child: MetricTile(
                        label: 'Deviation',
                        value: fmtMeters(t.deviationM),
                        color: checking ? (t.offTrail ? colors.offTrail : colors.onTrail) : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: MetricTile(label: 'Elevation', value: t.alt == null ? '—' : '${t.alt!.round()} m'),
                    ),
                    Expanded(
                      child: toTop
                          ? MetricTile(label: 'To the end', value: fmtDistance(t.toEndM))
                          : MetricTile(label: 'To base', value: fmtDistance(t.distToBaseM)),
                    ),
                    Expanded(
                      child: MetricTile(
                        label: 'Recorded',
                        value: fmtDistance(t.trailCount > 0 ? t.trailLengthM : null),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                _GpsLine(st: st, t: t),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Status word, colour and icon for the hike.
(String, Color, IconData) hikeBadge(HikeStatus st, Telemetry t, TrailColors colors) {
  if (!st.tracking) return ('MONITORING OFF', colors.muted, Icons.pause_circle_outline);
  return switch (st.mode) {
    HikeMode.descent =>
      t.offTrail
          ? ('OFF TRAIL', colors.offTrail, Icons.wrong_location)
          : ('ON TRAIL', colors.onTrail, Icons.check_circle),
    HikeMode.ascent when t.following && t.offTrail => ('OFF TRAIL', colors.offTrail, Icons.wrong_location),
    HikeMode.ascent => ('RECORDING', colors.ascent, Icons.fiber_manual_record),
    HikeMode.paused => ('PAUSED', colors.warn, Icons.pause),
    HikeMode.idle => ('READY', colors.position, Icons.hiking),
  };
}

class _GpsLine extends StatelessWidget {
  const _GpsLine({required this.st, required this.t});

  final HikeStatus st;
  final Telemetry t;

  @override
  Widget build(BuildContext context) {
    final colors = TrailColors.of(context);
    final (text, color) = switch ((st.tracking, t)) {
      (false, _) => ('GPS idle · start an ascent', colors.muted),
      (_, Telemetry(locationError: final e?)) => (e, colors.offTrail),
      (_, Telemetry(weakGps: true)) => (
        'Weak GPS ±${t.rawAccuracyM?.round() ?? '?'} m — points ignored above 20 m',
        colors.warn,
      ),
      (_, Telemetry(hasFix: false)) => ('Waiting for GPS fix…', colors.warn),
      _ => (
        'GPS ±${t.accuracyM?.round() ?? '?'} m · ${t.fixAgeSec ?? 0}s ago · gain ${t.gainM.round()} m',
        colors.muted,
      ),
    };
    return Row(
      children: [
        if (st.sim) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(color: colors.warn, borderRadius: BorderRadius.circular(4)),
            child: const Text(
              'SIM',
              style: TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.w900),
            ),
          ),
          const SizedBox(width: 6),
        ],
        Icon(Icons.satellite_alt, size: 14, color: color),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600, fontFeatures: tabular),
          ),
        ),
      ],
    );
  }
}

class _GroupAlertStrip extends StatelessWidget {
  const _GroupAlertStrip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return ValueListenableBuilder<GroupSnapshot>(
      valueListenable: c.group,
      builder: (context, g, _) {
        final n = g.unacked.length;
        if (n == 0) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Material(
            color: colors.offTrail,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    const Icon(Icons.groups, color: Colors.white),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        n == 1 ? g.unacked.first.title : '$n group alerts',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                    ),
                    const Text(
                      'VIEW',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, letterSpacing: 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class TrailControls extends StatelessWidget {
  const TrailControls({super.key});

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return KCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<HikeStatus>(
            valueListenable: c.status,
            builder: (context, st, _) => ValueListenableBuilder<Telemetry>(
              valueListenable: c.telemetry,
              builder: (context, t, _) => _actions(context, c, st, t),
            ),
          ),
          const SizedBox(height: 6),
          const _ThresholdEditor(),
        ],
      ),
    );
  }

  /// Hike buttons share one row with two icon buttons: less padding.
  static final _tight = ButtonStyle(padding: WidgetStatePropertyAll(const EdgeInsets.symmetric(horizontal: 10)));

  Widget _actions(BuildContext context, KoshController c, HikeStatus st, Telemetry t) {
    final buttons = <Widget>[];
    switch (st.mode) {
      case HikeMode.idle:
        buttons.add(
          Expanded(
            child: FilledButton.icon(
              onPressed: c.startAscent,
              icon: const Icon(Icons.trending_up),
              style: _tight,
              label: oneLine('START ASCENT'),
            ),
          ),
        );
      case HikeMode.ascent:
      case HikeMode.paused:
        final paused = st.mode == HikeMode.paused;
        buttons
          ..add(
            Expanded(
              child: OutlinedButton.icon(
                onPressed: paused ? c.startAscent : c.pauseAscent,
                icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                style: _tight,
                label: oneLine(paused ? 'RESUME' : 'PAUSE'),
              ),
            ),
          )
          ..add(const SizedBox(width: 8))
          ..add(
            Expanded(
              child: FilledButton.icon(
                onPressed: t.trailCount >= 2 ? () => _confirmDescent(context, c) : null,
                icon: const Icon(Icons.trending_down),
                style: _tight,
                label: oneLine('START DESCENT'),
              ),
            ),
          );
      case HikeMode.descent:
        buttons.add(
          Expanded(
            child: FilledButton.icon(
              onPressed: () => _confirmEnd(context, c),
              icon: const Icon(Icons.flag),
              style: _tight,
              label: oneLine('END HIKE'),
            ),
          ),
        );
    }
    if (st.mode == HikeMode.idle) {
      buttons
        ..add(const SizedBox(width: 8))
        ..add(
          _SquareButton(
            tooltip: 'Saved trails',
            icon: Icons.bookmarks_outlined,
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TrailsPage())),
          ),
        );
    }
    buttons
      ..add(const SizedBox(width: 8))
      ..add(_MuteButton(muted: st.muted, onToggle: () => c.setMuted(!st.muted)));
    if (st.mode == HikeMode.ascent || st.mode == HikeMode.paused) {
      buttons.add(
        IconButton(
          tooltip: 'End hike',
          onPressed: () => _confirmEnd(context, c),
          icon: const Icon(Icons.stop_circle_outlined),
        ),
      );
    }
    final row = Row(children: buttons);
    // Monitoring stopped mid-hike (phone restarted, app updated): resuming comes first,
    // on its own line so the hike buttons keep their room.
    if (st.tracking || st.mode == HikeMode.idle) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: c.startMonitoring,
          icon: const Icon(Icons.play_circle),
          label: const Text('RESUME MONITORING'),
        ),
        const SizedBox(height: 8),
        row,
      ],
    );
  }

  Future<void> _confirmDescent(BuildContext context, KoshController c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('START DESCENT?'),
        content: const Text('Your ascent becomes the way back.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('START DESCENT')),
        ],
      ),
    );
    if (ok == true) await c.startDescent();
  }

  Future<void> _confirmEnd(BuildContext context, KoshController c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('END HIKE?'),
        content: const Text('Off-trail alerts stop. Group alerts keep running.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('END HIKE')),
        ],
      ),
    );
    if (ok == true && await c.endHike() && context.mounted) {
      await saveTrailDialog(context, c, first: true);
    }
  }
}

/// Asks for a name and saves the current (or last) hike to the trail library.
Future<void> saveTrailDialog(BuildContext context, KoshController c, {bool first = false}) async {
  final name = await promptText(
    context,
    title: 'Save trail',
    label: 'Trail name',
    initial: 'Hike ${fmtDay(DateTime.now())}',
    intro: first ? 'Keep it to hike again or share.' : null,
    cancel: first ? 'Not now' : 'Cancel',
  );
  if (name == null) return;
  if (await c.saveTrail(name) && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved "$name"')));
  }
}

/// Following a saved trail, or a finished hike not saved yet.
class _TrailStrip extends StatelessWidget {
  const _TrailStrip();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return ValueListenableBuilder<HikeStatus>(
      valueListenable: c.status,
      builder: (context, st, _) => ValueListenableBuilder<Telemetry>(
        valueListenable: c.telemetry,
        builder: (context, t, _) {
          final Widget row;
          if (t.following) {
            row = Row(
              children: [
                Icon(Icons.route, size: 18, color: colors.route),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${t.guideName} · ${fmtDistance(t.guideLengthM)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(onPressed: c.stopFollowing, child: const Text('STOP')),
              ],
            );
          } else if (st.mode == HikeMode.idle && t.trailCount >= 2 && t.savedId == 0) {
            row = Row(
              children: [
                Icon(Icons.flag, size: 18, color: colors.ascent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Hike done · ${fmtDistance(t.trailLengthM)} up'
                    '${t.trackCount >= 2 ? ' · ${fmtDistance(t.trackLengthM)} down' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(onPressed: () => saveTrailDialog(context, c), child: const Text('SAVE')),
              ],
            );
          } else {
            return const SizedBox.shrink();
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: KCard(padding: const EdgeInsets.fromLTRB(12, 2, 4, 2), child: row),
          );
        },
      ),
    );
  }
}

class _SquareButton extends StatelessWidget {
  const _SquareButton({required this.tooltip, required this.icon, required this.onPressed});

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    return SizedBox(
      width: 52,
      height: 48,
      child: IconButton.outlined(
        style: IconButton.styleFrom(
          side: BorderSide(color: k.border),
          foregroundColor: k.textMain,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 24),
      ),
    );
  }
}

class _MuteButton extends StatelessWidget {
  const _MuteButton({required this.muted, required this.onToggle});

  final bool muted;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    return SizedBox(
      width: 52,
      height: 48,
      child: IconButton.outlined(
        style: IconButton.styleFrom(
          side: BorderSide(color: muted ? k.danger : k.border),
          foregroundColor: muted ? k.danger : k.textMain,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        tooltip: muted ? 'Unmute voice alerts' : 'Mute voice alerts',
        isSelected: muted,
        onPressed: onToggle,
        icon: Icon(muted ? Icons.volume_off : Icons.volume_up, size: 26),
      ),
    );
  }
}

/// Off-trail distance: slider (10–100 m) + presets. Dragging previews the corridor live on
/// the canvas; the native engine is updated on release, without restarting the hike.
class _ThresholdEditor extends StatefulWidget {
  const _ThresholdEditor();

  @override
  State<_ThresholdEditor> createState() => _ThresholdEditorState();
}

class _ThresholdEditorState extends State<_ThresholdEditor> {
  static const presets = [15.0, 25.0, 50.0];

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return ValueListenableBuilder<double?>(
      valueListenable: c.corridorPreview,
      builder: (context, preview, _) => ValueListenableBuilder<KoshConfig>(
        valueListenable: c.config,
        builder: (context, cfg, _) {
          final value = preview ?? cfg.offTrailM;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(child: Label('Off-trail alert at')),
                  for (final p in presets)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: ChoiceChip(
                        label: Text('${p.round()} m'),
                        selected: value.round() == p.round(),
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => c.setOffTrailThreshold(p),
                      ),
                    ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Slider(
                      value: value.clamp(10, 100),
                      min: 10,
                      max: 100,
                      divisions: 18,
                      label: '${value.round()} m',
                      onChanged: (v) => c.corridorPreview.value = v,
                      onChangeEnd: (v) async {
                        await c.setOffTrailThreshold(v);
                        c.corridorPreview.value = null;
                      },
                    ),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text(
                      '${value.round()} m',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, fontFeatures: tabular),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

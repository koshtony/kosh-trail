import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../core/models.dart';
import 'radar.dart';
import 'roster_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Live group view: distance limits, alerts, the proximity radar and who is heard.
/// The roster itself is edited on the Roster tab.
class GroupScreen extends StatelessWidget {
  const GroupScreen({super.key, required this.onOpenRoster});

  final VoidCallback onOpenRoster;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return ListView(
      padding: pagePadding(context),
      children: [
        ValueListenableBuilder<KoshConfig>(
          valueListenable: c.config,
          builder: (context, cfg, _) => PageTitle(
            'Group',
            subtitle: cfg.hasRoster
                ? '${cfg.rosterName.isEmpty ? 'Event' : cfg.rosterName} · group ${cfg.groupId}'
                : 'Group ${cfg.groupId} · no roster',
          ),
        ),
        const _LimitSliders(),
        const SizedBox(height: 12),
        const RosterStatusBanner(),
        const _AlertCards(),
        const _RadarCard(),
        const SizedBox(height: 12),
        _PeopleCard(onOpenRoster: onOpenRoster),
      ],
    );
  }
}

// ------------------------------------------------------------------ alerts

class _AlertCards extends StatelessWidget {
  const _AlertCards();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    final k = KoshColors.of(context);
    return ValueListenableBuilder<GroupSnapshot>(
      valueListenable: c.group,
      builder: (context, g, _) {
        if (g.alerts.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final a in g.alerts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: KCard(
                    color: a.acked ? null : colors.offTrail.withValues(alpha: 0.14),
                    borderColor: a.acked ? k.border : colors.offTrail,
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                    child: Row(
                      children: [
                        Icon(
                          a.isLost
                              ? Icons.signal_cellular_connected_no_internet_0_bar
                              : (a.isAlone || a.isLeftAlone ? Icons.person_off : Icons.social_distance),
                          color: a.acked ? colors.muted : colors.offTrail,
                          size: 28,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(a.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
                              const SizedBox(height: 2),
                              Text(a.detail, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                              Text(
                                'for ${fmtAge(a.sinceMs)}${a.acked ? ' · acknowledged' : ''}',
                                style: TextStyle(fontSize: 11.5, color: colors.muted, fontFeatures: tabular),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.offTrail,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          onPressed: a.acked ? null : () => c.acknowledge(a.key),
                          child: Text(a.isAlone ? 'REGROUPED' : 'ACKNOWLEDGE'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (g.unacked.length > 1)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: c.acknowledgeAll,
                    icon: const Icon(Icons.done_all, size: 18),
                    label: const Text('ACKNOWLEDGE ALL'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ radar

class _RadarCard extends StatelessWidget {
  const _RadarCard();

  @override
  Widget build(BuildContext context) {
    void open() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RadarPage()));
    return SectionCard(
      title: 'Proximity radar',
      icon: Icons.radar,
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 12),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _BleChip(),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Full screen',
            visualDensity: VisualDensity.compact,
            onPressed: open,
            icon: const Icon(Icons.open_in_full, size: 20),
          ),
        ],
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: open,
            child: ClipRRect(borderRadius: BorderRadius.circular(12), child: const GroupRadar()),
          ),
          const SizedBox(height: 8),
          const _RadarLegend(),
        ],
      ),
    );
  }
}

class _RadarLegend extends StatelessWidget {
  const _RadarLegend();

  @override
  Widget build(BuildContext context) {
    final colors = TrailColors.of(context);
    return Wrap(
      spacing: 14,
      runSpacing: 4,
      alignment: WrapAlignment.center,
      children: [
        _Legend(icon: Icons.square, rotate: true, color: colors.guide, label: 'Guide'),
        _Legend(icon: Icons.circle, color: colors.memberPalette.first, label: 'Member (by guide)'),
        _Legend(icon: Icons.circle, color: colors.unassigned, label: 'Unassigned'),
        _Legend(icon: Icons.circle_outlined, color: colors.muted, label: 'Lost / stale'),
        _Legend(icon: Icons.radio_button_unchecked, color: colors.offTrail, label: 'Alert'),
      ],
    );
  }
}

/// The radar on the whole screen. Pinch or +/- to change the range; double-tap or
/// AUTO fits the group again.
class RadarPage extends StatefulWidget {
  const RadarPage({super.key});

  @override
  State<RadarPage> createState() => _RadarPageState();
}

class _RadarPageState extends State<RadarPage> with FullScreenMode {
  final _range = ValueNotifier<double?>(null);
  double _pinchFrom = 100;

  @override
  void dispose() {
    _range.dispose();
    super.dispose();
  }

  double _current(KoshController c) => _range.value ?? RadarPainter.autoRange(c.config.value, c.group.value);

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    const gap = SizedBox(height: 6);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 14, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Exit full screen',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_fullscreen),
                  ),
                  const Expanded(child: Label('Proximity radar')),
                  const _BleChip(),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      onScaleStart: (_) => _pinchFrom = _current(c),
                      onScaleUpdate: (d) {
                        if (d.pointerCount >= 2) _range.value = RadarPainter.nearestRange(_pinchFrom / d.scale);
                      },
                      onDoubleTap: () => _range.value = null,
                      child: GroupRadar(full: true, range: _range),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: ValueListenableBuilder<double?>(
                      valueListenable: _range,
                      builder: (context, fixed, _) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MapButton(
                            tooltip: 'Zoom in',
                            icon: Icons.add,
                            onPressed: () => _range.value = RadarPainter.stepRange(_current(c), -1),
                          ),
                          gap,
                          MapButton(
                            tooltip: 'Zoom out',
                            icon: Icons.remove,
                            onPressed: () => _range.value = RadarPainter.stepRange(_current(c), 1),
                          ),
                          gap,
                          MapButton(
                            tooltip: 'Fit group',
                            icon: Icons.fit_screen,
                            active: fixed == null,
                            onPressed: () => _range.value = null,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 12,
                    bottom: 12,
                    child: ValueListenableBuilder<double?>(
                      valueListenable: _range,
                      builder: (context, fixed, _) => ListenableBuilder(
                        listenable: Listenable.merge([c.config, c.group]),
                        builder: (context, _) => Text(
                          'ring ${_current(c).round()} m${fixed == null ? ' · auto' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: k.textMuted,
                            fontFeatures: tabular,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Padding(padding: EdgeInsets.fromLTRB(12, 8, 12, 10), child: _RadarLegend()),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.icon, required this.color, required this.label, this.rotate = false});

  final IconData icon;
  final Color color;
  final String label;
  final bool rotate;

  @override
  Widget build(BuildContext context) {
    final i = Icon(icon, color: color, size: 14);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        rotate ? Transform.rotate(angle: 0.785, child: i) : i,
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
      ],
    );
  }
}

class _BleChip extends StatelessWidget {
  const _BleChip();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return ValueListenableBuilder<BleStatus>(
      valueListenable: c.ble,
      builder: (context, b, _) {
        final (text, color) = switch (b.status) {
          'active' => ('BLE ${b.mode == 'low_latency' ? 'fast' : 'on'} · ${b.rx} rx', colors.onTrail),
          'bt_disabled' => ('Bluetooth off', colors.offTrail),
          'no_permission' => ('No BT permission', colors.offTrail),
          'unsupported' => ('BLE unsupported', colors.offTrail),
          'starting' => ('BLE starting', colors.warn),
          'error' => ('BLE error', colors.offTrail),
          _ => ('BLE off', colors.muted),
        };
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bluetooth, size: 16, color: color),
            Text(
              text,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color, fontFeatures: tabular),
            ),
          ],
        );
      },
    );
  }
}

// ------------------------------------------------------------------ limits

class _LimitSliders extends StatefulWidget {
  const _LimitSliders();

  @override
  State<_LimitSliders> createState() => _LimitSlidersState();
}

class _LimitSlidersState extends State<_LimitSliders> {
  double? _guide;
  double? _peer;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return SectionCard(
      title: 'Distance limits',
      icon: Icons.straighten,
      child: ValueListenableBuilder<KoshConfig>(
        valueListenable: c.config,
        builder: (context, cfg, _) => Column(
          children: [
            DistanceSlider(
              label: 'Guide max',
              value: _guide ?? cfg.guideMaxM,
              min: 10,
              max: 200,
              onChanged: (v) => setState(() => _guide = v),
              onChangeEnd: (v) async {
                await c.setGuideMaxDistance(v);
                if (mounted) setState(() => _guide = null);
              },
            ),
            _NearCount(value: cfg.nearMin, onChanged: c.setNearMin),
            DistanceSlider(
              label: 'Near within',
              value: _peer ?? cfg.peerMaxM,
              min: 10,
              max: 200,
              onChanged: (v) => setState(() => _peer = v),
              onChangeEnd: (v) async {
                await c.setPeerMaxDistance(v);
                if (mounted) setState(() => _peer = null);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Nearby check: how many people must be near (1–5).
class _NearCount extends StatelessWidget {
  const _NearCount({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    const compact = VisualDensity(horizontal: -4, vertical: -4);
    return Row(
      children: [
        const SizedBox(
          width: DistanceSlider.labelWidth,
          child: Text('People near', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        ),
        const Spacer(),
        IconButton(
          tooltip: 'Fewer',
          visualDensity: compact,
          onPressed: value > 1 ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove, size: 20),
        ),
        SizedBox(
          width: 28,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, fontFeatures: tabular),
          ),
        ),
        IconButton(
          tooltip: 'More',
          visualDensity: compact,
          onPressed: value < 5 ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add, size: 20),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ people

/// Read-only: everyone on the roster (or heard, without one) and how they are doing.
class _PeopleCard extends StatelessWidget {
  const _PeopleCard({required this.onOpenRoster});

  final VoidCallback onOpenRoster;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    final colors = TrailColors.of(context);
    return ValueListenableBuilder<KoshConfig>(
      valueListenable: c.config,
      builder: (context, cfg, _) {
        final guideIds = cfg.roster.where((e) => e.guide).map((e) => e.id).toList()..sort();
        final people = [...cfg.roster]..sort((a, b) => a.guide == b.guide ? a.id.compareTo(b.id) : (a.guide ? -1 : 1));
        return SectionCard(
          title: cfg.hasRoster || cfg.roster.isNotEmpty ? 'People (${cfg.roster.length})' : 'Heard nearby',
          icon: Icons.groups_outlined,
          trailing: TextButton(onPressed: onOpenRoster, child: Text(cfg.rosterOwner ? 'EDIT ROSTER' : 'ROSTER')),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (people.isEmpty) ...[const _HeardList()],
              for (final e in people)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      NumberBadge(
                        e.id,
                        size: 36,
                        color: e.guide ? colors.guide : colors.memberColor(guideIds.indexOf(e.guideId)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    e.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                if (e.guide) Pill('Guide', color: colors.guide),
                                if (e.id == cfg.memberId) ...[const SizedBox(width: 4), Pill('You', color: k.success)],
                              ],
                            ),
                            if (e.id == cfg.memberId)
                              Text('This phone', style: Theme.of(context).textTheme.bodySmall)
                            else
                              PersonLiveStatus(id: e.id),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Without a roster: phones heard on this group code.
class _HeardList extends StatelessWidget {
  const _HeardList();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    return ValueListenableBuilder<GroupSnapshot>(
      valueListenable: c.group,
      builder: (context, g, _) {
        final heard = g.peers.where((p) => p.seen).toList();
        if (heard.isEmpty) return const EmptyState('Nobody yet', icon: Icons.bluetooth_searching);
        return Column(
          children: [
            const SizedBox(height: 6),
            for (final p in heard)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    NumberBadge(p.id, size: 36, color: k.textMuted, filled: false),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                          PersonLiveStatus(id: p.id),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

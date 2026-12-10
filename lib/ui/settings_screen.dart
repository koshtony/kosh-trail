import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../core/models.dart';
import 'disclosure_screen.dart';
import 'theme.dart';
import 'walking_loader.dart';
import 'widgets.dart';

/// Settings & Pre-Hike Check: readiness checklist, monitoring, voice, display, simulation.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return RefreshIndicator(
      onRefresh: c.refreshPermissions,
      child: ListView(
        padding: pagePadding(context),
        children: const [
          PageTitle('Pre-hike check'),
          _Checklist(),
          SizedBox(height: 12),
          _MonitoringCard(),
          SizedBox(height: 12),
          _VoiceCard(),
          SizedBox(height: 12),
          _DisplayCard(),
          SizedBox(height: 12),
          _SimulationCard(),
          SizedBox(height: 12),
          _DiagnosticsCard(),
          SizedBox(height: 12),
          _AboutCard(),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ checklist

class _Checklist extends StatelessWidget {
  const _Checklist();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return ValueListenableBuilder<PermissionSnapshot?>(
      valueListenable: c.permissions,
      builder: (context, p, _) {
        if (p == null) {
          return const SectionCard(
            title: 'Readiness',
            icon: Icons.checklist,
            child: Center(child: WalkingLoader(size: 64, label: 'Checking your phone…')),
          );
        }
        final issues = p.issues;
        return SectionCard(
          title: 'Readiness',
          icon: Icons.checklist,
          trailing: IconButton(
            tooltip: 'Re-check',
            visualDensity: VisualDensity.compact,
            onPressed: c.refreshPermissions,
            icon: const Icon(Icons.refresh, size: 20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StatusBadge(
                label: issues == 0
                    ? 'READY FOR THE TRAIL'
                    : (issues == 1 ? '1 ITEM NEEDS ATTENTION' : '$issues ITEMS NEED ATTENTION'),
                color: issues == 0 ? colors.onTrail : colors.warn,
                icon: issues == 0 ? Icons.verified : Icons.warning_amber,
              ),
              const SizedBox(height: 8),
              _CheckRow(
                title: 'Location',
                detail: switch (p.location) {
                  'granted' => 'Precise location allowed',
                  'approximate' => 'Approximate only: needs precise',
                  _ => 'Needed for the trail',
                },
                ok: p.location == 'granted',
                action: _permAction(context, c, 'location', p.location),
              ),
              _CheckRow(
                title: 'Background location',
                detail: p.backgroundLocation == 'granted' ? 'Allowed all the time' : 'Needed with the screen locked',
                ok: p.backgroundLocation == 'granted',
                action: p.locationGranted ? _permAction(context, c, 'backgroundLocation', p.backgroundLocation) : null,
              ),
              _CheckRow(
                title: 'Bluetooth (Nearby devices)',
                detail: p.bluetooth == 'granted' ? 'Allowed' : 'Needed for the group',
                ok: p.bluetooth == 'granted',
                action: _permAction(context, c, 'bluetooth', p.bluetooth),
              ),
              _CheckRow(
                title: 'Bluetooth on',
                detail: !p.bleSupported
                    ? 'This phone has no Bluetooth LE'
                    : (p.advertiseSupported ? 'Ready' : 'Receive-only'),
                ok: p.bluetoothEnabled,
                action: p.bluetoothEnabled ? null : _btn('Turn on', c.requestEnableBluetooth),
              ),
              // Information only: normal range works on every phone, so this is never an issue.
              _CheckRow(
                title: 'Bluetooth long range',
                detail: switch (p.longRange) {
                  'supported' => 'Supported (Bluetooth 5 Coded PHY)',
                  'unsupported' => 'Not on this phone: normal range',
                  _ => 'Turn Bluetooth on to check',
                },
                ok: p.longRange == 'supported',
                neutral: p.longRange != 'supported',
              ),
              _CheckRow(
                title: 'Location services (GPS)',
                detail: p.locationEnabled ? 'On' : 'Off',
                ok: p.locationEnabled,
                action: p.locationEnabled ? null : _btn('Open', c.openLocationSettings),
              ),
              _CheckRow(
                title: 'Notifications',
                detail: p.notifications == 'granted' ? 'Allowed' : 'Needed for alerts',
                ok: p.notifications == 'granted',
                action: p.notifications == 'granted'
                    ? null
                    : (p.notifications == 'blocked'
                          ? _btn('Settings', c.openNotificationSettings)
                          : _permAction(context, c, 'notifications', p.notifications)),
              ),
              _CheckRow(
                title: 'Battery: Unrestricted',
                detail: p.backgroundRestricted
                    ? 'Restricted: tracking may stop'
                    : (p.batteryUnrestricted ? 'Unrestricted' : 'Set to Unrestricted'),
                ok: p.batteryUnrestricted && !p.backgroundRestricted,
                action: _btn('Battery Check', c.openBatterySettings),
              ),
              _CheckRow(
                title: 'Voice',
                detail: p.ttsReady ? 'Ready' : (p.ttsFailed ? 'No speech engine: chimes only' : 'Starting…'),
                ok: p.ttsReady,
                action: _btn('Voice Test', c.testVoice),
              ),
              if (!p.gms)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('No Play services: raw GPS', style: TextStyle(color: colors.muted, fontSize: 11.5)),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _btn(String label, Future<void> Function() onTap) => OutlinedButton(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 38),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    ),
    onPressed: onTap,
    child: Text(label.toUpperCase()),
  );

  Widget? _permAction(BuildContext context, KoshController c, String kind, String state) {
    if (state == 'granted') return null;
    if (state == 'blocked') return _btn('Settings', c.openAppSettings);
    return _btn('Allow', () => requestWithDisclosure(context, c, kind));
  }
}

/// Shows the prominent disclosure first if it has not been accepted, then requests.
Future<void> requestWithDisclosure(BuildContext context, KoshController c, String kind) async {
  if (!c.config.value.disclosureAccepted) {
    final accepted = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => const DisclosureScreen(standalone: false)));
    if (accepted != true) return;
  }
  if (!context.mounted) return;
  if (kind == 'backgroundLocation') {
    final go = await showBackgroundLocationPrimer(context);
    if (!go) return;
  }
  await c.requestPermission(kind);
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.title, required this.detail, required this.ok, this.action, this.neutral = false});

  final String title, detail;
  final bool ok;
  final Widget? action;

  /// Information, not a problem: a muted info icon instead of the warning.
  final bool neutral;

  @override
  Widget build(BuildContext context) {
    final colors = TrailColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle : (neutral ? Icons.info_outline : Icons.error),
            color: ok ? colors.onTrail : (neutral ? colors.muted : colors.warn),
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                Text(
                  detail,
                  style: TextStyle(fontSize: 11.5, color: colors.muted, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          if (action != null) ...[const SizedBox(width: 8), action!],
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ cards

class _MonitoringCard extends StatelessWidget {
  const _MonitoringCard();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return SectionCard(
      title: 'Monitoring service',
      icon: Icons.shield_moon,
      child: ValueListenableBuilder<HikeStatus>(
        valueListenable: c.status,
        builder: (context, st, _) => SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            st.tracking ? 'Running in background' : 'Stopped',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
          ),
          subtitle: Text('Works with the screen locked', style: Theme.of(context).textTheme.bodySmall),
          value: st.tracking,
          onChanged: (v) => v ? c.startMonitoring() : c.stopMonitoring(),
        ),
      ),
    );
  }
}

class _VoiceCard extends StatelessWidget {
  const _VoiceCard();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return SectionCard(
      title: 'Voice alerts',
      icon: Icons.record_voice_over,
      child: ValueListenableBuilder<KoshConfig>(
        valueListenable: c.config,
        builder: (context, cfg, _) => Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mute voice & chimes', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
              subtitle: Text('Notifications still vibrate.', style: Theme.of(context).textTheme.bodySmall),
              value: cfg.muted,
              onChanged: c.setMuted,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: c.testVoice,
                icon: const Icon(Icons.campaign_outlined, size: 18),
                label: const Text('VOICE TEST'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DisplayCard extends StatelessWidget {
  const _DisplayCard();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return SectionCard(
      title: 'Look',
      icon: Icons.palette_outlined,
      child: ValueListenableBuilder<KoshConfig>(
        valueListenable: c.config,
        builder: (context, cfg, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [for (final t in themeNames) ButtonSegment(value: t, label: Text(themeLabel(t).toUpperCase()))],
              selected: {themeNames.contains(cfg.themeMode) ? cfg.themeMode : 'dark'},
              onSelectionChanged: (s) => c.setThemeMode(s.first),
            ),
          ],
        ),
      ),
    );
  }
}

class _SimulationCard extends StatelessWidget {
  const _SimulationCard();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return SectionCard(
      title: 'Developer: simulation',
      icon: Icons.science,
      child: ValueListenableBuilder<HikeStatus>(
        valueListenable: c.status,
        builder: (context, st, _) => ValueListenableBuilder<KoshConfig>(
          valueListenable: c.config,
          builder: (context, cfg, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Mock GPS + simulated group',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                ),
                subtitle: Text('Test every alert indoors', style: Theme.of(context).textTheme.bodySmall),
                value: cfg.simulation,
                onChanged: c.setSimulation,
              ),
              if (cfg.simulation) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Force drift off trail',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text('During descent', style: Theme.of(context).textTheme.bodySmall),
                  value: st.simDrift,
                  onChanged: c.setSimDrift,
                ),
                if (!st.tracking)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Runs while monitoring is on',
                      style: TextStyle(color: colors.warn, fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DiagnosticsCard extends StatelessWidget {
  const _DiagnosticsCard();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return SectionCard(
      title: 'Radio diagnostics',
      icon: Icons.bluetooth_searching,
      child: ValueListenableBuilder<BleStatus>(
        valueListenable: c.ble,
        builder: (context, b, _) {
          Widget row(String k, String v) => InfoRow(k, v, labelWidth: 130);
          return Column(
            children: [
              row('BLE status', b.status),
              row('Advertising', b.advertising ? 'yes (fast)' : 'no'),
              row('Scanning', b.scanning ? 'yes (${b.mode == 'low_latency' ? 'continuous' : 'balanced'})' : 'no'),
              row('Long range', switch (b) {
                BleStatus(longRangeSupported: false) => 'not on this phone',
                BleStatus(longRangeSending: true, longRangeListening: true) => 'sending · listening',
                BleStatus(longRangeSending: true) => 'sending',
                BleStatus(longRangeListening: true) => 'listening',
                BleStatus(longRangeSupported: null) => 'unknown',
                _ => 'off',
              }),
              row('Packets rx / tx', '${b.rx} / ${b.tx}'),
              row('Relayed', '${b.relayed}'),
              row('Last packet', b.lastRxAgeMs == null ? 'never' : '${fmtAge(b.lastRxAgeMs)} ago'),
              row('Location source', b.locationSource),
              if (b.error != null) row('Last error', b.error!),
            ],
          );
        },
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard();

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'Privacy',
      icon: Icons.privacy_tip,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Offline. No servers, no accounts. Your trail stays on this phone.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<bool>(builder: (_) => const DisclosureScreen(standalone: false))),
              child: const Text('DISCLOSURE'),
            ),
          ),
        ],
      ),
    );
  }
}

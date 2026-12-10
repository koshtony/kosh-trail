import 'package:flutter/material.dart';

import '../core/controller.dart';
import 'logo.dart';
import 'theme.dart';
import 'widgets.dart';

/// Prominent disclosure shown before any runtime permission prompt (Google Play
/// "Prominent Disclosure and Consent" requirement for background location).
///
/// [standalone]: first-run screen that walks through all permissions, then calls
/// [onDone]. Otherwise it is pushed as a route and pops `true` when the user agrees.
class DisclosureScreen extends StatefulWidget {
  const DisclosureScreen({super.key, this.standalone = true, this.onDone});

  final bool standalone;
  final VoidCallback? onDone;

  @override
  State<DisclosureScreen> createState() => _DisclosureScreenState();
}

class _DisclosureScreenState extends State<DisclosureScreen> {
  bool _busy = false;

  Future<void> _agree() async {
    final c = KoshScope.of(context);
    setState(() => _busy = true);
    await c.setDisclosureAccepted(true);
    if (widget.standalone) {
      await _requestAll(c);
      if (mounted) widget.onDone?.call();
    } else if (mounted) {
      Navigator.of(context).pop(true);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _requestAll(KoshController c) async {
    var p = await c.requestPermission('location');
    if (!mounted) return;
    if (p != null && p.locationGranted && p.backgroundLocation != 'granted') {
      if (await showBackgroundLocationPrimer(context)) {
        p = await c.requestPermission('backgroundLocation');
      }
    }
    if (!mounted) return;
    await c.requestPermission('bluetooth');
    await c.requestPermission('notifications');
  }

  void _decline() {
    if (widget.standalone) {
      widget.onDone?.call();
    } else {
      Navigator.of(context).pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                children: [
                  Row(
                    children: [
                      const ClipOval(child: KoshLogo(size: 48)),
                      const SizedBox(width: 12),
                      Text(
                        'kosh-trail/',
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontSize: 24, color: KoshColors.of(context).accent),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'What the app uses, and why.',
                    style: TextStyle(fontSize: 13, color: colors.muted, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 20),
                  const _Point(
                    icon: Icons.my_location,
                    title: 'Location, also in the background',
                    body:
                        'Records your trail, warns you when you leave it, and shares your position with your group, '
                        'even when the app is closed or the screen is locked. Stored only on this phone.',
                  ),
                  const _Point(
                    icon: Icons.bluetooth,
                    title: 'Bluetooth (Nearby devices)',
                    body:
                        'Sends your group code, number, role and position to nearby phones in your group, and passes '
                        'theirs on. No internet, no servers.',
                  ),
                  const _Point(
                    icon: Icons.notifications_active,
                    title: 'Notifications',
                    body: 'Shows that tracking is on, and safety alerts on the lock screen.',
                  ),
                  const _Point(
                    icon: Icons.battery_alert,
                    title: 'Battery',
                    body: 'Set the app to Unrestricted so tracking keeps running.',
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: c.openBatterySettings,
                      icon: const Icon(Icons.battery_charging_full, size: 18),
                      label: const Text('BATTERY CHECK'),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ActionButton(label: 'Agree & continue', busy: _busy, onPressed: _agree),
                  const SizedBox(height: 6),
                  TextButton(onPressed: _busy ? null : _decline, child: const Text('NOT NOW')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title, body;

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: KCard(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: k.accent, borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 20, color: k.accentText),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title.toUpperCase(), style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(body, style: const TextStyle(fontSize: 12.5, height: 1.4)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Explains the "Allow all the time" step before Android opens its settings page.
Future<bool> showBackgroundLocationPrimer(BuildContext context) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.lock_clock, size: 32),
      title: const Text('ALERTS WHEN LOCKED'),
      content: const Text('Next, choose "Allow all the time". Used only while monitoring is on.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('SKIP')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('CONTINUE')),
      ],
    ),
  );
  return r == true;
}

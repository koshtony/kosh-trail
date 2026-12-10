import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/controller.dart';
import 'core/models.dart';
import 'ui/disclosure_screen.dart';
import 'ui/group_screen.dart';
import 'ui/logo.dart';
import 'ui/roster_screen.dart';
import 'ui/settings_screen.dart';
import 'ui/theme.dart';
import 'ui/trail_screen.dart';
import 'ui/walking_loader.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(KoshBoot(controller: KoshController()));
}

/// Shows the walking-hiker splash while the native engine hands over config and
/// permission state, then fades into the app.
class KoshBoot extends StatefulWidget {
  const KoshBoot({super.key, required this.controller, this.minSplash = const Duration(milliseconds: 1200)});

  final KoshController controller;

  /// Keeps the splash up long enough to read as intentional rather than a flicker.
  final Duration minSplash;

  @override
  State<KoshBoot> createState() => _KoshBootState();
}

class _KoshBootState extends State<KoshBoot> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    try {
      await Future.wait([widget.controller.init(), Future<void>.delayed(widget.minSplash)]);
    } catch (e, st) {
      // Open the app anyway: the Pre-hike check shows what is missing.
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: st, library: 'kosh-trail boot'));
    }
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      child: _ready
          ? KoshTrailApp(key: const ValueKey('app'), controller: widget.controller)
          : MaterialApp(
              key: const ValueKey('splash'),
              debugShowCheckedModeBanner: false,
              theme: buildTheme('dark'),
              home: const _Splash(),
            ),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const ClipOval(child: KoshLogo(size: 52)),
                    const SizedBox(width: 14),
                    Text(
                      'kosh-trail/',
                      style: t.titleLarge?.copyWith(fontSize: 26, color: KoshColors.of(context).accent),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 32),
            const WalkingLoader(size: 110, label: 'Getting ready…'),
          ],
        ),
      ),
    );
  }
}

class KoshTrailApp extends StatefulWidget {
  const KoshTrailApp({super.key, required this.controller});

  final KoshController controller;

  @override
  State<KoshTrailApp> createState() => _KoshTrailAppState();
}

class _KoshTrailAppState extends State<KoshTrailApp> {
  late String _theme = widget.controller.config.value.themeMode;
  late bool _onboarded = widget.controller.config.value.disclosureAccepted;

  @override
  void initState() {
    super.initState();
    widget.controller.config.addListener(_onConfig);
  }

  @override
  void dispose() {
    widget.controller.config.removeListener(_onConfig);
    super.dispose();
  }

  /// Rebuild the MaterialApp only for theme changes, not for every config edit.
  void _onConfig() {
    final t = widget.controller.config.value.themeMode;
    if (t != _theme) setState(() => _theme = t);
  }

  @override
  Widget build(BuildContext context) {
    return KoshScope(
      controller: widget.controller,
      child: MaterialApp(
        title: 'kosh-trail',
        debugShowCheckedModeBanner: false,
        theme: buildTheme('light'),
        darkTheme: buildTheme('dark'),
        themeMode: themeModeFrom(_theme),
        home: _onboarded ? const HomeShell() : DisclosureScreen(onDone: () => setState(() => _onboarded = true)),
      ),
    );
  }
}

class _Section {
  const _Section(this.label, this.icon, this.badge);

  final String label;
  final IconData icon;

  /// Builds the menu badge (null = none).
  final Widget Function(KoshController c, Widget icon)? badge;
}

/// App frame, after bitchat: a text header ("kosh-trail/ @name"), and a flat menu at the bottom.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  static const trailTab = 0, groupTab = 1, rosterTab = 2;

  int _index = trailTab;
  StreamSubscription<String>? _messages;
  AppLifecycleListener? _lifecycle;

  static final _sections = [
    const _Section('Trail', Icons.route, null),
    _Section(
      'Group',
      Icons.radar,
      (c, icon) => ValueListenableBuilder<GroupSnapshot>(
        valueListenable: c.group,
        builder: (context, g, _) =>
            Badge(isLabelVisible: g.unacked.isNotEmpty, label: Text('${g.unacked.length}'), child: icon),
      ),
    ),
    _Section(
      'Roster',
      Icons.badge_outlined,
      (c, icon) => ValueListenableBuilder<RosterStatus>(
        valueListenable: c.rosterStatus,
        builder: (context, r, _) => Badge(isLabelVisible: r.expiredPending || r.closing, smallSize: 9, child: icon),
      ),
    ),
    _Section(
      'Check',
      Icons.fact_check_outlined,
      (c, icon) => ValueListenableBuilder<PermissionSnapshot?>(
        valueListenable: c.permissions,
        builder: (context, p, _) => Badge(isLabelVisible: (p?.issues ?? 0) > 0, smallSize: 9, child: icon),
      ),
    ),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_messages != null) return;
    final c = KoshScope.of(context);
    _messages = c.messages.listen((m) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 5)));
    });
    _lifecycle = AppLifecycleListener(onResume: c.refreshPermissions);
  }

  @override
  void dispose() {
    _messages?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  void _go(int i) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _index = i);
  }

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const _Header(),
        actions: [
          _IdentityChip(onTap: () => _go(rosterTab)),
          _PeersCount(onTap: () => _go(groupTab)),
          const _ThemeMenu(),
        ],
      ),
      // Hidden tabs keep their state but stop animating (saves battery).
      body: IndexedStack(
        index: _index,
        children: [
          for (final (i, tab) in [
            TrailScreen(onOpenGroup: () => _go(groupTab)),
            GroupScreen(onOpenRoster: () => _go(rosterTab)),
            const RosterScreen(),
            const SettingsScreen(),
          ].indexed)
            TickerMode(enabled: i == _index, child: tab),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: k.navBg,
          border: Border(top: BorderSide(color: k.border)),
        ),
        child: SafeArea(
          minimum: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(
            children: [
              for (var i = 0; i < _sections.length; i++)
                Expanded(
                  child: _NavItem(section: _sections[i], controller: c, active: i == _index, onTap: () => _go(i)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.section, required this.controller, required this.active, required this.onTap});

  final _Section section;
  final KoshController controller;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    final color = active ? k.navActiveText : k.navMuted;
    final icon = Icon(section.icon, size: 20, color: color);
    return Semantics(
      button: true,
      selected: active,
      child: Material(
        color: active ? k.navActiveBg : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                section.badge?.call(controller, icon) ?? icon,
                const SizedBox(height: 3),
                Text(
                  section.label.toLowerCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "#7 · 48213": this phone's number and group code, a tap away from the roster.
class _IdentityChip extends StatelessWidget {
  const _IdentityChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    return ValueListenableBuilder<KoshConfig>(
      valueListenable: c.config,
      builder: (context, cfg, _) => ValueListenableBuilder<HikeStatus>(
        valueListenable: c.status,
        builder: (context, st, _) => Tooltip(
          message: 'This phone: number ${cfg.memberId}, group ${cfg.groupId}',
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: st.tracking ? k.success : k.textMuted),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '#${cfg.memberId} · ${cfg.groupId}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: k.textMuted,
                      fontFeatures: tabular,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeMenu extends StatelessWidget {
  const _ThemeMenu();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return ValueListenableBuilder<KoshConfig>(
      valueListenable: c.config,
      builder: (context, cfg, _) => _menu(context, c, cfg),
    );
  }

  Widget _menu(BuildContext context, KoshController c, KoshConfig cfg) {
    final k = KoshColors.of(context);
    final current = themeNames.contains(cfg.themeMode) ? cfg.themeMode : 'dark';
    return PopupMenuButton<String>(
      tooltip: 'Look',
      icon: Icon(Icons.contrast, size: 20, color: k.textMuted),
      onSelected: c.setThemeMode,
      itemBuilder: (_) => [
        for (final t in themeNames) CheckedPopupMenuItem(value: t, checked: current == t, child: Text(themeLabel(t))),
      ],
    );
  }
}

/// "kosh-trail/ @tony", as bitchat shows "bitchat/ @nick".
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    return ValueListenableBuilder<KoshConfig>(
      valueListenable: c.config,
      builder: (context, cfg, _) {
        final name = cfg.myName.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('kosh-trail/'),
              const SizedBox(width: 6),
              Text(
                '@${name.isEmpty ? cfg.memberId : (name.length > 12 ? '${name.substring(0, 12)}…' : name)}',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: k.accent.withValues(alpha: 0.8)),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// People heard on the group code right now, like bitchat's peer count.
class _PeersCount extends StatelessWidget {
  const _PeersCount({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    return ValueListenableBuilder<GroupSnapshot>(
      valueListenable: c.group,
      builder: (context, g, _) {
        final n = g.peers.where((p) => p.seen && !p.stale).length;
        final color = n > 0 ? k.accent : k.textMuted;
        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.group_outlined, size: 18, color: color),
                const SizedBox(width: 4),
                Text(
                  '$n',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color, fontFeatures: tabular),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

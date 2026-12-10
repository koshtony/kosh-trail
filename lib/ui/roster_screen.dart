import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/controller.dart';
import '../core/models.dart';
import '../core/roster_tools.dart';
import 'theme.dart';
import 'widgets.dart';

/// Roster & registration. The organiser builds the event's roster here (everyone gets a
/// number automatically) and ends it afterwards; guides and members register from the
/// organiser's code and see who they are.
class RosterScreen extends StatelessWidget {
  const RosterScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    return ValueListenableBuilder<KoshConfig>(
      valueListenable: c.config,
      builder: (context, cfg, _) {
        final Widget body;
        if (cfg.hasRoster && cfg.rosterOwner) {
          body = _OrganiserView(cfg: cfg);
        } else if (cfg.hasRoster) {
          body = _RegistrationView(cfg: cfg);
        } else {
          body = _NoEventView(cfg: cfg);
        }
        return body;
      },
    );
  }
}

// ------------------------------------------------------------------ banners

/// Shown while the phone tells the ended event's group that it is over, or while an
/// expired roster waits for the hike to end.
class RosterStatusBanner extends StatelessWidget {
  const RosterStatusBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    return ValueListenableBuilder<RosterStatus>(
      valueListenable: c.rosterStatus,
      builder: (context, r, _) {
        final String title, body;
        if (r.closing) {
          final min = ((r.closingLeftMs ?? 0) / 60000).ceil();
          title = 'Event ended';
          body = 'Telling nearby phones · $min min left';
        } else if (r.expiredPending) {
          title = 'Event over';
          body = 'Roster closes when the hike ends.';
        } else {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: KCard(
            borderColor: k.warning,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(r.closing ? Icons.campaign_outlined : Icons.event_busy, color: k.warning),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Label(title, color: k.warning),
                      const SizedBox(height: 4),
                      Text(body, style: const TextStyle(fontSize: 12.5)),
                    ],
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

// ------------------------------------------------------------------ no event

class _NoEventView extends StatelessWidget {
  const _NoEventView({required this.cfg});

  final KoshConfig cfg;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    final t = Theme.of(context).textTheme;
    return ListView(
      padding: pagePadding(context),
      children: [
        const PageTitle('Roster'),
        const RosterStatusBanner(),
        ValueListenableBuilder<RosterStatus>(
          valueListenable: c.rosterStatus,
          builder: (context, r, _) {
            final text = switch (r.lastEnd) {
              'ended' => 'You ended ${_quoted(r.lastEndName)}.',
              'closed' => 'The organiser ended ${_quoted(r.lastEndName)}.',
              'expired' => '${_quoted(r.lastEndName, capital: true)} is over.',
              _ => null,
            };
            if (text == null || r.closing) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: KCard(
                child: Row(
                  children: [
                    Icon(Icons.event_available, color: k.textMuted),
                    const SizedBox(width: 10),
                    Expanded(child: Text(text, style: t.bodySmall?.copyWith(fontSize: 12.5))),
                  ],
                ),
              ),
            );
          },
        ),
        _ChoiceCard(
          icon: Icons.playlist_add,
          title: 'Create a roster',
          body: 'Organiser',
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CreateEventPage())),
        ),
        const SizedBox(height: 12),
        _ChoiceCard(
          icon: Icons.how_to_reg,
          title: 'Join an event',
          body: 'Guides and members',
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const JoinEventPage())),
        ),
        const SizedBox(height: 24),
        SectionCard(
          title: 'This phone',
          icon: Icons.smartphone,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  NumberBadge(cfg.memberId, size: 48, color: k.textMuted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cfg.myName.trim().isEmpty ? 'No name' : cfg.myName.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Pill(cfg.isGuide ? 'Guide' : 'Member'),
                            Pill('Group ${cfg.groupId}', color: k.textMuted),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () =>
                    Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => const JoinEventPage(manualOnly: true))),
                icon: const Icon(Icons.dialpad, size: 18),
                label: const Text('JOIN WITH A GROUP CODE'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

String _quoted(String name, {bool capital = false}) => name.isEmpty ? (capital ? 'The event' : 'the event') : '"$name"';

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({required this.icon, required this.title, required this.body, required this.onTap});

  final IconData icon;
  final String title, body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    final t = Theme.of(context).textTheme;
    return KCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: k.accent, borderRadius: BorderRadius.circular(14)),
            child: Icon(icon, color: k.accentText),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title.toUpperCase(), style: t.titleMedium?.copyWith(letterSpacing: 1)),
                const SizedBox(height: 4),
                Text(body, style: t.bodySmall?.copyWith(fontSize: 12, height: 1.35)),
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: k.textMuted),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ event card

class _EventCard extends StatelessWidget {
  const _EventCard({required this.cfg, this.onEdit});

  final KoshConfig cfg;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    final t = Theme.of(context).textTheme;
    final until = cfg.validUntil;
    final organiser = cfg.entry(cfg.organiserId);
    final guides = cfg.roster.where((e) => e.guide).length;
    return KCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Label('Event'),
                    const SizedBox(height: 4),
                    Text(
                      cfg.rosterName.isEmpty ? 'Untitled event' : cfg.rosterName,
                      style: t.titleLarge?.copyWith(fontSize: 18, letterSpacing: 0.2),
                    ),
                  ],
                ),
              ),
              if (cfg.rosterOwner) Pill('Organiser', color: k.success),
              if (onEdit != null)
                IconButton(
                  tooltip: 'Rename or change the last day',
                  visualDensity: VisualDensity.compact,
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _BigFact(label: 'Group code', value: '${cfg.groupId}'),
              ),
              Expanded(
                child: _BigFact(
                  label: 'People',
                  value: '${cfg.roster.length}',
                  detail: '$guides guide${guides == 1 ? '' : 's'}',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(),
          const SizedBox(height: 6),
          InfoRow('Last day', until == null ? 'No end date' : fmtDay(until)),
          if (organiser != null && !cfg.rosterOwner) InfoRow('Organiser', '#${organiser.id} ${organiser.label}'),
        ],
      ),
    );
  }
}

class _BigFact extends StatelessWidget {
  const _BigFact({required this.label, required this.value, this.detail});

  final String label, value;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Label(label),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: 1, fontFeatures: tabular),
          ),
        ),
        if (detail != null) Text(detail!, style: t.bodySmall),
      ],
    );
  }
}

// ------------------------------------------------------------------ organiser

class _OrganiserView extends StatelessWidget {
  const _OrganiserView({required this.cfg});

  final KoshConfig cfg;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    final guides = cfg.roster.where((e) => e.guide).toList();
    final members = cfg.roster.where((e) => !e.guide).toList();
    final guideIds = guides.map((e) => e.id).toList()..sort();
    return ListView(
      padding: pagePadding(context),
      children: [
        const PageTitle('Roster'),
        const RosterStatusBanner(),
        _EventCard(cfg: cfg, onEdit: () => _editDetails(context, c, cfg)),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _addPeople(context, c, guide: true),
                icon: const Icon(Icons.shield_outlined, size: 18),
                label: oneLine('+ GUIDE'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _addPeople(context, c, guide: false),
                icon: const Icon(Icons.person_add_alt, size: 18),
                label: oneLine('+ MEMBER'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: c.shareEvent,
          icon: const Icon(Icons.share_outlined, size: 18),
          label: const Text('SHARE ROSTER CODE'),
        ),
        const SizedBox(height: 18),
        _ListHeader('Guides (${guides.length})'),
        if (guides.isEmpty) const EmptyState('No guides yet', icon: Icons.shield_outlined),
        for (final g in guides)
          _PersonCard(entry: g, cfg: cfg, guides: guides, color: TrailColors.of(context).guide, editable: true),
        const SizedBox(height: 10),
        _ListHeader(
          'Members (${members.length})',
          trailing: TextButton.icon(
            onPressed: guides.isEmpty || members.isEmpty
                ? null
                : () async {
                    await c.autoBalanceRoster();
                    c.toast('Members shared out across ${guides.length} guide${guides.length == 1 ? '' : 's'}.');
                  },
            icon: const Icon(Icons.balance, size: 16),
            label: const Text('AUTO-BALANCE'),
          ),
        ),
        if (members.isEmpty) const EmptyState('No members yet', icon: Icons.group_outlined),
        for (final m in members)
          _PersonCard(
            entry: m,
            cfg: cfg,
            guides: guides,
            color: TrailColors.of(context).memberColor(guideIds.indexOf(m.guideId)),
            editable: true,
          ),
        const _UnknownPeers(canAdd: true),
        const SizedBox(height: 24),
        SectionCard(
          title: 'After the event',
          icon: Icons.event_busy,
          borderColor: k.danger.withValues(alpha: 0.6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ActionButton(
                label: 'End event & delete roster',
                icon: Icons.delete_forever_outlined,
                color: k.danger,
                onPressed: () => _endEvent(context, c, cfg),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ListHeader extends StatelessWidget {
  const _ListHeader(this.text, {this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 0, 6),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Row(
        children: [
          Expanded(child: Label(text)),
          ?trailing,
        ],
      ),
    ),
  );
}

/// One person on the roster: their number (big), name, role, guide and live status.
class _PersonCard extends StatelessWidget {
  const _PersonCard({
    required this.entry,
    required this.cfg,
    required this.guides,
    required this.color,
    this.editable = false,
  });

  final RosterEntry entry;
  final KoshConfig cfg;
  final List<RosterEntry> guides;
  final Color color;
  final bool editable;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    final t = Theme.of(context).textTheme;
    final isSelf = entry.id == cfg.memberId;
    final isOrganiser = entry.id == cfg.organiserId;
    final guide = entry.guide ? null : cfg.entry(entry.guideId);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: KCard(
        highlight: isSelf,
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Row(
          children: [
            NumberBadge(entry.id, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.titleMedium?.copyWith(fontSize: 14),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (isSelf) Pill('You', color: k.success),
                      if (isOrganiser && !isSelf) const Pill('Organiser'),
                      if (!entry.guide)
                        _GuideChip(entry: entry, guide: guide, guides: guides, editable: editable && guides.isNotEmpty),
                    ],
                  ),
                  const SizedBox(height: 2),
                  isSelf ? Text('This phone', style: t.bodySmall) : PersonLiveStatus(id: entry.id),
                ],
              ),
            ),
            if (editable)
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (v) => _personAction(context, c, cfg, entry, v),
                itemBuilder: (_) => [
                  if (!isSelf) const PopupMenuItem(value: 'invite', child: Text('Send personal invite')),
                  const PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'role', child: Text(entry.guide ? 'Make member' : 'Make guide')),
                  if (!isOrganiser)
                    PopupMenuItem(
                      value: 'remove',
                      child: Text('Remove', style: TextStyle(color: k.danger)),
                    ),
                ],
              )
            else
              const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

/// "WITH #2 SAM ▾": which guide looks after a member; the organiser can change it.
class _GuideChip extends StatelessWidget {
  const _GuideChip({required this.entry, required this.guide, required this.guides, required this.editable});

  final RosterEntry entry;
  final RosterEntry? guide;
  final List<RosterEntry> guides;
  final bool editable;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    final text = guide == null ? 'Any guide' : 'With #${guide!.id} ${guide!.label}';
    final chip = Container(
      padding: const EdgeInsets.fromLTRB(6, 2, 2, 2),
      decoration: BoxDecoration(
        border: Border.all(color: k.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              text.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: k.textMuted),
            ),
          ),
          if (editable) Icon(Icons.arrow_drop_down, size: 16, color: k.textMuted),
        ],
      ),
    );
    if (!editable) return chip;
    return PopupMenuButton<int>(
      tooltip: 'Assign to a guide',
      onSelected: (g) => c.assignToGuide(entry.id, g),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(value: 0, checked: guide == null, child: const Text('Any guide (nearest)')),
        for (final g in guides)
          CheckedPopupMenuItem(value: g.id, checked: guide?.id == g.id, child: Text('#${g.id} ${g.label}')),
      ],
      child: chip,
    );
  }
}

/// Per-row live radio status; rebuilds with group snapshots without rebuilding the list.
class PersonLiveStatus extends StatelessWidget {
  const PersonLiveStatus({super.key, required this.id});

  final int id;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final colors = TrailColors.of(context);
    return ValueListenableBuilder<GroupSnapshot>(
      valueListenable: c.group,
      builder: (context, g, _) {
        final p = g.peers.where((x) => x.id == id).firstOrNull;
        final alert = g.alertingIds.contains(id);
        final (text, color) = switch (p) {
          null || PeerInfo(seen: false) => ('Not heard yet', colors.muted),
          PeerInfo(stale: true) => ('Lost · last heard ${fmtAge(p.ageMs)} ago', colors.offTrail),
          PeerInfo(fading: true) => (
            'Weak signal · heard ${fmtAge(p.ageMs)} ago${p.viaLongRange ? ' · long range' : ''}',
            colors.warn,
          ),
          PeerInfo(distM: null) => ('Heard ${fmtAge(p.ageMs)} ago · no GPS fix', colors.warn),
          _ => (
            '${fmtMeters(p.distM)} ${p.bearing == null ? '' : compass8(p.bearing!)} · ${fmtAge(p.ageMs)} ago'
                '${p.hops > 0 ? ' · via ${p.hops} relay${p.hops > 1 ? 's' : ''}' : ''}'
                '${p.hops == 0 && p.viaLongRange ? ' · long range' : ''}${p.sim ? ' · sim' : ''}',
            alert ? colors.offTrail : colors.muted,
          ),
        };
        return Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600, fontFeatures: tabular),
        );
      },
    );
  }
}

/// Phones heard in this group whose number is not on the roster.
class _UnknownPeers extends StatelessWidget {
  const _UnknownPeers({required this.canAdd});

  final bool canAdd;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    return ValueListenableBuilder<GroupSnapshot>(
      valueListenable: c.group,
      builder: (context, g, _) {
        final roster = c.config.value.roster.map((e) => e.id).toSet();
        final unknown = g.peers.where((p) => p.seen && !roster.contains(p.id) && !p.sim).toList();
        if (unknown.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            const _ListHeader('Heard nearby, not on the roster'),
            for (final p in unknown)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: KCard(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  child: Row(
                    children: [
                      NumberBadge(p.id, size: 38, color: k.textMuted, filled: false),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '${p.guide ? 'Guide' : 'Member'} · ${fmtMeters(p.distM)}',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                      if (canAdd)
                        TextButton(
                          onPressed: () async {
                            final name = await _nameDialog(context, title: 'Add #${p.id}', initial: '');
                            if (name != null) {
                              await c.upsertRosterEntry(RosterEntry(id: p.id, name: name, guide: p.guide));
                            }
                          },
                          child: const Text('ADD'),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// ------------------------------------------------------------------ organiser actions

/// Adds people one after another: type a name, press enter, the next number is ready.
Future<void> _addPeople(BuildContext context, KoshController c, {required bool guide}) async {
  final name = TextEditingController();
  final focus = FocusNode();
  final added = <RosterEntry>[];
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final k = KoshColors.of(ctx);
        final next = nextMemberNumber(c.config.value.roster);
        Future<void> add() async {
          if (name.text.trim().isEmpty || next < 0) return;
          final e = await c.addPerson(name: name.text, guide: guide);
          if (e == null) return;
          setState(() {
            added.add(e);
            name.clear();
          });
          focus.requestFocus();
        }

        return AlertDialog(
          title: Text(guide ? 'ADD GUIDES' : 'ADD MEMBERS'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    NumberBadge(next < 0 ? 0 : next, size: 52, color: guide ? TrailColors.of(ctx).guide : k.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        next < 0 ? 'Roster full' : 'Next number',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(fontSize: 12),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: name,
                  focusNode: focus,
                  autofocus: true,
                  maxLength: 32,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(labelText: guide ? 'Guide name' : 'Member name'),
                  onSubmitted: (_) => add(),
                ),
                if (added.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  const Label('Added'),
                  const SizedBox(height: 4),
                  Text(
                    added.map((e) => '#${e.id} ${e.label}').join('\n'),
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(added.isEmpty ? 'CANCEL' : 'DONE')),
            FilledButton(onPressed: next < 0 ? null : add, child: const Text('ADD')),
          ],
        );
      },
    ),
  );
  focus.dispose();
  if (added.isNotEmpty) {
    c.toast('Added ${added.length}. Share the code again.');
  }
}

Future<String?> _nameDialog(BuildContext context, {required String title, required String initial}) {
  final name = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title.toUpperCase()),
      content: TextField(
        controller: name,
        autofocus: true,
        maxLength: 32,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Name'),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
        FilledButton(onPressed: () => Navigator.pop(ctx, name.text.trim()), child: const Text('SAVE')),
      ],
    ),
  );
}

Future<void> _personAction(BuildContext context, KoshController c, KoshConfig cfg, RosterEntry e, String action) async {
  switch (action) {
    case 'invite':
      await c.shareInvite(e);
    case 'rename':
      final name = await _nameDialog(context, title: 'Rename #${e.id}', initial: e.name);
      if (name != null) await c.updatePerson(e.copyWith(name: name));
    case 'role':
      await c.updatePerson(e.copyWith(guide: !e.guide, guideId: 0));
    case 'remove':
      final ok = await confirmDialog(
        context,
        title: 'Remove #${e.id}?',
        message: '${e.label} comes off the roster.',
        confirm: 'Remove',
        danger: true,
      );
      if (ok) await c.removeRosterEntry(e.id);
  }
}

Future<void> _editDetails(BuildContext context, KoshController c, KoshConfig cfg) async {
  final r = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => CreateEventPage(editing: cfg)));
  if (r == true) c.toast('Saved. Share the code again.');
}

Future<void> _endEvent(BuildContext context, KoshController c, KoshConfig cfg) async {
  var tell = true;
  final until = cfg.validUntil;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final k = KoshColors.of(ctx);
        return AlertDialog(
          title: const Text('END EVENT?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${_quoted(cfg.rosterName, capital: true)} ends now and its code stops working.'),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: tell,
                  onChanged: (v) => setState(() => tell = v ?? true),
                  title: const Text('Tell nearby phones', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                  subtitle: const Text('Bluetooth on for 10 min', style: TextStyle(fontSize: 11.5)),
                ),
                if (until != null)
                  Text(
                    'Phones out of range: after ${fmtDay(until)}',
                    style: TextStyle(fontSize: 11.5, color: k.textMuted),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: k.danger, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('END EVENT'),
            ),
          ],
        );
      },
    ),
  );
  if (ok == true) await c.endEvent(tellNearby: tell);
}

// ------------------------------------------------------------------ participant

class _RegistrationView extends StatelessWidget {
  const _RegistrationView({required this.cfg});

  final KoshConfig cfg;

  @override
  Widget build(BuildContext context) {
    final c = KoshScope.of(context);
    final k = KoshColors.of(context);
    final t = Theme.of(context).textTheme;
    final colors = TrailColors.of(context);
    final me = cfg.self;
    final guides = cfg.roster.where((e) => e.guide).toList();
    final guideIds = guides.map((e) => e.id).toList()..sort();
    final myGuide = (me == null || me.guide) ? null : cfg.entry(me.guideId);
    Color colorOf(RosterEntry e) => e.guide ? colors.guide : colors.memberColor(guideIds.indexOf(e.guideId));
    return ListView(
      padding: pagePadding(context),
      children: [
        const PageTitle('Registration'),
        const RosterStatusBanner(),
        KCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Label('You are'),
              const SizedBox(height: 10),
              Row(
                children: [
                  NumberBadge(cfg.memberId, size: 76, color: me == null ? k.accent : colorOf(me)),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          me?.label ?? (cfg.myName.isEmpty ? 'Number ${cfg.memberId}' : cfg.myName),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.titleLarge?.copyWith(fontSize: 18),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Pill(cfg.isGuide ? 'Guide' : 'Member', color: cfg.isGuide ? colors.guide : null),
                            if (myGuide != null) Pill('With #${myGuide.id} ${myGuide.label}', color: k.textMuted),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _EventCard(cfg: cfg),
        const SizedBox(height: 18),
        _ListHeader('On this roster (${cfg.roster.length})'),
        for (final e in [...cfg.roster]..sort((a, b) => a.guide == b.guide ? a.id.compareTo(b.id) : (a.guide ? -1 : 1)))
          _PersonCard(entry: e, cfg: cfg, guides: guides, color: colorOf(e)),
        const _UnknownPeers(canAdd: false),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const JoinEventPage())),
          icon: const Icon(Icons.sync, size: 18),
          label: const Text('PASTE AN UPDATED CODE'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: k.danger,
            side: BorderSide(color: k.danger.withValues(alpha: 0.6)),
          ),
          onPressed: () async {
            final ok = await confirmDialog(
              context,
              title: 'Leave event?',
              message: 'Stop being #${cfg.memberId} on ${_quoted(cfg.rosterName)}?',
              confirm: 'Leave',
              danger: true,
            );
            if (ok) await c.leaveEvent();
          },
          icon: const Icon(Icons.logout, size: 18),
          label: const Text('LEAVE EVENT'),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ create / edit

/// Organiser: names the event and its last day. With [editing] it changes an existing event.
class CreateEventPage extends StatefulWidget {
  const CreateEventPage({super.key, this.editing});

  final KoshConfig? editing;

  @override
  State<CreateEventPage> createState() => _CreateEventPageState();
}

class _CreateEventPageState extends State<CreateEventPage> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.editing?.rosterName ?? '');
  late final _me = TextEditingController();
  bool _guide = true;
  late DateTime? _until = widget.editing == null ? DateTime.now() : widget.editing!.validUntil;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_me.text.isEmpty) _me.text = KoshScope.of(context).config.value.myName;
  }

  @override
  void dispose() {
    _name.dispose();
    _me.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _until ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'LAST DAY OF THE EVENT',
    );
    if (d != null) setState(() => _until = d);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final c = KoshScope.of(context);
    setState(() => _busy = true);
    final ok = widget.editing == null
        ? await c.createEvent(name: _name.text, myName: _me.text, iAmGuide: _guide, until: _until)
        : await c.updateEventDetails(name: _name.text, until: _until);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      if (widget.editing == null) c.toast('Roster created. You are #1.');
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    final editing = widget.editing != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'EDIT EVENT' : 'CREATE A ROSTER')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            PageTitle(editing ? 'Event details' : 'New event'),
            const Label('Event name'),
            const SizedBox(height: 6),
            TextFormField(
              controller: _name,
              autofocus: !editing,
              maxLength: maxEventName,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'e.g. Mt Kenya day hike'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Give the event a name' : null,
            ),
            if (!editing) ...[
              const SizedBox(height: 4),
              const Label('Your name'),
              const SizedBox(height: 6),
              TextFormField(
                controller: _me,
                maxLength: 32,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(hintText: 'How the group knows you'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your name' : null,
              ),
              KCard(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: SwitchListTile(
                  value: _guide,
                  onChanged: (v) => setState(() => _guide = v),
                  title: const Text('I am a guide', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Label('Last day'),
            const SizedBox(height: 6),
            KCard(
              onTap: _until == null ? null : _pickDay,
              child: Row(
                children: [
                  Icon(Icons.event, color: _until == null ? k.textMuted : k.textMain),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _until == null ? 'No end date' : fmtDay(_until!),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: _until == null ? k.textMuted : null,
                      ),
                    ),
                  ),
                  if (_until != null) TextButton(onPressed: _pickDay, child: const Text('CHANGE')),
                ],
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _until == null,
              onChanged: (v) => setState(() => _until = v == true ? null : DateTime.now()),
              title: const Text('No end date', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 16),
            ActionButton(
              label: editing ? 'Save' : 'Create roster',
              icon: editing ? Icons.check : Icons.playlist_add_check,
              busy: _busy,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ join / registration

/// Registration: paste the organiser's code, confirm who you are. With [manualOnly], joins
/// a group by its code and a number instead.
class JoinEventPage extends StatefulWidget {
  const JoinEventPage({super.key, this.manualOnly = false});

  final bool manualOnly;

  @override
  State<JoinEventPage> createState() => _JoinEventPageState();
}

class _JoinEventPageState extends State<JoinEventPage> {
  final _text = TextEditingController();
  RosterCode? _code;
  int? _picked;
  bool _pickOther = false;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _parse(String raw) {
    final code = decodeRosterCode(raw);
    final cfg = KoshScope.of(context).config.value;
    setState(() {
      _code = code;
      _pickOther = false;
      // Re-pasting your own event keeps you as who you were.
      final again = code != null && code.isEvent && code.rosterId == cfg.rosterId && code.entry(cfg.memberId) != null;
      _picked = code?.forId ?? (again ? cfg.memberId : null);
    });
  }

  Future<void> _paste() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      KoshScope.of(context).toast('Clipboard is empty');
      return;
    }
    _text.text = text;
    _parse(text);
  }

  Future<void> _join() async {
    final code = _code, id = _picked;
    if (code == null || id == null) return;
    final c = KoshScope.of(context);
    setState(() => _busy = true);
    final ok = await c.joinEvent(code, id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      final me = code.entry(id)!;
      c.toast('Registered as #${me.id} ${me.label}${code.name.isEmpty ? '' : ' on "${code.name}"'}.');
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    final cfg = KoshScope.of(context).config.value;
    final code = _code;
    final problem = code?.problem(now: DateTime.now(), revoked: cfg.revokedRosters);
    return Scaffold(
      appBar: AppBar(title: Text(widget.manualOnly ? 'JOIN WITH A GROUP CODE' : 'JOIN AN EVENT')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          if (!widget.manualOnly) ...[
            const PageTitle('Registration'),
            const Label('Roster code'),
            const SizedBox(height: 6),
            TextField(
              controller: _text,
              minLines: 3,
              maxLines: 5,
              onChanged: _parse,
              style: const TextStyle(fontSize: 12),
              decoration: const InputDecoration(hintText: 'Paste the organiser\'s message'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _paste,
                    icon: const Icon(Icons.content_paste, size: 18),
                    label: const Text('PASTE'),
                  ),
                ),
                if (_text.text.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () {
                      _text.clear();
                      _parse('');
                    },
                    child: const Text('CLEAR'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            if (code == null && _text.text.trim().isNotEmpty)
              KCard(
                borderColor: k.danger,
                child: Text(
                  'Not a roster code',
                  style: TextStyle(color: k.danger, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            if (code != null) ..._preview(context, code, problem),
            const SizedBox(height: 28),
            const Divider(),
            const SizedBox(height: 16),
          ],
          _ManualJoin(cfg: cfg, expanded: widget.manualOnly),
        ],
      ),
    );
  }

  List<Widget> _preview(BuildContext context, RosterCode code, String? problem) {
    final k = KoshColors.of(context);
    final t = Theme.of(context).textTheme;
    final colors = TrailColors.of(context);
    final organiser = code.organiser;
    final invitee = _pickOther ? null : code.invitee;
    final until = code.validUntil;
    return [
      KCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Label('Event'),
            const SizedBox(height: 4),
            Text(
              code.isEvent ? (code.name.isEmpty ? 'Untitled event' : code.name) : 'Group roster (older code)',
              style: t.titleLarge?.copyWith(fontSize: 18),
            ),
            const SizedBox(height: 10),
            InfoRow('Group code', '${code.groupId}'),
            if (organiser != null) InfoRow('Organiser', '#${organiser.id} ${organiser.label}'),
            InfoRow('Last day', until == null ? 'No end date' : fmtDay(until)),
            InfoRow('People', '${code.roster.length}'),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (problem != null)
        KCard(
          borderColor: k.danger,
          child: Row(
            children: [
              Icon(Icons.block, color: k.danger),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  problem,
                  style: TextStyle(color: k.danger, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        )
      else ...[
        if (invitee != null) ...[
          const Label('This invite is for'),
          const SizedBox(height: 6),
          KCard(
            highlight: true,
            borderColor: k.accent,
            child: Row(
              children: [
                NumberBadge(invitee.id, size: 60, color: invitee.guide ? colors.guide : k.accent),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(invitee.label, style: t.titleLarge?.copyWith(fontSize: 17)),
                      const SizedBox(height: 4),
                      Pill(invitee.guide ? 'Guide' : 'Member'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() {
                _pickOther = true;
                _picked = null;
              }),
              child: const Text('NOT YOU?'),
            ),
          ),
        ] else ...[
          const Label('Who are you?'),
          const SizedBox(height: 6),
          for (final e in [...code.roster]..sort((a, b) => a.id.compareTo(b.id)))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: KCard(
                highlight: _picked == e.id,
                borderColor: _picked == e.id ? k.accent : null,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                onTap: () => setState(() => _picked = e.id),
                child: Row(
                  children: [
                    NumberBadge(e.id, size: 40, color: e.guide ? colors.guide : k.textMuted, filled: _picked == e.id),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(e.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium),
                    ),
                    Pill(e.guide ? 'Guide' : 'Member', color: k.textMuted),
                    const SizedBox(width: 6),
                    Icon(
                      _picked == e.id ? Icons.radio_button_checked : Icons.radio_button_off,
                      size: 20,
                      color: _picked == e.id ? k.textMain : k.textMuted,
                    ),
                  ],
                ),
              ),
            ),
        ],
        const SizedBox(height: 10),
        ActionButton(
          label: _picked == null ? 'Pick your name' : 'Register as #$_picked',
          icon: Icons.how_to_reg,
          busy: _busy,
          onPressed: _picked == null ? null : _join,
        ),
      ],
    ];
  }
}

/// No roster code: the same group code and a unique number on every phone is enough.
class _ManualJoin extends StatefulWidget {
  const _ManualJoin({required this.cfg, required this.expanded});

  final KoshConfig cfg;
  final bool expanded;

  @override
  State<_ManualJoin> createState() => _ManualJoinState();
}

class _ManualJoinState extends State<_ManualJoin> {
  final _form = GlobalKey<FormState>();
  late final _group = TextEditingController(text: '${widget.cfg.groupId}');
  late final _number = TextEditingController(text: '${widget.cfg.memberId}');
  late final _name = TextEditingController(text: widget.cfg.myName);
  late bool _guide = widget.cfg.isGuide;
  late bool _open = widget.expanded;
  bool _busy = false;

  @override
  void dispose() {
    _group.dispose();
    _number.dispose();
    _name.dispose();
    super.dispose();
  }

  static String? _range(String? v, int min, int max) {
    final n = int.tryParse(v ?? '');
    return (n == null || n < min || n > max) ? 'Enter $min–$max' : null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final c = KoshScope.of(context);
    if (c.config.value.hasRoster) {
      final ok = await confirmDialog(
        context,
        title: 'Leave the event?',
        message: 'This phone leaves ${_quoted(c.config.value.rosterName)}.',
        confirm: 'Leave & join',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    final ok = await c.joinManually(
      groupId: int.parse(_group.text),
      memberId: int.parse(_number.text),
      isGuide: _guide,
      name: _name.text,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      c.toast('This phone is now #${_number.text} in group ${_group.text}.');
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_open) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Label('No code?'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => setState(() => _open = true),
            icon: const Icon(Icons.dialpad, size: 18),
            label: const Text('JOIN WITH A GROUP CODE'),
          ),
        ],
      );
    }
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageTitle('Group code'),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: TextFormField(
                  controller: _group,
                  decoration: const InputDecoration(labelText: 'Group code', helperText: '1–65535'),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  validator: (v) => _range(v, 1, 65535),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: TextFormField(
                  controller: _number,
                  decoration: const InputDecoration(labelText: 'My number', helperText: '1–254'),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  validator: (v) => _range(v, 1, 254),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _name,
            maxLength: 32,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'My name'),
          ),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('MEMBER'), icon: Icon(Icons.hiking, size: 18)),
              ButtonSegment(value: true, label: Text('GUIDE'), icon: Icon(Icons.shield_outlined, size: 18)),
            ],
            selected: {_guide},
            onSelectionChanged: (s) => setState(() => _guide = s.first),
          ),
          const SizedBox(height: 16),
          ActionButton(label: 'Join group', icon: Icons.group_add_outlined, busy: _busy, onPressed: _save),
        ],
      ),
    );
  }
}

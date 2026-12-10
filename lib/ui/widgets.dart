import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// Page padding that clears the floating bottom menu (the Scaffold adds its height to the
/// bottom inset because the body extends behind it).
EdgeInsets pagePadding(BuildContext context) =>
    EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom);

/// Button label kept on one line: shrinks a little on narrow phones instead of wrapping.
Widget oneLine(String text) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, softWrap: false));

/// Bordered card, radius 12.
class KCard extends StatelessWidget {
  const KCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
    this.highlight = false,
    this.borderColor,
    this.color,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final bool highlight;
  final Color? borderColor;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = KoshColors.of(context);
    return Material(
      color: color ?? (highlight ? c.bgCardHover : c.bgCard),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor ?? c.border, width: borderColor == null ? 1 : 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Small uppercase muted label (section headings, field captions).
class Label extends StatelessWidget {
  const Label(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color));
}

class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {super.key, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title.toLowerCase(), style: t.titleLarge),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, style: t.bodySmall),
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Card with an uppercase caption, optional icon and trailing widget.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.icon,
    this.borderColor,
    this.padding = _defaultPadding,
  });

  static const _defaultPadding = EdgeInsets.fromLTRB(14, 12, 14, 14);

  final String title;
  final Widget child;
  final Widget? trailing;
  final IconData? icon;
  final Color? borderColor;

  /// Around the content. A narrower one lets the content (the radar) use more width; the
  /// title stays lined up with other cards.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final c = KoshColors.of(context);
    return KCard(
      borderColor: borderColor,
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.only(
              left: math.max(0, _defaultPadding.left - padding.left),
              right: math.max(0, _defaultPadding.right - padding.right),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 28),
              child: Row(
                children: [
                  if (icon != null) ...[Icon(icon, size: 16, color: c.textMuted), const SizedBox(width: 8)],
                  Expanded(child: Label(title)),
                  ?trailing,
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color, this.solid = false});

  final String text;
  final Color? color;

  /// Filled with [color] instead of a 15 % tint.
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final c = KoshColors.of(context);
    final fg = color ?? c.textMain;
    final onSolid = fg.computeLuminance() > 0.45 ? Colors.black : Colors.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: solid ? fg : fg.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: solid ? onSolid : fg),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.message, {super.key, this.icon = Icons.inbox_outlined});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = KoshColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      child: Column(
        children: [
          Icon(icon, color: c.textMuted, size: 28),
          const SizedBox(height: 8),
          Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// Full-width primary button; shows a spinner while [busy].
class ActionButton extends StatelessWidget {
  const ActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.icon,
    this.color,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final IconData? icon;

  /// Background override, e.g. the danger colour.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = KoshColors.of(context);
    final fg = color == null ? c.accentText : (color!.computeLuminance() > 0.45 ? Colors.black : Colors.white);
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: busy ? null : onPressed,
        style: color == null ? null : FilledButton.styleFrom(backgroundColor: color, foregroundColor: fg),
        child: busy
            ? SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[Icon(icon, size: 18), const SizedBox(width: 8)],
                  Flexible(child: oneLine(label.toUpperCase())),
                ],
              ),
      ),
    );
  }
}

/// A member number, big enough to read and remember: "#7".
class NumberBadge extends StatelessWidget {
  const NumberBadge(this.number, {super.key, this.size = 44, this.color, this.filled = true});

  final int number;
  final double size;
  final Color? color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = KoshColors.of(context);
    final bg = color ?? c.accent;
    final fg = filled ? (bg.computeLuminance() > 0.45 ? Colors.black : Colors.white) : bg;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: filled ? bg : Colors.transparent,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: filled ? null : Border.all(color: bg, width: 2),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: EdgeInsets.all(size * 0.1),
          child: Text(
            '#$number',
            style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w900, color: fg, fontFeatures: tabular),
          ),
        ),
      ),
    );
  }
}

/// Large outdoor-readable status pill.
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.label, required this.color, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final onColor = color.computeLuminance() > 0.45 ? Colors.black : Colors.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 18, color: onColor), const SizedBox(width: 6)],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(color: onColor, fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: 1),
            ),
          ),
        ],
      ),
    );
  }
}

class MetricTile extends StatelessWidget {
  const MetricTile({super.key, required this.label, required this.value, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Label(label),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color, fontFeatures: tabular),
          ),
        ),
      ],
    );
  }
}

/// Labelled slider with discrete steps and a live value readout.
class DistanceSlider extends StatelessWidget {
  const DistanceSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.onChangeEnd,
    this.step = 5,
  });

  final String label;
  final double value, min, max, step;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  /// Label column width, shared with other one-line settings rows.
  static const labelWidth = 100.0;

  /// One line: label, slider, value.
  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: labelWidth,
          child: Align(
            alignment: Alignment.centerLeft,
            child: DefaultTextStyle.merge(
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              child: oneLine(label),
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: ((max - min) / step).round(),
              label: '${value.round()} m',
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
        ),
        SizedBox(
          width: 58,
          child: Text(
            '${value.round()} m',
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, fontFeatures: tabular),
          ),
        ),
      ],
    );
  }
}

/// Key / value line for details cards.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.valueColor, this.labelWidth = 110});

  final String label, value;
  final Color? valueColor;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: labelWidth,
            child: Text(label.toUpperCase(), style: t.labelSmall),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: valueColor, fontFeatures: tabular),
            ),
          ),
        ],
      ),
    );
  }
}

/// Yes / no dialog in the app's style. Returns true only on confirm.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  bool danger = false,
}) async {
  final c = KoshColors.of(context);
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title.toUpperCase()),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: c.danger, foregroundColor: Colors.white) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirm.toUpperCase()),
        ),
      ],
    ),
  );
  return r == true;
}

/// One-field text dialog. Returns the trimmed text on confirm, null on cancel or empty.
/// The dialog owns its controller, so nothing is disposed while it animates out.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String? intro,
  String confirm = 'Save',
  String cancel = 'Cancel',
  int maxLength = 60,
}) async {
  final r = await showDialog<String>(
    context: context,
    builder: (_) => _PromptDialog(
      title: title,
      label: label,
      initial: initial,
      intro: intro,
      confirm: confirm,
      cancel: cancel,
      maxLength: maxLength,
    ),
  );
  final t = r?.trim();
  return t == null || t.isEmpty ? null : t;
}

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.intro,
    required this.confirm,
    required this.cancel,
    required this.maxLength,
  });

  final String title, label, initial, confirm, cancel;
  final String? intro;
  final int maxLength;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _ctl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title.toUpperCase()),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.intro != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(widget.intro!)),
        TextField(
          controller: _ctl,
          autofocus: true,
          maxLength: widget.maxLength,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: widget.label),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(widget.cancel.toUpperCase())),
      FilledButton(onPressed: () => Navigator.pop(context, _ctl.text), child: Text(widget.confirm.toUpperCase())),
    ],
  );
}

/// Small square button that floats over a map or the radar.
class MapButton extends StatelessWidget {
  const MapButton({super.key, required this.tooltip, required this.icon, required this.onPressed, this.active = false});

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  /// Drawn in the accent colour (the mode is on).
  final bool active;

  @override
  Widget build(BuildContext context) {
    final k = KoshColors.of(context);
    final bg = Theme.of(context).colorScheme.surfaceContainerLowest;
    return SizedBox(
      width: 40,
      height: 40,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          padding: EdgeInsets.zero,
          backgroundColor: active ? k.accentSoft : bg.withValues(alpha: 0.88),
          foregroundColor: active ? k.accent : k.textMain,
          side: BorderSide(color: active ? k.accent : k.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        icon: Icon(icon, size: 20),
      ),
    );
  }
}

/// Full-screen pages: hides the system bars and lets the phone turn sideways while
/// open; restores portrait and the bars on close.
mixin FullScreenMode<T extends StatefulWidget> on State<T> {
  @override
  void initState() {
    super.initState();
    _system(full: true);
  }

  @override
  void dispose() {
    _system(full: false);
    super.dispose();
  }

  static void _system({required bool full}) {
    Future<void> run() async {
      try {
        await SystemChrome.setEnabledSystemUIMode(full ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          if (full) ...[DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
        ]);
      } catch (_) {
        // No platform (tests): nothing to change.
      }
    }

    run();
  }
}

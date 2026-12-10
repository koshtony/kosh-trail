import 'package:flutter/material.dart';

/// Semantic colours used by painters and badges.
@immutable
class TrailColors extends ThemeExtension<TrailColors> {
  const TrailColors({
    required this.onTrail,
    required this.offTrail,
    required this.warn,
    required this.ascent,
    required this.descent,
    required this.route,
    required this.corridor,
    required this.position,
    required this.guide,
    required this.grid,
    required this.muted,
    required this.unassigned,
    required this.memberPalette,
  });

  final Color onTrail, offTrail, warn, corridor, position, guide, grid, muted, unassigned;

  /// Map lines: the way up (green), the way down (yellow), a followed trail (grey).
  /// Off-trail parts of either are [offTrail] red.
  final Color ascent, descent, route;
  final List<Color> memberPalette;

  static TrailColors of(BuildContext context) => Theme.of(context).extension<TrailColors>()!;

  static const dark = TrailColors(
    onTrail: Color(0xFF32D74B),
    offTrail: Color(0xFFFF453A),
    warn: Color(0xFFFFD60A),
    ascent: Color(0xFF32D74B),
    descent: Color(0xFFFFD60A),
    route: Color(0xFF8E8E93),
    corridor: Color(0x3332D74B),
    position: Color(0xFF0A84FF),
    guide: Color(0xFFBF5AF2),
    grid: Color(0x3332D74B),
    muted: Color(0xFF8A939E),
    unassigned: Color(0xFFF5F7FA),
    memberPalette: [Color(0xFF0A84FF), Color(0xFFFF80AB), Color(0xFF64D2FF), Color(0xFFFFD60A), Color(0xFFA7FFEB)],
  );

  static const light = TrailColors(
    onTrail: Color(0xFF248A3D),
    offTrail: Color(0xFFD70015),
    warn: Color(0xFF7A5F00),
    ascent: Color(0xFF248A3D),
    descent: Color(0xFF9A7800),
    route: Color(0xFF8E8E93),
    corridor: Color(0x33248A3D),
    position: Color(0xFF007AFF),
    guide: Color(0xFFAF52DE),
    grid: Color(0x33248A3D),
    muted: Color(0xFF555B61),
    unassigned: Color(0xFF263238),
    memberPalette: [Color(0xFF007AFF), Color(0xFFC2185B), Color(0xFF00838F), Color(0xFF7A5F00), Color(0xFF6D4C41)],
  );

  Color memberColor(int guideIndex) => guideIndex < 0 ? unassigned : memberPalette[guideIndex % memberPalette.length];

  @override
  TrailColors copyWith() => this;

  @override
  TrailColors lerp(TrailColors? other, double t) => t < 0.5 ? this : (other ?? this);
}

/// Looks, after bitchat: dark (green on black, the default), light, or follow the phone.
/// Older settings ('bw', 'navy') read as dark.
const themeNames = ['system', 'dark', 'light'];

String themeLabel(String name) => switch (name) {
  'system' => 'System',
  'light' => 'Light',
  _ => 'Dark',
};

ThemeMode themeModeFrom(String s) => switch (s) {
  'light' => ThemeMode.light,
  'system' => ThemeMode.system,
  _ => ThemeMode.dark,
};

/// Surface and text colours of the current look (the trail's safety colours are in [TrailColors]).
@immutable
class KoshColors extends ThemeExtension<KoshColors> {
  const KoshColors({
    required this.bgMain,
    required this.bgCard,
    required this.bgCardHover,
    required this.border,
    required this.textMain,
    required this.textMuted,
    required this.accent,
    required this.accentText,
    required this.accentSoft,
    required this.navBg,
    required this.navMuted,
    required this.navActiveBg,
    required this.navActiveText,
    required this.danger,
    required this.success,
    required this.warning,
  });

  final Color bgMain, bgCard, bgCardHover, border, textMain, textMuted, accent, accentText;

  /// Tinted fill behind accent text (selected items).
  final Color accentSoft;
  final Color navBg, navMuted, navActiveBg, navActiveText;
  final Color danger, success, warning;

  static const dark = KoshColors(
    bgMain: Color(0xFF000000),
    bgCard: Color(0xFF0E150E),
    bgCardHover: Color(0xFF182118),
    border: Color(0xFF2A3A2A),
    textMain: Color(0xFFF5F5F5),
    textMuted: Color(0xFF9AA69A),
    accent: Color(0xFF32D74B),
    accentText: Color(0xFF000000),
    accentSoft: Color(0xFF163D1D),
    navBg: Color(0xFF000000),
    navMuted: Color(0xFF6B776B),
    navActiveBg: Color(0xFF163D1D),
    navActiveText: Color(0xFF32D74B),
    danger: Color(0xFFFF453A),
    success: Color(0xFF32D74B),
    warning: Color(0xFFFFD60A),
  );

  static const light = KoshColors(
    bgMain: Color(0xFFFFFFFF),
    bgCard: Color(0xFFF2F6F2),
    bgCardHover: Color(0xFFE7EDE7),
    border: Color(0xFFCBD6CB),
    textMain: Color(0xFF131A13),
    textMuted: Color(0xFF4C574C),
    accent: Color(0xFF248A3D),
    accentText: Color(0xFFFFFFFF),
    accentSoft: Color(0xFFD5F1D8),
    navBg: Color(0xFFFFFFFF),
    navMuted: Color(0xFF757F75),
    navActiveBg: Color(0xFFD5F1D8),
    navActiveText: Color(0xFF0A3212),
    danger: Color(0xFFD70015),
    success: Color(0xFF248A3D),
    warning: Color(0xFF7A5F00),
  );

  static KoshColors of(BuildContext context) => Theme.of(context).extension<KoshColors>()!;

  @override
  KoshColors copyWith() => this;

  @override
  KoshColors lerp(ThemeExtension<KoshColors>? other, double t) => t < 0.5 ? this : (other as KoshColors? ?? this);
}

/// Monospace everywhere, like Beezy Sales.
const mono = 'monospace';
const monoFallback = ['RobotoMono', 'Menlo', 'Courier New', 'Courier'];

ThemeData buildTheme(String name) {
  final dark = name != 'light';
  final c = dark ? KoshColors.dark : KoshColors.light;
  final trail = dark ? TrailColors.dark : TrailColors.light;
  final base = ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    fontFamily: mono,
    fontFamilyFallback: monoFallback,
  );
  final radius = BorderRadius.circular(10);
  OutlineInputBorder outline(Color color) => OutlineInputBorder(
    borderRadius: radius,
    borderSide: BorderSide(color: color),
  );

  return base.copyWith(
    extensions: [c, trail],
    scaffoldBackgroundColor: c.bgMain,
    colorScheme: ColorScheme.fromSeed(seedColor: c.accent, brightness: dark ? Brightness.dark : Brightness.light)
        .copyWith(
          primary: c.accent,
          onPrimary: c.accentText,
          secondary: c.accent,
          onSecondary: c.accentText,
          surface: c.bgCard,
          onSurface: c.textMain,
          onSurfaceVariant: c.textMuted,
          surfaceContainerLowest: c.bgMain,
          surfaceContainerLow: c.bgCard,
          surfaceContainer: c.bgCard,
          surfaceContainerHigh: c.bgCardHover,
          surfaceContainerHighest: c.bgCardHover,
          error: c.danger,
          outline: c.border,
          outlineVariant: c.border,
        ),
    textTheme: base.textTheme
        .apply(bodyColor: c.textMain, displayColor: c.textMain, fontFamily: mono)
        .copyWith(
          titleLarge: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textMain, fontFamily: mono),
          titleMedium: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
            color: c.textMain,
            fontFamily: mono,
          ),
          bodyLarge: TextStyle(fontSize: 14, color: c.textMain, fontFamily: mono),
          bodyMedium: TextStyle(fontSize: 13.5, color: c.textMain, fontFamily: mono),
          bodySmall: TextStyle(fontSize: 12, color: c.textMuted, fontFamily: mono),
          labelSmall: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
            color: c.textMuted,
            fontFamily: mono,
          ),
        ),
    appBarTheme: AppBarTheme(
      backgroundColor: c.bgMain,
      foregroundColor: c.textMain,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: c.border)),
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.accent, fontFamily: mono),
    ),
    dividerTheme: DividerThemeData(color: c.border, space: 1, thickness: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? Colors.black.withValues(alpha: 0.2) : Colors.black.withValues(alpha: 0.03),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      hintStyle: TextStyle(color: c.textMuted, fontSize: 12.5),
      labelStyle: TextStyle(color: c.textMuted, fontSize: 12, fontWeight: FontWeight.w700),
      helperStyle: TextStyle(color: c.textMuted, fontSize: 11),
      border: outline(c.border),
      enabledBorder: outline(c.border),
      focusedBorder: outline(c.accent),
      errorBorder: outline(c.danger),
      focusedErrorBorder: outline(c.danger),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.accent,
        foregroundColor: c.accentText,
        disabledBackgroundColor: c.accent.withValues(alpha: 0.35),
        disabledForegroundColor: c.accentText.withValues(alpha: 0.7),
        textStyle: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1, fontSize: 12.5, fontFamily: mono),
        shape: RoundedRectangleBorder(borderRadius: radius),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        minimumSize: const Size(48, 48),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.textMain,
        side: BorderSide(color: c.border),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, fontFamily: mono),
        shape: RoundedRectangleBorder(borderRadius: radius),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        minimumSize: const Size(48, 48),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.accent,
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, fontFamily: mono),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: c.textMain)),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.bgCard),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.accentText : c.textMuted,
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.accentText : c.textMuted,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: c.border)),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontWeight: FontWeight.w800, fontSize: 12, fontFamily: mono)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: radius)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.bgCard,
      selectedColor: c.accent,
      side: BorderSide(color: c.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      labelStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: c.textMain, fontFamily: mono),
      secondaryLabelStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: c.accentText, fontFamily: mono),
      checkmarkColor: c.accentText,
      showCheckmark: false,
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.accent : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(c.accentText),
      side: BorderSide(color: c.textMuted),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.textMuted),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accentText : c.textMuted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.bgCardHover),
      trackOutlineColor: WidgetStatePropertyAll(c.border),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 6,
      activeTrackColor: c.accent,
      thumbColor: c.accent,
      inactiveTrackColor: c.textMain.withValues(alpha: 0.15),
      valueIndicatorColor: c.accent,
      valueIndicatorTextStyle: TextStyle(fontWeight: FontWeight.w800, color: c.accentText, fontFamily: mono),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.bgCard,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.bgCard,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.6,
        color: c.textMain,
        fontFamily: mono,
      ),
      contentTextStyle: TextStyle(fontSize: 12.5, height: 1.4, color: c.textMain, fontFamily: mono),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: c.border),
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: c.bgCard,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.bgCard,
      contentTextStyle: TextStyle(color: c.textMain, fontSize: 12.5, fontWeight: FontWeight.w700, fontFamily: mono),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: c.border),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.accent),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.accent,
      selectionColor: c.accent.withValues(alpha: 0.3),
      selectionHandleColor: c.accent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.bgCard,
      surfaceTintColor: Colors.transparent,
      textStyle: TextStyle(fontSize: 12.5, color: c.textMain, fontFamily: mono),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: c.border),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.bgCard,
      foregroundColor: c.textMain,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: c.border),
      ),
    ),
    badgeTheme: BadgeThemeData(backgroundColor: c.danger, textColor: Colors.white),
  );
}

const tabular = [FontFeature.tabularFigures()];

String fmtDistance(double? m) {
  if (m == null) return '—';
  if (m < 1000) return '${m.round()} m';
  return '${(m / 1000).toStringAsFixed(m < 10000 ? 2 : 1)} km';
}

String fmtMeters(double? m) => m == null ? '—' : '${m.round()} m';

String fmtAge(int? ms) {
  if (ms == null) return '—';
  final s = ms ~/ 1000;
  if (s < 60) return '${s}s';
  if (s < 3600) return '${s ~/ 60}m ${s % 60}s';
  return '${s ~/ 3600}h ${(s % 3600) ~/ 60}m';
}

const _compass = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
const _compassWords = ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'];

int _octant(double deg) => (((deg % 360) + 360) % 360 + 22.5) ~/ 45 % 8;
String compass8(double deg) => _compass[_octant(deg)];
String compassWord(double deg) => _compassWords[_octant(deg)];

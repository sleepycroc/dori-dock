// allow: SIZE_OK — centralized Apple semantic colors, typography, spacing, radii, and shared Mac-style chrome
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../chat_models.dart';

/// Spacing, sizing, and corner radii matching the macOS dori-dock design.
abstract final class DockMetrics {
  static const double minTouchTarget = 44;

  static const double statusDotSize = 8;
  static const double unseenDotSize = 7;
  static const double avatarSizeSmall = 24;
  static const double avatarSizeMessage = 26;
  static const double avatarSizeEmptyState = 48;

  static const double ownerBubbleRadius = 16;
  static const double doriBubbleRadius = 16;
  static const double slackRequesterBubbleRadius = 14;
  static const double laneCardRadius = 12;
  static const double composerRadius = 18;
  static const double groupedSectionRadius = 12;
  static const double searchFieldRadius = 10;
  static const double tokenRadius = 8;
  static const double badgeRadius = 999;

  static const EdgeInsets bubbleInset = EdgeInsets.symmetric(
    horizontal: 12,
    vertical: 8,
  );
  static const EdgeInsets laneCardPadding = EdgeInsets.all(10);
  static const EdgeInsets badgePadding = EdgeInsets.symmetric(
    horizontal: 6,
    vertical: 2,
  );
  static const EdgeInsets statusBadgePadding = EdgeInsets.symmetric(
    horizontal: 8,
    vertical: 3,
  );
  static const EdgeInsets composerFieldPadding = EdgeInsets.fromLTRB(
    6,
    4,
    6,
    4,
  );
  static const EdgeInsets composerOuterPadding = EdgeInsets.fromLTRB(
    12,
    8,
    12,
    10,
  );

  static const int composerMinLines = 1;
  static const int composerMaxLines = 6;

  static const double focusedBorderOpacity = 0.6;
  static const double unfocusedBorderOpacity = 0.25;
}

/// Semantic system colors mapped from iOS/macOS light and dark palettes.
@immutable
class DockColors extends ThemeExtension<DockColors> {
  const DockColors({
    required this.brightness,
    required this.label,
    required this.secondaryLabel,
    required this.tertiaryLabel,
    required this.quaternaryLabel,
    required this.background,
    required this.secondaryBackground,
    required this.tertiaryBackground,
    required this.groupedBackground,
    required this.secondaryGroupedBackground,
    required this.fill,
    required this.secondaryFill,
    required this.tertiaryFill,
    required this.separator,
    required this.opaqueSeparator,
    required this.accent,
    required this.onAccent,
    required this.working,
    required this.waiting,
    required this.done,
    required this.customStatus,
    required this.slack,
    required this.ownerMention,
    required this.error,
  });

  final Brightness brightness;
  final Color label;
  final Color secondaryLabel;
  final Color tertiaryLabel;
  final Color quaternaryLabel;
  final Color background;
  final Color secondaryBackground;
  final Color tertiaryBackground;
  final Color groupedBackground;
  final Color secondaryGroupedBackground;
  final Color fill;
  final Color secondaryFill;
  final Color tertiaryFill;
  final Color separator;
  final Color opaqueSeparator;
  final Color accent;
  final Color onAccent;
  final Color working;
  final Color waiting;
  final Color done;
  final Color customStatus;
  final Color slack;
  final Color ownerMention;
  final Color error;

  static const DockColors light = DockColors(
    brightness: Brightness.light,
    label: Color(0xFF000000),
    secondaryLabel: Color(0x993C3C43),
    tertiaryLabel: Color(0x4C3C3C43),
    quaternaryLabel: Color(0x2D3C3C43),
    background: Color(0xFFFFFFFF),
    secondaryBackground: Color(0xFFF2F2F7),
    tertiaryBackground: Color(0xFFFFFFFF),
    groupedBackground: Color(0xFFF2F2F7),
    secondaryGroupedBackground: Color(0xFFFFFFFF),
    fill: Color(0x33787880),
    secondaryFill: Color(0x28787880),
    tertiaryFill: Color(0x1E767680),
    separator: Color(0x493C3C43),
    opaqueSeparator: Color(0xFFC6C6C8),
    accent: Color(0xFF007AFF),
    onAccent: Color(0xFFFFFFFF),
    working: Color(0xFF007AFF),
    waiting: Color(0xFFFF9500),
    done: Color(0xFF34C759),
    customStatus: Color(0xFFAF52DE),
    slack: Color(0xFF5856D6),
    ownerMention: Color(0xFF30B0C7),
    error: Color(0xFFFF3B30),
  );

  static const DockColors dark = DockColors(
    brightness: Brightness.dark,
    label: Color(0xFFFFFFFF),
    secondaryLabel: Color(0x99EBEBF5),
    tertiaryLabel: Color(0x4CEBEBF5),
    quaternaryLabel: Color(0x28EBEBF5),
    background: Color(0xFF000000),
    secondaryBackground: Color(0xFF1C1C1E),
    tertiaryBackground: Color(0xFF2C2C2E),
    groupedBackground: Color(0xFF000000),
    secondaryGroupedBackground: Color(0xFF1C1C1E),
    fill: Color(0x5B787880),
    secondaryFill: Color(0x51787880),
    tertiaryFill: Color(0x3D767680),
    separator: Color(0x99545458),
    opaqueSeparator: Color(0xFF38383A),
    accent: Color(0xFF0A84FF),
    onAccent: Color(0xFFFFFFFF),
    working: Color(0xFF0A84FF),
    waiting: Color(0xFFFF9F0A),
    done: Color(0xFF30D158),
    customStatus: Color(0xFFBF5AF2),
    slack: Color(0xFF5E5CE6),
    ownerMention: Color(0xFF64D2FF),
    error: Color(0xFFFF453A),
  );

  Color statusTint(ChatThreadStatus status, {bool isCustom = false}) {
    if (isCustom) return customStatus;
    return switch (status) {
      ChatThreadStatus.working => working,
      ChatThreadStatus.waiting => waiting,
      ChatThreadStatus.done => done,
    };
  }

  /// The tint for a custom status's wire color. The bridge sends `purple`;
  /// other system color names and `#RRGGBB` are honored, and anything else
  /// falls back to purple like the Mac.
  Color customStatusTint(String? wireColor) {
    final raw = wireColor?.trim().toLowerCase() ?? '';
    final hex = RegExp(r'^#([0-9a-f]{6})$').firstMatch(raw)?.group(1);
    if (hex != null) return Color(0xFF000000 | int.parse(hex, radix: 16));
    return switch (raw) {
      'blue' => working,
      'orange' => waiting,
      'green' => done,
      'red' => error,
      'indigo' => slack,
      'teal' => ownerMention,
      _ => customStatus,
    };
  }

  Color get composerFocusedBorder =>
      accent.withValues(alpha: DockMetrics.focusedBorderOpacity);

  Color get composerUnfocusedBorder =>
      secondaryLabel.withValues(alpha: DockMetrics.unfocusedBorderOpacity);

  @override
  DockColors copyWith({
    Brightness? brightness,
    Color? label,
    Color? secondaryLabel,
    Color? tertiaryLabel,
    Color? quaternaryLabel,
    Color? background,
    Color? secondaryBackground,
    Color? tertiaryBackground,
    Color? groupedBackground,
    Color? secondaryGroupedBackground,
    Color? fill,
    Color? secondaryFill,
    Color? tertiaryFill,
    Color? separator,
    Color? opaqueSeparator,
    Color? accent,
    Color? onAccent,
    Color? working,
    Color? waiting,
    Color? done,
    Color? customStatus,
    Color? slack,
    Color? ownerMention,
    Color? error,
  }) {
    return DockColors(
      brightness: brightness ?? this.brightness,
      label: label ?? this.label,
      secondaryLabel: secondaryLabel ?? this.secondaryLabel,
      tertiaryLabel: tertiaryLabel ?? this.tertiaryLabel,
      quaternaryLabel: quaternaryLabel ?? this.quaternaryLabel,
      background: background ?? this.background,
      secondaryBackground: secondaryBackground ?? this.secondaryBackground,
      tertiaryBackground: tertiaryBackground ?? this.tertiaryBackground,
      groupedBackground: groupedBackground ?? this.groupedBackground,
      secondaryGroupedBackground:
          secondaryGroupedBackground ?? this.secondaryGroupedBackground,
      fill: fill ?? this.fill,
      secondaryFill: secondaryFill ?? this.secondaryFill,
      tertiaryFill: tertiaryFill ?? this.tertiaryFill,
      separator: separator ?? this.separator,
      opaqueSeparator: opaqueSeparator ?? this.opaqueSeparator,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      working: working ?? this.working,
      waiting: waiting ?? this.waiting,
      done: done ?? this.done,
      customStatus: customStatus ?? this.customStatus,
      slack: slack ?? this.slack,
      ownerMention: ownerMention ?? this.ownerMention,
      error: error ?? this.error,
    );
  }

  @override
  DockColors lerp(ThemeExtension<DockColors>? other, double t) {
    if (other is! DockColors) return this;
    return DockColors(
      brightness: t < 0.5 ? brightness : other.brightness,
      label: Color.lerp(label, other.label, t)!,
      secondaryLabel: Color.lerp(secondaryLabel, other.secondaryLabel, t)!,
      tertiaryLabel: Color.lerp(tertiaryLabel, other.tertiaryLabel, t)!,
      quaternaryLabel: Color.lerp(quaternaryLabel, other.quaternaryLabel, t)!,
      background: Color.lerp(background, other.background, t)!,
      secondaryBackground: Color.lerp(
        secondaryBackground,
        other.secondaryBackground,
        t,
      )!,
      tertiaryBackground: Color.lerp(
        tertiaryBackground,
        other.tertiaryBackground,
        t,
      )!,
      groupedBackground: Color.lerp(
        groupedBackground,
        other.groupedBackground,
        t,
      )!,
      secondaryGroupedBackground: Color.lerp(
        secondaryGroupedBackground,
        other.secondaryGroupedBackground,
        t,
      )!,
      fill: Color.lerp(fill, other.fill, t)!,
      secondaryFill: Color.lerp(secondaryFill, other.secondaryFill, t)!,
      tertiaryFill: Color.lerp(tertiaryFill, other.tertiaryFill, t)!,
      separator: Color.lerp(separator, other.separator, t)!,
      opaqueSeparator: Color.lerp(opaqueSeparator, other.opaqueSeparator, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      working: Color.lerp(working, other.working, t)!,
      waiting: Color.lerp(waiting, other.waiting, t)!,
      done: Color.lerp(done, other.done, t)!,
      customStatus: Color.lerp(customStatus, other.customStatus, t)!,
      slack: Color.lerp(slack, other.slack, t)!,
      ownerMention: Color.lerp(ownerMention, other.ownerMention, t)!,
      error: Color.lerp(error, other.error, t)!,
    );
  }
}

/// Typography roles matching macOS dori-dock (title3, headline, body, callout, subheadline, caption, caption2).
@immutable
class DockTypography extends ThemeExtension<DockTypography> {
  const DockTypography({
    required this.title3,
    required this.headline,
    required this.body,
    required this.callout,
    required this.subheadline,
    required this.caption,
    required this.caption2,
  });

  final TextStyle title3;
  final TextStyle headline;
  final TextStyle body;
  final TextStyle callout;
  final TextStyle subheadline;
  final TextStyle caption;
  final TextStyle caption2;

  factory DockTypography.forColors(DockColors colors) {
    return DockTypography(
      title3: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        height: 1.25,
        letterSpacing: -0.2,
        color: colors.label,
      ),
      headline: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        height: 1.29,
        letterSpacing: -0.2,
        color: colors.label,
      ),
      body: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w400,
        height: 1.38,
        color: colors.label,
      ),
      callout: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.36,
        color: colors.label,
      ),
      subheadline: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.35,
        color: colors.label,
      ),
      caption: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.33,
        color: colors.secondaryLabel,
      ),
      caption2: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w400,
        height: 1.27,
        color: colors.tertiaryLabel,
      ),
    );
  }

  @override
  DockTypography copyWith({
    TextStyle? title3,
    TextStyle? headline,
    TextStyle? body,
    TextStyle? callout,
    TextStyle? subheadline,
    TextStyle? caption,
    TextStyle? caption2,
  }) {
    return DockTypography(
      title3: title3 ?? this.title3,
      headline: headline ?? this.headline,
      body: body ?? this.body,
      callout: callout ?? this.callout,
      subheadline: subheadline ?? this.subheadline,
      caption: caption ?? this.caption,
      caption2: caption2 ?? this.caption2,
    );
  }

  @override
  DockTypography lerp(ThemeExtension<DockTypography>? other, double t) {
    if (other is! DockTypography) return this;
    return DockTypography(
      title3: TextStyle.lerp(title3, other.title3, t)!,
      headline: TextStyle.lerp(headline, other.headline, t)!,
      body: TextStyle.lerp(body, other.body, t)!,
      callout: TextStyle.lerp(callout, other.callout, t)!,
      subheadline: TextStyle.lerp(subheadline, other.subheadline, t)!,
      caption: TextStyle.lerp(caption, other.caption, t)!,
      caption2: TextStyle.lerp(caption2, other.caption2, t)!,
    );
  }
}

/// Builds the light and dark [ThemeData] for the phone app.
abstract final class DockTheme {
  static ThemeData light() => fromBrightness(Brightness.light);
  static ThemeData dark() => fromBrightness(Brightness.dark);

  static ThemeData fromBrightness(Brightness brightness) {
    final colors = brightness == Brightness.dark
        ? DockColors.dark
        : DockColors.light;
    final type = DockTypography.forColors(colors);

    final scheme = ColorScheme(
      brightness: brightness,
      primary: colors.accent,
      onPrimary: colors.onAccent,
      primaryContainer: colors.accent.withValues(alpha: 0.14),
      onPrimaryContainer: colors.accent,
      secondary: colors.secondaryLabel,
      onSecondary: colors.background,
      secondaryContainer: colors.secondaryFill,
      onSecondaryContainer: colors.label,
      tertiary: colors.slack,
      onTertiary: colors.onAccent,
      tertiaryContainer: colors.slack.withValues(alpha: 0.14),
      onTertiaryContainer: colors.slack,
      error: colors.error,
      onError: colors.onAccent,
      errorContainer: colors.error.withValues(alpha: 0.12),
      onErrorContainer: colors.error,
      surface: colors.background,
      onSurface: colors.label,
      surfaceContainerLowest: colors.background,
      surfaceContainerLow: colors.secondaryBackground,
      surfaceContainer: colors.secondaryBackground,
      surfaceContainerHigh: colors.secondaryBackground,
      surfaceContainerHighest: colors.tertiaryFill,
      onSurfaceVariant: colors.secondaryLabel,
      outline: colors.separator,
      outlineVariant: colors.separator,
      shadow: const Color(0x00000000),
      scrim: const Color(0x66000000),
      inverseSurface: colors.label,
      onInverseSurface: colors.background,
      inversePrimary: colors.accent,
    );

    final textTheme = TextTheme(
      titleLarge: type.title3,
      titleMedium: type.headline,
      titleSmall: type.body.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: type.body,
      bodyMedium: type.body,
      bodySmall: type.caption,
      labelLarge: type.callout.copyWith(fontWeight: FontWeight.w600),
      labelMedium: type.caption.copyWith(
        color: colors.label,
        fontWeight: FontWeight.w500,
      ),
      labelSmall: type.caption2,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.background,
      canvasColor: colors.background,
      dividerColor: colors.separator,
      splashFactory: NoSplash.splashFactory,
      textTheme: textTheme,
      extensions: <ThemeExtension<dynamic>>[colors, type],
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: colors.background,
        foregroundColor: colors.label,
        surfaceTintColor: const Color(0x00000000),
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: type.headline,
        iconTheme: IconThemeData(color: colors.accent, size: 22),
        actionsIconTheme: IconThemeData(color: colors.accent, size: 22),
      ),
      dividerTheme: DividerThemeData(
        color: colors.separator,
        thickness: 0.5,
        space: 1,
      ),
      cardTheme: CardThemeData(
        color: colors.secondaryGroupedBackground,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: const Color(0x00000000),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DockMetrics.groupedSectionRadius),
          side: BorderSide(color: colors.separator, width: 0.5),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: colors.secondaryLabel,
        textColor: colors.label,
        subtitleTextStyle: type.caption,
        titleTextStyle: type.body,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        minVerticalPadding: 10,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          return colors.onAccent;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.done;
          }
          return colors.fill;
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Color(0x00000000)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.accent;
          }
          return colors.secondaryLabel;
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.tertiaryFill,
        hintStyle: type.body.copyWith(color: colors.tertiaryLabel),
        labelStyle: type.callout.copyWith(color: colors.secondaryLabel),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 11,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DockMetrics.searchFieldRadius),
          borderSide: BorderSide(color: colors.separator, width: 0.5),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DockMetrics.searchFieldRadius),
          borderSide: BorderSide(color: colors.separator, width: 0.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DockMetrics.searchFieldRadius),
          borderSide: BorderSide(
            color: colors.composerFocusedBorder,
            width: 1,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.accent,
          foregroundColor: colors.onAccent,
          disabledBackgroundColor: colors.tertiaryFill,
          disabledForegroundColor: colors.tertiaryLabel,
          elevation: 0,
          minimumSize: const Size(
            DockMetrics.minTouchTarget,
            DockMetrics.minTouchTarget,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: type.body.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.accent,
          side: BorderSide(color: colors.separator),
          minimumSize: const Size(
            DockMetrics.minTouchTarget,
            DockMetrics.minTouchTarget,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: type.body.copyWith(fontWeight: FontWeight.w500),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colors.accent,
          minimumSize: const Size(
            DockMetrics.minTouchTarget,
            DockMetrics.minTouchTarget,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: type.callout.copyWith(fontWeight: FontWeight.w500),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colors.accent,
        foregroundColor: colors.onAccent,
        elevation: 1,
        highlightElevation: 2,
        shape: const StadiumBorder(),
        extendedTextStyle: type.callout.copyWith(fontWeight: FontWeight.w600),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.secondaryGroupedBackground,
        surfaceTintColor: const Color(0x00000000),
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: colors.separator, width: 0.5),
        ),
        textStyle: type.body,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.secondaryGroupedBackground,
        surfaceTintColor: const Color(0x00000000),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.separator, width: 0.5),
        ),
        titleTextStyle: type.headline,
        contentTextStyle: type.callout.copyWith(color: colors.secondaryLabel),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.secondaryGroupedBackground,
        surfaceTintColor: const Color(0x00000000),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.tertiaryBackground == colors.background
            ? const Color(0xFF1C1C1E)
            : colors.tertiaryBackground,
        contentTextStyle: type.callout.copyWith(
          color: const Color(0xFFFFFFFF),
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colors.tertiaryFill,
        deleteIconColor: colors.secondaryLabel,
        labelStyle: type.caption.copyWith(
          color: colors.label,
          fontWeight: FontWeight.w500,
        ),
        side: BorderSide(color: colors.separator, width: 0.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(DockMetrics.tokenRadius),
        ),
      ),
    );
  }
}

extension DockThemeContext on BuildContext {
  DockColors get dockColors =>
      Theme.of(this).extension<DockColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? DockColors.dark
          : DockColors.light);

  DockTypography get dockTypography =>
      Theme.of(this).extension<DockTypography>() ??
      DockTypography.forColors(dockColors);
}

/// Circular gradient avatar matching macOS `DoriAvatar` in `DockStyle.swift`.
class DoriAvatar extends StatelessWidget {
  const DoriAvatar({
    super.key,
    required this.name,
    this.size = DockMetrics.avatarSizeMessage,
  });

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final trimmed = name.trim();
    final initial = trimmed.isEmpty ? 'D' : trimmed.substring(0, 1).toUpperCase();

    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colors.accent,
              colors.accent.withValues(alpha: 0.65),
            ],
          ),
        ),
        child: Text(
          initial,
          style: TextStyle(
            fontSize: size * 0.46,
            fontWeight: FontWeight.w600,
            color: colors.onAccent,
            height: 1,
          ),
        ),
      ),
    );
  }
}

/// Rounded square indigo avatar matching macOS `SlackRequesterAvatar` in `DockStyle.swift`.
class SlackRequesterAvatar extends StatelessWidget {
  const SlackRequesterAvatar({
    super.key,
    required this.name,
    this.size = DockMetrics.avatarSizeMessage,
  });

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final trimmed = name.trim();
    final initial = trimmed.isEmpty ? 'S' : trimmed.substring(0, 1).toUpperCase();
    final radius = BorderRadius.circular(size * 0.27);

    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.slack.withValues(alpha: 0.14),
          borderRadius: radius,
          border: Border.all(color: colors.slack.withValues(alpha: 0.28)),
        ),
        child: Text(
          initial,
          style: TextStyle(
            fontSize: size * 0.44,
            fontWeight: FontWeight.w600,
            color: colors.slack,
            height: 1,
          ),
        ),
      ),
    );
  }
}

/// Capsule badge matching macOS `SlackBadge` and `SlackOwnerMentionBadge`.
class DockCapsuleBadge extends StatelessWidget {
  const DockCapsuleBadge({
    super.key,
    required this.label,
    required this.tint,
    this.icon,
  });

  final String label;
  final Color tint;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final type = context.dockTypography;
    return Container(
      padding: DockMetrics.badgePadding,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(DockMetrics.badgeRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: tint),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: type.caption2.copyWith(
              color: tint,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Inset grouped section card matching macOS Settings `Form` (`.formStyle(.grouped)`).
class DockGroupedSection extends StatelessWidget {
  const DockGroupedSection({
    super.key,
    this.header,
    this.headerKey,
    this.footer,
    required this.children,
  });

  final String? header;
  final Key? headerKey;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final type = context.dockTypography;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (header != null)
          Padding(
            key: headerKey,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Text(
              header!,
              style: type.caption.copyWith(
                color: colors.secondaryLabel,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        Material(
          color: colors.secondaryGroupedBackground,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
              DockMetrics.groupedSectionRadius,
            ),
            side: BorderSide(color: colors.separator, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 14,
                    color: colors.separator,
                  ),
                children[i],
              ],
            ],
          ),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Text(
              footer!,
              style: type.caption.copyWith(color: colors.secondaryLabel),
            ),
          ),
      ],
    );
  }
}

/// Returns the SF Symbol equivalent icon for [ChatThreadStatus].
IconData dockStatusIcon(ChatThreadStatus status, {bool isCustom = false}) {
  if (isCustom) return CupertinoIcons.tag_fill;
  return switch (status) {
    ChatThreadStatus.working => CupertinoIcons.arrow_2_circlepath,
    ChatThreadStatus.waiting => CupertinoIcons.bubble_left,
    ChatThreadStatus.done => CupertinoIcons.checkmark_circle,
  };
}

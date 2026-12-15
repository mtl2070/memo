import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoThemeData;
import 'package:flutter/material.dart';

import '../widgets/memo_app_bar.dart';

class AppTheme {
  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final background = dark ? const Color(0xFF0D0D10) : const Color(0xFFF5F5F8);
    final surface = dark ? const Color(0xFF1C1C21) : Colors.white;
    final field = dark ? const Color(0xFF2B2B33) : const Color(0xFFF0F0F5);
    final ink = dark ? const Color(0xFFF5F5F8) : const Color(0xFF19191F);
    final muted = dark ? const Color(0xFFAEAEB9) : const Color(0xFF686873);
    final accent = dark ? const Color(0xFFB1ACFF) : const Color(0xFF5B55BF);
    final tint = dark ? const Color(0xFF343056) : const Color(0xFFECEBFF);
    final line = dark ? const Color(0xFF38383F) : const Color(0xFFE6E6EC);
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          primary: accent,
          onPrimary: dark ? const Color(0xFF201D44) : Colors.white,
          primaryContainer: tint,
          onPrimaryContainer: accent,
          secondary: accent,
          secondaryContainer: tint,
          onSecondaryContainer: accent,
          tertiary: dark ? const Color(0xFF75D6C7) : const Color(0xFF107F74),
          surface: surface,
          onSurface: ink,
          onSurfaceVariant: muted,
          surfaceContainerLowest: surface,
          surfaceContainerLow: surface,
          surfaceContainer: field,
          surfaceContainerHigh: dark
              ? const Color(0xFF303038)
              : const Color(0xFFF1F1F6),
          surfaceContainerHighest: dark
              ? const Color(0xFF393940)
              : const Color(0xFFE6E6ED),
          outlineVariant: line,
          outline: dark ? const Color(0xFF93939F) : const Color(0xFF80808D),
          error: dark ? const Color(0xFFFF938D) : const Color(0xFFBD382E),
        );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    final text = base.textTheme.apply(bodyColor: ink, displayColor: ink);
    final typography = text.copyWith(
      titleLarge: text.titleLarge?.copyWith(
        fontSize: 21,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: text.titleMedium?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
      ),
      titleSmall: text.titleSmall?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
      ),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: 16, letterSpacing: 0),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 14, letterSpacing: 0),
      bodySmall: text.bodySmall?.copyWith(
        fontSize: 13,
        color: muted,
        letterSpacing: 0,
      ),
      labelLarge: text.labelLarge?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
      ),
    );
    const cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(18)),
    );
    const fieldShape = BorderRadius.all(Radius.circular(13));
    const fieldBorder = OutlineInputBorder(
      borderRadius: fieldShape,
      borderSide: BorderSide.none,
    );
    return base.copyWith(
      scaffoldBackgroundColor: background,
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) => const Icon(CupertinoIcons.chevron_back),
        closeButtonIconBuilder: (_) => const Icon(CupertinoIcons.xmark),
      ),
      textTheme: typography,
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: accent,
      ),
      splashFactory: NoSplash.splashFactory,
      dividerTheme: DividerThemeData(color: line, thickness: .6, space: 1),
      appBarTheme: AppBarTheme(
        centerTitle: true,
        toolbarHeight: MemoAppBar.toolbarHeight,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: background,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: typography.titleMedium?.copyWith(fontSize: 18),
        iconTheme: IconThemeData(
          color: accent,
          size: MemoAppBar.actionIconSize,
        ),
        actionsIconTheme: IconThemeData(
          color: accent,
          size: MemoAppBar.actionIconSize,
        ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: cardShape,
        margin: const EdgeInsets.symmetric(vertical: 5),
      ),
      listTileTheme: ListTileThemeData(
        titleTextStyle: typography.bodyLarge,
        subtitleTextStyle: typography.bodySmall,
        iconColor: muted,
        horizontalTitleGap: 12,
        minLeadingWidth: 22,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: const CircleBorder(),
        side: BorderSide(width: 1.5, color: scheme.outline),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: accent, width: 1.2),
        ),
        errorBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: scheme.error),
        ),
        filled: true,
        fillColor: field,
        hintStyle: typography.bodyLarge?.copyWith(color: muted),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 15,
          vertical: 14,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        modalElevation: 0,
        constraints: const BoxConstraints(maxWidth: 580),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        clipBehavior: Clip.antiAlias,
        dragHandleColor: scheme.outlineVariant,
        dragHandleSize: const Size(38, 5),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(24)),
        ),
        titleTextStyle: typography.titleLarge,
        contentTextStyle: typography.bodyMedium,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: cardShape,
        elevation: 4,
        shadowColor: Colors.black26,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: const StadiumBorder(),
          minimumSize: const Size(64, 44),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(borderRadius: fieldShape),
        elevation: 2,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: typography.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
      ),
    );
  }
}

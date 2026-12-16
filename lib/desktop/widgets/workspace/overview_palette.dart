import 'package:flutter/material.dart';

import '../../../shared/theme/theme.dart';

/// 概览页暖纸配色。
///
/// 浅色模式对齐 2026-12-16 的「暖纸与赭石」方案；深色模式继续复用全局语义色，
/// 避免在深色主题里硬套米白背景。
class OverviewPalette {
  const OverviewPalette({
    required this.isDark,
    required this.page,
    required this.card,
    required this.ink,
    required this.inkSecondary,
    required this.muted,
    required this.line,
    required this.iconBackground,
    required this.primary,
    required this.primaryStrong,
    required this.primarySoft,
    required this.primaryLine,
    required this.heroStart,
    required this.heroEnd,
    required this.heroInk,
    required this.heroMuted,
    required this.heroLine,
    required this.accent,
    required this.accentStrong,
    required this.accentSoft,
    required this.accentLine,
    required this.amber,
    required this.amberSoft,
    required this.amberLine,
    required this.success,
    required this.successSoft,
    required this.successLine,
  });

  factory OverviewPalette.of(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    if (colors.isDark) {
      return OverviewPalette(
        isDark: true,
        page: colors.canvas,
        card: colors.surfaceContainerHigh,
        ink: colors.textPrimary,
        inkSecondary: colors.textSecondary,
        muted: colors.textMuted,
        line: colors.borderSubtle,
        iconBackground: colors.surfaceContainer,
        primary: const Color(0xFFD39A72),
        primaryStrong: const Color(0xFFE2B08B),
        primarySoft: colors.warningBg,
        primaryLine: const Color(0xFFD39A72).withValues(alpha: 0.35),
        heroStart: colors.surfaceContainerHigh,
        heroEnd: colors.surfaceContainer,
        heroInk: colors.textPrimary,
        heroMuted: colors.textSecondary,
        heroLine: colors.borderSubtle,
        accent: colors.accentAmber,
        accentStrong: colors.accentAmber,
        accentSoft: colors.additionBg,
        accentLine: colors.accentAmber.withValues(alpha: 0.35),
        amber: colors.warningText,
        amberSoft: colors.warningBg,
        amberLine: colors.warningText.withValues(alpha: 0.35),
        success: colors.success,
        successSoft: colors.additionBg,
        successLine: colors.success.withValues(alpha: 0.35),
      );
    }

    return const OverviewPalette(
      isDark: false,
      page: Color(0xFFF4F2EE),
      card: Color(0xFFFFFFFF),
      ink: Color(0xFF211D19),
      inkSecondary: Color(0xFF57504A),
      muted: Color(0xFF8A8178),
      line: Color(0xFFE7E3DC),
      iconBackground: Color(0xFFF1EFEA),
      primary: Color(0xFF8A5A44),
      primaryStrong: Color(0xFF744936),
      primarySoft: Color(0xFFF4ECE5),
      primaryLine: Color(0xFFE4D2C4),
      heroStart: Color(0xFFFFF8EE),
      heroEnd: Color(0xFFF3E3CF),
      heroInk: Color(0xFF2B211B),
      heroMuted: Color(0xFF806B58),
      heroLine: Color(0xFFEAD8C2),
      accent: Color(0xFF0F766E),
      accentStrong: Color(0xFF115E59),
      accentSoft: Color(0xFFECFDF5),
      accentLine: Color(0xFF99F6E4),
      amber: Color(0xFFB45309),
      amberSoft: Color(0xFFFFF8EB),
      amberLine: Color(0xFFFDE68A),
      success: Color(0xFF15803D),
      successSoft: Color(0xFFF0FDF4),
      successLine: Color(0xFFBBF7D0),
    );
  }

  final bool isDark;
  final Color page;
  final Color card;
  final Color ink;
  final Color inkSecondary;
  final Color muted;
  final Color line;
  final Color iconBackground;
  final Color primary;
  final Color primaryStrong;
  final Color primarySoft;
  final Color primaryLine;
  final Color heroStart;
  final Color heroEnd;
  final Color heroInk;
  final Color heroMuted;
  final Color heroLine;
  final Color accent;
  final Color accentStrong;
  final Color accentSoft;
  final Color accentLine;
  final Color amber;
  final Color amberSoft;
  final Color amberLine;
  final Color success;
  final Color successSoft;
  final Color successLine;

  TextStyle serifTitle(TextStyle base) {
    return base.copyWith(
      fontFamily: 'Georgia',
      fontFamilyFallback: const ['Noto Serif SC', 'Songti SC', 'STSong', 'SimSun'],
    );
  }
}

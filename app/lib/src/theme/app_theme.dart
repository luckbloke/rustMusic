import 'package:material_ui/material_ui.dart';

/// 声澜音乐 · 视觉基调
///
/// 深空蓝紫底 + 极光紫/青/粉三色点缀，配合大量半透明玻璃卡片。
class AppColors {
  const AppColors._();

  static const Color bg = Color(0xFF07080F);
  static const Color bgAlt = Color(0xFF0D1020);
  static const Color surface = Color(0xFF121529);
  static const Color violet = Color(0xFF8B7CFF);
  static const Color violetDeep = Color(0xFF5B4BDB);
  static const Color cyan = Color(0xFF5FE3FF);
  static const Color pink = Color(0xFFFF7AD9);
  static const Color amber = Color(0xFFFFC46B);
  static const Color mint = Color(0xFF6BE8B6);
  static const Color danger = Color(0xFFFF6E8A);
  static const Color text = Color(0xFFF3F4FB);
  static const Color muted = Color(0xFF9AA0B8);
  static const Color faint = Color(0xFF666C85);
  static const Color card = Color(0x12FFFFFF);
  static const Color cardStrong = Color(0x1CFFFFFF);
  static const Color border = Color(0x1FFFFFFF);
}

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.violet,
    brightness: Brightness.dark,
  ).copyWith(
    primary: AppColors.violet,
    onPrimary: const Color(0xFF120E2B),
    secondary: AppColors.cyan,
    onSecondary: const Color(0xFF04222A),
    tertiary: AppColors.pink,
    surface: AppColors.surface,
    onSurface: AppColors.text,
    error: AppColors.danger,
  );
  final base = ThemeData(
    brightness: Brightness.dark,
    colorScheme: scheme,
    useMaterial3: true,
  );
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.bg,
    canvasColor: AppColors.bg,
    splashFactory: InkSparkle.splashFactory,
    textTheme: base.textTheme.apply(
      bodyColor: AppColors.text,
      displayColor: AppColors.text,
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Color(0xFF1B1F38),
      contentTextStyle: TextStyle(color: AppColors.text),
    ),
  );
}

const List<List<Color>> _coverPalettes = <List<Color>>[
  <Color>[Color(0xFF8B7CFF), Color(0xFF4AC8FF)],
  <Color>[Color(0xFFFF7AD9), Color(0xFF7B5BFF)],
  <Color>[Color(0xFF5FE3FF), Color(0xFF2F6BFF)],
  <Color>[Color(0xFFFFC46B), Color(0xFFFF7AD9)],
  <Color>[Color(0xFF6BE8B6), Color(0xFF3A8CFF)],
  <Color>[Color(0xFFFF8A6B), Color(0xFFB05BFF)],
];

List<Color> coverGradient(String seed) {
  if (seed.isEmpty) return _coverPalettes.first;
  var hash = 0;
  for (final unit in seed.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return _coverPalettes[hash % _coverPalettes.length];
}

String formatClock(double seconds) {
  if (seconds.isNaN || seconds.isInfinite || seconds < 0) seconds = 0;
  final total = seconds.round();
  final m = total ~/ 60;
  final s = total % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

String formatSize(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

String styleIcon(String style) {
  if (style.contains('民谣')) return '🎸';
  if (style.contains('电子')) return '🎛️';
  if (style.contains('摇滚')) return '🥁';
  if (style.contains('爵士') || style.toLowerCase().contains('r&b')) return '🎷';
  if (style.contains('国风') || style.contains('古风')) return '🏮';
  return '🎹';
}

BoxDecoration glassDecoration({
  double radius = 24,
  Color color = AppColors.card,
  Color borderColor = AppColors.border,
  List<BoxShadow>? shadows,
}) {
  return BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: borderColor),
    boxShadow: shadows,
  );
}

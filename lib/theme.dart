import 'package:material_ui/material_ui.dart';

const accent = Color(0xFFD6248A);

/// [accent] lightened, to stay readable as small text.
const accentText = Color(0xFFEE5FAE);
const background = Color(0xFF151518);
const surface = Color(0xFF221F25);
const outline = Color(0xFF3E3943);
const muted = Color(0xFF9C97A2);

// What a status says: here, on its way, wanted.
const good = Color(0xFF45C486);
const busy = Color(0xFF5AA9FF);
const wanted = Color(0xFFF0A63A);

ThemeData buildTheme() {
  final colors =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
      ).copyWith(
        primary: accent,
        onPrimary: Colors.white,
        surface: background,
        onSurface: Colors.white,
        onSurfaceVariant: muted,
        surfaceContainerHighest: surface,
        outline: outline,
      );
  OutlineInputBorder border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(18),
    borderSide: BorderSide(color: color, width: 1.5),
  );
  return ThemeData(
    colorScheme: colors,
    fontFamily: 'SplineSans',
    scaffoldBackgroundColor: background,
    appBarTheme: const AppBarTheme(
      backgroundColor: background,
      surfaceTintColor: Colors.transparent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: background,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      enabledBorder: border(outline),
      focusedBorder: border(accent),
      border: border(outline),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 50),
        textStyle: const TextStyle(
          fontFamily: 'SplineSans',
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: surface,
      contentTextStyle: TextStyle(
        fontFamily: 'SplineSans',
        color: Colors.white,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
    ),
  );
}

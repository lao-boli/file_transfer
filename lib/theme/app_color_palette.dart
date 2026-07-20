import 'package:flutter/material.dart';

const Color appThemeSeedColor = Color(0xFF006BE6);

final AppColorPalette appColorPalette =
    AppColorPalette.fromSeed(appThemeSeedColor);

class AppColorPalette {
  AppColorPalette._(this._colors);

  factory AppColorPalette.fromSeed(Color seed) {
    final value = seed.toARGB32();
    final components = <int>[
      (value >> 16) & 0xff,
      (value >> 8) & 0xff,
      value & 0xff,
    ];
    return AppColorPalette._(<int, Color>{
      50: _tint(components, .95),
      100: _tint(components, .9),
      200: _tint(components, .75),
      300: _tint(components, .6),
      400: _tint(components, .3),
      500: _color(components),
      600: _shade(components, .9),
      700: _shade(components, .6),
      800: _shade(components, .45),
      900: _shade(components, .3),
      950: _shade(components, .2),
    });
  }

  final Map<int, Color> _colors;

  Color operator [](int step) => _colors[step]!;

  static Color _tint(List<int> components, double intensity) {
    return _color(
      components
          .map((component) =>
              (component + (255 - component) * intensity).round())
          .toList(),
    );
  }

  static Color _shade(List<int> components, double intensity) {
    return _color(
      components.map((component) => (component * intensity).round()).toList(),
    );
  }

  static Color _color(List<int> components) {
    return Color.fromARGB(255, components[0], components[1], components[2]);
  }
}

ThemeData buildAppTheme() {
  final palette = appColorPalette;
  const surfaceColor = Color(0xFFFFFFFF);
  final colorScheme = const ColorScheme.light().copyWith(
    primary: palette[500],
    onPrimary: surfaceColor,
    primaryContainer: palette[100],
    onPrimaryContainer: palette[900],
    secondary: palette[600],
    onSecondary: surfaceColor,
    secondaryContainer: palette[100],
    onSecondaryContainer: palette[900],
    tertiary: palette[700],
    onTertiary: surfaceColor,
    tertiaryContainer: palette[200],
    onTertiaryContainer: palette[950],
    surface: surfaceColor,
    onSurface: palette[950],
    onSurfaceVariant: palette[800],
    outline: palette[400],
    outlineVariant: palette[200],
    surfaceContainerLowest: surfaceColor,
    surfaceContainerLow: palette[50],
    surfaceContainer: palette[100],
    surfaceContainerHigh: palette[200],
    surfaceContainerHighest: palette[300],
  );
  return ThemeData(
    colorScheme: colorScheme,
    scaffoldBackgroundColor: palette[50],
    canvasColor: palette[50],
    useMaterial3: true,
    visualDensity: VisualDensity.compact,
    appBarTheme: AppBarTheme(
      toolbarHeight: 48,
      backgroundColor: palette[50],
      foregroundColor: palette[950],
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: palette[950],
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 60,
      backgroundColor: palette[50],
      indicatorColor: palette[100],
      surfaceTintColor: Colors.transparent,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        return TextStyle(
          color: states.contains(WidgetState.selected)
              ? palette[700]
              : palette[800],
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        return IconThemeData(
          color: states.contains(WidgetState.selected)
              ? palette[600]
              : palette[800],
          size: 21,
        );
      }),
    ),
    listTileTheme: const ListTileThemeData(
      dense: true,
      minVerticalPadding: 5,
      minLeadingWidth: 34,
    ),
    dividerTheme: DividerThemeData(color: palette[200]),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.disabled) ? null : palette[500];
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.disabled) ? null : surfaceColor;
        }),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.disabled)
              ? palette[400]
              : palette[600];
        }),
        overlayColor: WidgetStatePropertyAll(palette[100]),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected)
            ? surfaceColor
            : palette[400];
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected)
            ? palette[500]
            : palette[200];
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected)
            ? palette[500]
            : palette[300];
      }),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: palette[500],
      foregroundColor: surfaceColor,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(borderSide: BorderSide(color: palette[200])),
      enabledBorder:
          OutlineInputBorder(borderSide: BorderSide(color: palette[200])),
      focusedBorder: OutlineInputBorder(
        borderSide: BorderSide(color: palette[500], width: 1.5),
      ),
      filled: true,
      fillColor: surfaceColor,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: surfaceColor,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: surfaceColor,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: surfaceColor,
      surfaceTintColor: Colors.transparent,
    ),
  );
}

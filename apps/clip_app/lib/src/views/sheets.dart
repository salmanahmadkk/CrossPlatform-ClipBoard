import 'package:flutter/material.dart';

/// Whether people use this device with their fingers.
bool isPhone(BuildContext context) => switch (Theme.of(context).platform) {
  .android || .iOS => true,
  _ => false,
};

/// The look of the app: a paper form with coloured copies. What you write on
/// the white top sheet shows on the sheets below it. This device is the top
/// sheet, and every paired device is one of the copies.
@immutable
class SheetColors extends ThemeExtension<SheetColors> {
  const SheetColors({
    required this.desk,
    required this.top,
    required this.copies,
    required this.note,
    required this.ink,
    required this.softInk,
    required this.edge,
    required this.serialNumber,
  });

  static const light = SheetColors(
    desk: Color(0xFFDCE1EA),
    top: Color(0xFFFFFFFF),
    copies: [
      Color(0xFFFBE78A), // Canary
      Color(0xFFF9C9D4), // Pink
      Color(0xFFC3E8CC), // Green
      Color(0xFFBBDCF7), // Blue
    ],
    note: Color(0xFFF8BE62), // Goldenrod
    ink: Color(0xFF23235B),
    softInk: Color(0xFF474877),
    edge: Color(0x3323235B),
    serialNumber: Color(0xFFC51F2B),
  );

  static const dark = SheetColors(
    desk: Color(0xFF1C1D36),
    top: Color(0xFF34365A),
    copies: [
      Color(0xFF5D5216),
      Color(0xFF653347),
      Color(0xFF27563A),
      Color(0xFF254D70),
    ],
    note: Color(0xFF74500F),
    ink: Color(0xFFECEDFC),
    softInk: Color(0xFFCBCDEA),
    edge: Color(0x40ECEDFC),
    serialNumber: Color(0xFFFF8E91),
  );

  /// Behind the sheets.
  final Color desk;

  /// The sheet of this device.
  final Color top;

  /// The sheets of the paired devices, in this order.
  final List<Color> copies;

  /// For something the user has to take care of.
  final Color note;

  /// The blue of carbon paper: texts and buttons.
  final Color ink;
  final Color softInk;
  final Color edge;

  /// On a form, all copies of one set carry the same red number. Here it is
  /// the code that both devices show while pairing.
  final Color serialNumber;

  static SheetColors of(BuildContext context) =>
      Theme.of(context).extension<SheetColors>()!;

  @override
  SheetColors copyWith() => this;

  @override
  SheetColors lerp(SheetColors? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// Headings and the code are set in the narrow type of printed forms, the
/// rest in the system's own typeface.
const _formType = 'Roboto Condensed';

ThemeData sheetTheme(Brightness brightness) {
  final colors = brightness == .light ? SheetColors.light : SheetColors.dark;
  final base = ThemeData(
    colorScheme: .fromSeed(
      seedColor: SheetColors.light.ink,
      brightness: brightness,
      primary: colors.ink,
      onPrimary: brightness == .light ? colors.top : colors.desk,
      surface: colors.desk,
      onSurface: colors.ink,
      onSurfaceVariant: colors.softInk,
      outline: colors.softInk,
    ),
    extensions: [colors],
  );
  final text = base.textTheme.apply(
    bodyColor: colors.ink,
    displayColor: colors.ink,
  );
  TextStyle form(double size) => TextStyle(
    fontFamily: _formType,
    fontWeight: .w700,
    fontSize: size,
    height: 1.2,
    color: colors.ink,
  );

  /// A border that shows where the keyboard is.
  WidgetStateProperty<BorderSide?> side(BorderSide? normal) => .resolveWith(
    (states) => states.contains(WidgetState.focused)
        ? BorderSide(color: colors.serialNumber, width: 2)
        : normal,
  );
  final button = ButtonStyle(
    shape: const WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: .all(.circular(5))),
    ),
    padding: const WidgetStatePropertyAll(.symmetric(horizontal: 18)),
    minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
    textStyle: WidgetStatePropertyAll(
      text.labelLarge!.copyWith(
        fontSize: 14,
        fontWeight: .w600,
        letterSpacing: 0,
      ),
    ),
  );
  return base.copyWith(
    scaffoldBackgroundColor: colors.desk,
    textTheme: text.copyWith(
      displayMedium: form(64).copyWith(
        color: colors.serialNumber,
        letterSpacing: 4,
        fontFeatures: const [.tabularFigures()],
      ),
      headlineSmall: form(26),
      titleMedium: form(18),
      bodyMedium: text.bodyMedium!.copyWith(
        fontSize: 14,
        height: 1.4,
        letterSpacing: 0,
      ),
      bodySmall: text.bodySmall!.copyWith(
        fontSize: 13,
        height: 1.35,
        letterSpacing: 0,
        color: colors.softInk,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: button.copyWith(side: side(null)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button.copyWith(side: side(BorderSide(color: colors.softInk))),
    ),
    textButtonTheme: TextButtonThemeData(
      style: button.copyWith(
        side: side(null),
        padding: const WidgetStatePropertyAll(.symmetric(horizontal: 10)),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.top,
      isDense: true,
      border: const OutlineInputBorder(borderRadius: .all(.circular(5))),
    ),
    popupMenuTheme: PopupMenuThemeData(color: colors.top),
    dialogTheme: DialogThemeData(backgroundColor: colors.top),
  );
}

/// Sheets of paper that lie on top of each other. Each one reaches a bit
/// further to the right than the one above, so that its colour shows.
class SheetStack extends StatelessWidget {
  const SheetStack({super.key, required this.top, this.copies = const []});

  final Widget top;
  final List<Widget> copies;

  static const _step = 8.0;
  static const _maxSteps = 4;

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final sheets = [
      (colors.top, top),
      for (final (index, copy) in copies.indexed)
        (colors.copies[index % colors.copies.length], copy),
    ];
    final last = (sheets.length - 1).clamp(0, _maxSteps);
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        for (final (index, (color, child)) in sheets.indexed)
          Padding(
            padding: .only(
              left: index.clamp(0, _maxSteps) * _step,
              right: (last - index.clamp(0, _maxSteps)) * _step,
            ),
            child: Sheet(color: color, isBelow: index > 0, child: child),
          ),
      ],
    );
  }
}

/// One sheet of paper.
class Sheet extends StatelessWidget {
  const Sheet({
    super.key,
    required this.color,
    this.isBelow = false,
    required this.child,
  });

  final Color color;

  /// Another sheet lies on top of its upper edge.
  final bool isBelow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final edge = BorderSide(color: SheetColors.of(context).edge);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        border: Border(
          left: edge,
          right: edge,
          bottom: edge,
          top: isBelow ? .none : edge,
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: isBelow
              ? const LinearGradient(
                  begin: .topCenter,
                  end: Alignment(0, -0.8),
                  colors: [Color(0x26000000), Color(0x00000000)],
                )
              : null,
        ),
        child: child,
      ),
    );
  }
}

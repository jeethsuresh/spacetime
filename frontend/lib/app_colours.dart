import 'package:flutter/material.dart';
import 'colour_value.dart';

const defaultAppTint = '#244F3F';
Color colourFromHex(String value) => Color(
  int.parse(
    'FF${(normalizedColour(value) ?? defaultAppTint).substring(1)}',
    radix: 16,
  ),
);
String colourToHex(Color value) =>
    '#${(value.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Keep arbitrary chosen hues readable, including white, black and yellow.
class AppColours extends ThemeExtension<AppColours> {
  final Color tint;
  AppColours(this.tint);
  factory AppColours.of(BuildContext context) =>
      Theme.of(context).extension<AppColours>() ??
      AppColours(colourFromHex(defaultAppTint));
  late final ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: tint,
    surface: Colors.white,
    dynamicSchemeVariant:
        HSVColor.fromColor(tint).saturation < .04
            ? DynamicSchemeVariant.monochrome
            : DynamicSchemeVariant.fidelity,
  );
  late final Color accent = scheme.primary;
  late final Color ink = Color.lerp(Colors.black, tint, .22)!;
  late final Color muted = Color.lerp(const Color(0xFF626262), tint, .16)!;
  late final Color paper = Color.lerp(Colors.white, tint, .035)!;
  late final Color line = Color.lerp(Colors.white, tint, .13)!;
  @override
  AppColours copyWith({Color? tint}) => AppColours(tint ?? this.tint);
  @override
  AppColours lerp(covariant AppColours? other, double t) =>
      AppColours(Color.lerp(tint, other?.tint ?? tint, t)!);
}

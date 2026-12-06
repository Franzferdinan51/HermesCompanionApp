// Hermes Companion visual system.
//
// Deep indigo is the primary, gold the accent. Surfaces are round, with a
// light gloss band and a soft shadow, so controls read as bubbles rather
// than flat Material tiles. The full-screen backdrop and the in-app mark
// are the glossy assets in assets/brand. Launcher mipmaps are separate.

import 'package:flutter/material.dart';

const Color hermesIndigo = Color(0xFF5A3FD4);
const Color hermesIndigoDeep = Color(0xFF2A1A6E);
const Color hermesGold = Color(0xFFD9A441);
const Color hermesInk = Color(0xFF0A0618);
const Color hermesNight = Color(0xFF150E2E);
const Color hermesMist = Color(0xFFF5F1E8);

const String hermesLogoAsset = 'assets/brand/hermes-logo.png';

const String hermesBackdropAsset = 'assets/brand/hermes-bg-glossy.png';

ThemeData hermesTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: hermesIndigo,
    brightness: brightness,
    primary: hermesIndigo,
    onPrimary: Colors.white,
    surface: dark ? hermesNight : hermesMist,
  );
  final radius = BorderRadius.circular(22);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: hermesInk,
    splashFactory: InkRipple.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      foregroundColor: Colors.white,
      titleTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: hermesIndigo,
        backgroundColor: hermesIndigo.withValues(alpha: dark ? 0.18 : 0.10),
        shape: const CircleBorder(),
        side: BorderSide(
          color: Colors.white.withValues(alpha: dark ? 0.22 : 0.7),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: hermesIndigo,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: radius),
        elevation: 0,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF1E1745) : Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF2A1A6E) : hermesIndigoDeep,
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? hermesNight : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outline.withValues(alpha: 0.18),
    ),
    cardTheme: CardThemeData(
      color: dark ? const Color(0xFF221650) : Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: Colors.white.withValues(alpha: dark ? 0.22 : 0.85),
        ),
      ),
    ),
  );
}

/// A full-screen Hermes page: gradient behind a transparent app bar.
class HermesPage extends StatelessWidget {
  const HermesPage({super.key, this.appBar, required this.body});

  final PreferredSizeWidget? appBar;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: appBar != null,
      appBar: appBar,
      body: DecoratedBox(
        decoration: hermesBackdrop(),
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                top: appBar == null ? 0 : kToolbarHeight,
              ),
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}

/// A rounded control with a top gloss and a soft indigo shadow.
class HermesBubble extends StatelessWidget {
  const HermesBubble({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    this.radius = 22,
    this.color,
  });

  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = color ?? (dark ? const Color(0xFF221650) : Colors.white);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(base, Colors.white, dark ? 0.16 : 0.0)!,
            base,
            Color.lerp(base, hermesIndigoDeep, dark ? 0.25 : 0.06)!,
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.22 : 0.85),
        ),
        boxShadow: [
          BoxShadow(
            color: hermesIndigo.withValues(alpha: dark ? 0.28 : 0.16),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            left: 12,
            right: 12,
            top: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: dark ? 0.22 : 0.55),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
              ),
              child: const SizedBox(height: 10),
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }
}

/// Glossy Hermes mark with a gold glow. The widget clips to a circle and
/// zooms slightly, the same treatment the old mark used.
class HermesLogo extends StatelessWidget {
  const HermesLogo({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: hermesGold.withValues(alpha: 0.45),
              blurRadius: size * 0.28,
              offset: Offset(0, size * 0.08),
            ),
          ],
        ),
        child: ClipOval(
          child: Transform.scale(
            scale: 1.26,
            child: Image.asset(
              hermesLogoAsset,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              semanticLabel: 'Hermes Companion',
            ),
          ),
        ),
      ),
    );
  }
}

BoxDecoration hermesBackdrop() {
  return const BoxDecoration(
    color: hermesInk,
    image: DecorationImage(
      image: AssetImage(hermesBackdropAsset),
      fit: BoxFit.cover,
      alignment: Alignment.center,
    ),
  );
}

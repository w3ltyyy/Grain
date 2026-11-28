import 'package:flutter/widgets.dart';

/// Grain colors — the same palette as GrainUI on iPhone and Mac.
///
/// Almost monochrome: a black hall, graphite surfaces, Apple greys. Color on
/// screen comes from the movie frame, not from the interface. The primary
/// action is a light button; green, yellow and red carry meaning only.
/// Dark theme for now — the light one comes later with its own values.
class GColor {
  static const ground = Color(0xFF000000);
  static const surface = Color(0xFF121214);
  static const raised = Color(0xFF1F1F22);
  static const elevated = Color(0xFF161618);

  static const hairline = Color(0x1AFFFFFF);
  static const hairlineStrong = Color(0x2EFFFFFF);

  static const textPrimary = Color(0xFFF5F5F7);
  static const textSecondary = Color(0xFFB0B0B5);
  static const textTertiary = Color(0xFF85858B);

  static const primaryFill = Color(0xFFF5F5F7);
  static const onPrimary = Color(0xFF0B0B0C);

  static const positive = Color(0xFF30D158);
  static const warning = Color(0xFFFFB340);
  static const negative = Color(0xFFFF453A);

  static const onImage = Color(0xFFFFFFFF);
  static const onImageSecondary = Color(0xB8FFFFFF);

  /// Glass over a frame: buttons and the dock.
  static const glass = Color(0x29FFFFFF);
  static const glassStrong = Color(0xE01C1C1E);

  /// Rating color: good movies stand out, weak ones are quieter.
  static Color rating(double value) {
    if (value >= 7.5) return positive;
    if (value >= 6) return textPrimary;
    return textSecondary;
  }
}

/// Spacing on a four-point grid. Desktop values, like the Mac app.
class GSpace {
  static const double xxs = 2;
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;

  static const double gutter = 32;
  static const double section = 46;
}

class GRadius {
  static const double xs = 5;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 22;
  static const double xxl = 30;
  static const double card = 16;
}

class GSize {
  static const double poster = 164;
  static const double posterSmall = 132;
  static const double wide = 344;
  static const double control = 34;
  static const double controlLarge = 44;
}

/// Type scale. Inter on every platform, so Windows and Linux look the same
/// as the Mac build of this app.
class GText {
  static const _family = 'Inter';

  static const display = TextStyle(
    fontFamily: _family, fontSize: 56, fontWeight: FontWeight.w700,
    letterSpacing: -1.2, height: 1.02, color: GColor.textPrimary,
  );
  static const title = TextStyle(
    fontFamily: _family, fontSize: 34, fontWeight: FontWeight.w700,
    letterSpacing: -0.8, height: 1.1, color: GColor.textPrimary,
  );
  static const section = TextStyle(
    fontFamily: _family, fontSize: 22, fontWeight: FontWeight.w600,
    letterSpacing: -0.4, height: 1.2, color: GColor.textPrimary,
  );
  static const headline = TextStyle(
    fontFamily: _family, fontSize: 16, fontWeight: FontWeight.w600,
    letterSpacing: -0.2, color: GColor.textPrimary,
  );
  static const body = TextStyle(
    fontFamily: _family, fontSize: 14, height: 1.45, color: GColor.textPrimary,
  );
  static const callout = TextStyle(
    fontFamily: _family, fontSize: 13, height: 1.4, color: GColor.textSecondary,
  );
  static const caption = TextStyle(
    fontFamily: _family, fontSize: 12, color: GColor.textSecondary,
  );
  static const micro = TextStyle(
    fontFamily: _family, fontSize: 11, color: GColor.textTertiary,
  );
  static const cardTitle = TextStyle(
    fontFamily: _family, fontSize: 13.5, fontWeight: FontWeight.w600,
    letterSpacing: -0.1, color: GColor.textPrimary,
  );
  static const eyebrow = TextStyle(
    fontFamily: _family, fontSize: 13, fontWeight: FontWeight.w600,
    letterSpacing: 0.1, color: GColor.onImageSecondary,
  );
  static const button = TextStyle(
    fontFamily: _family, fontSize: 14, fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
  );

  static const tabular = [FontFeature.tabularFigures()];
}

/// Motion: springy but calm, like the Apple apps.
class GMotion {
  static const fast = Duration(milliseconds: 160);
  static const base = Duration(milliseconds: 280);
  static const gentle = Duration(milliseconds: 520);
  static const slow = Duration(milliseconds: 1100);

  static const ease = Cubic(0.25, 0.1, 0.25, 1);
  static const emphasized = Cubic(0.2, 0, 0, 1);
}

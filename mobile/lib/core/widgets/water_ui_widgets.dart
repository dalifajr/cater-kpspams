import 'package:flutter/material.dart';
import '../theme/m3_theme.dart';

/// Kurva horizon air statis halus untuk jangkar identitas visual "Sky Horizon Split".
class WaterHorizonBackground extends StatelessWidget {
  final double height;
  final double primaryOpacity;
  final double secondaryOpacity;
  final bool onDarkBackground;

  const WaterHorizonBackground({
    super.key,
    this.height = 140,
    this.primaryOpacity = 0.08,
    this.secondaryOpacity = 0.05,
    this.onDarkBackground = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final boost = isDark ? 1.35 : 1.0;

    final pColor = onDarkBackground
        ? Colors.white.withValues(alpha: primaryOpacity.clamp(0.0, 0.20))
        : scheme.primary.withValues(alpha: (primaryOpacity * boost).clamp(0.0, 0.22));
    final sColor = onDarkBackground
        ? Colors.white.withValues(alpha: secondaryOpacity.clamp(0.0, 0.14))
        : scheme.secondary.withValues(alpha: (secondaryOpacity * boost).clamp(0.0, 0.18));

    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _WaterHorizonPainter(
            primaryColor: pColor,
            secondaryColor: sColor,
          ),
        ),
      ),
    );
  }
}

class _WaterHorizonPainter extends CustomPainter {
  final Color primaryColor;
  final Color secondaryColor;

  const _WaterHorizonPainter({
    required this.primaryColor,
    required this.secondaryColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final p1 = Paint()..color = primaryColor;
    final path1 = Path()
      ..lineTo(0, size.height * 0.72)
      ..cubicTo(
        size.width * 0.28,
        size.height * 1.02,
        size.width * 0.64,
        size.height * 0.42,
        size.width,
        size.height * 0.70,
      )
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path1, p1);

    final p2 = Paint()..color = secondaryColor;
    final path2 = Path()
      ..lineTo(0, size.height * 0.48)
      ..cubicTo(
        size.width * 0.36,
        size.height * 0.76,
        size.width * 0.70,
        size.height * 0.18,
        size.width,
        size.height * 0.46,
      )
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path2, p2);
  }

  @override
  bool shouldRepaint(covariant _WaterHorizonPainter oldDelegate) =>
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.secondaryColor != secondaryColor;
}

/// Panel Header Biru Langit "Sky Horizon Split" (Varian F) dengan aksen gelombang air halus.
/// Dipakai sebagai jangkar kontras di atas lembar melengkung pada setiap layar utama.
class SkyHorizonHeader extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool roundedBottom;

  const SkyHorizonHeader({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 6, 16, 20),
    this.roundedBottom = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: M3Theme.skyHeaderGradient(context),
        borderRadius: roundedBottom
            ? const BorderRadius.vertical(bottom: Radius.circular(26))
            : null,
      ),
      child: Stack(
        children: [
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: WaterHorizonBackground(
              height: 110,
              primaryOpacity: 0.08,
              secondaryOpacity: 0.05,
              onDarkBackground: true,
            ),
          ),
          Padding(
            padding: padding,
            child: child,
          ),
        ],
      ),
    );
  }
}

/// Lembar konten utama melengkung di bawah SkyHorizonHeader (radius atas 26px).
class SkyHorizonSheet extends StatelessWidget {
  final Widget child;
  final double overlapTop;

  const SkyHorizonSheet({
    super.key,
    required this.child,
    this.overlapTop = 20,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Transform.translate(
      offset: Offset(0, -overlapTop),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: child,
      ),
    );
  }
}

/// Gabungan SkyHorizonHeader + kurva lembar atas + Overlapping Dock dalam satu layout flow
/// alami tanpa Transform.translate sehingga tidak menyisakan ruang kosong di bawah dock.
class SkyHorizonSplitHero extends StatelessWidget {
  final Widget headerChild;
  final Widget dock;
  final EdgeInsetsGeometry headerPadding;

  const SkyHorizonSplitHero({
    super.key,
    required this.headerChild,
    required this.dock,
    this.headerPadding = const EdgeInsets.fromLTRB(16, 12, 16, 0),
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.35);
    final curveHeight = 58.0 * textScale;
    final lowerBgHeight = 42.0 * textScale;

    return Stack(
      children: [
        Positioned.fill(
          child: Column(
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    gradient: M3Theme.skyHeaderGradient(context),
                  ),
                  child: const Align(
                    alignment: Alignment.topCenter,
                    child: WaterHorizonBackground(
                      height: 130,
                      primaryOpacity: 0.08,
                      secondaryOpacity: 0.05,
                      onDarkBackground: true,
                    ),
                  ),
                ),
              ),
              Container(
                height: lowerBgHeight,
                color: scheme.surface,
              ),
            ],
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: curveHeight,
          child: Container(
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: headerPadding,
              child: headerChild,
            ),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: dock,
            ),
          ],
        ),
      ],
    );
  }
}

/// Item tombol pada Overlapping 3-Action Dock (Varian F — Sky Horizon Split).
class SkyDockActionItem {
  final IconData icon;
  final String label;
  final Color iconBg;
  final Color iconFg;
  final int badgeCount;
  final VoidCallback onTap;

  const SkyDockActionItem({
    required this.icon,
    required this.label,
    required this.iconBg,
    required this.iconFg,
    this.badgeCount = 0,
    required this.onTap,
  });
}

/// Dock 3 tombol aksi cepat melayang di perbatasan kurva SkyHorizonHeader & lembar utama.
class SkyOverlappingDock extends StatelessWidget {
  final List<SkyDockActionItem> items;

  const SkyOverlappingDock({
    super.key,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.26)
                : M3Theme.skyDeep.withValues(alpha: 0.10),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: items.map((item) {
          return Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: item.onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: item.iconBg,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(item.icon, size: 21, color: item.iconFg),
                        ),
                        if (item.badgeCount > 0)
                          Positioned(
                            top: -5,
                            right: -6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5.5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.error,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${item.badgeCount}',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

/// Header seragam untuk seluruh Modal Bottom Sheet pada aplikasi Cater Android.
class WaterModalSheetHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? iconBg;
  final Color? iconColor;
  final Widget? trailing;

  const WaterModalSheetHeader({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconBg,
    this.iconColor,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: iconBg ?? scheme.primaryContainer,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              icon,
              size: 20,
              color: iconColor ?? scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// Ikon badge lingkaran tonal untuk seluruh Dialog aplikasi Android Cater.
class WaterDialogIconBadge extends StatelessWidget {
  final IconData icon;
  final Color? background;
  final Color? foreground;

  const WaterDialogIconBadge({
    super.key,
    required this.icon,
    this.background,
    this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: background ?? scheme.primaryContainer,
        shape: BoxShape.circle,
        border: Border.all(
          color: (foreground ?? scheme.primary).withValues(alpha: 0.22),
        ),
      ),
      child: Icon(
        icon,
        size: 26,
        color: foreground ?? scheme.onPrimaryContainer,
      ),
    );
  }
}

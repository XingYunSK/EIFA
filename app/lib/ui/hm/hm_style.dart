import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:omi/ui/components/omi_button.dart';
import 'package:omi/ui/components/omi_sheet.dart';
import 'package:omi/ui/omi_tokens.dart';
import 'package:omi/utils/l10n_extensions.dart';

/// Hollamuse "Iridescent Pearl" (方案 A · 珠光空气) grouped surfaces and colours for iOS light and dark appearance.
abstract final class HmColors {
  static bool get _dark => identical(OmiColors.active, OmiPalette.dark);
  static bool get isDark => _dark;
  static List<BoxShadow>? get cardShadowForTheme => _dark ? null : cardShadow;
  static Color get page => _dark ? const Color(0xFF000000) : const Color(0xFFFAFBFF);
  static Color get recordingPage => _dark ? const Color(0xFF000000) : const Color(0xFFF6F8FD);
  static Color get recordingSelection => _dark ? const Color(0xFF82B8FF) : const Color(0xFF6EAFF8);
  static Color get recordingLink => _dark ? const Color(0xFF82B8FF) : const Color(0xFF2B63D9);
  static Color get recordingPeak => _dark ? const Color(0xFFF5B293) : const Color(0xFFB55028);
  static const recordingHeartTrace = Color(0xFFF5B293);
  static Color get card => _dark ? const Color(0xFF14161D) : Colors.white;
  // Iridescent Pearl (方案 A · 珠光空气) glass, surface, and chip tokens.
  static Color get glass => _dark ? const Color(0x0EFFFFFF) : const Color(0xC7FFFFFF);
  static Color get glassStrong => _dark ? const Color(0x18FFFFFF) : const Color(0xEBFFFFFF);
  static Color get glassBorder => _dark ? const Color(0x1CFFFFFF) : const Color(0xF5FFFFFF);
  static Color get glassHairline => _dark ? const Color(0x13FFFFFF) : const Color(0x0F0B0C0F);
  static Color get chipBg => _dark ? const Color(0x13FFFFFF) : const Color(0x0C0B0C0F);
  static Color get chipText => _dark ? const Color(0xFFC2C8D6) : const Color(0xFF4B5162);
  static Color get accent => _dark ? const Color(0xFF82B8FF) : const Color(0xFF3B78F2);
  static Color get dockIdle => _dark ? const Color(0xFF7F8696) : const Color(0xFF717787);
  static Color get cardBorder => _dark ? const Color(0x1CFFFFFF) : const Color(0x120B0C0F);
  static Color get navGlass => _dark ? const Color(0x8008090C) : const Color(0x52FAFBFF);
  static Color get tabBarGlass => _dark ? const Color(0xD612141A) : const Color(0xDBFFFFFF);
  static Color get tabBarBorder => _dark ? const Color(0x1FFFFFFF) : const Color(0xFAFFFFFF);
  static Color get tabPill => _dark ? const Color(0x2B82B8FF) : const Color(0x2682C0FF);
  static Color get segmentedTrack => _dark ? const Color(0x3D767680) : const Color(0xC7FFFFFF);
  static Color get segmentedThumb => _dark ? const Color(0xFF2C2F3A) : const Color(0xFFFFFFFF);
  static Color get primary => _dark ? const Color(0xFF82B8FF) : const Color(0xFF2B63D9);
  static const primaryFill = Color(0xFF82C0FF);
  static const primaryInk = Color(0xFF0B0C0F);
  static const Color mintInk = Color(0xFF16102B);
  static const Color amberInk = Color(0xFF2B1309);
  static Color get primarySoft => _dark ? const Color(0xFF13233D) : const Color(0xFFEAF2FF);
  static Color get tabBar => _dark ? const Color(0xFF101218) : const Color(0xFFFAFBFF);
  static Color get text => _dark ? const Color(0xFFF5F7FA) : const Color(0xFF0B0C0F);
  static Color get textSecondary => _dark ? const Color(0xFF9EA5B5) : const Color(0xFF5A6070);
  static const textTertiary = Color(0xFF949AA8);
  static Color get divider => _dark ? const Color(0xFF262A35) : const Color(0xFFE7EAF2);
  static Color get track => _dark ? const Color(0xFF222630) : const Color(0xFFE8EBF3);
  static const success = Color(0xFF23785E);
  static const mint = Color(0xFFC5B6FF);
  static Color get methodologyInk => _dark ? mint : const Color(0xFF5B46B8);
  static const warning = Color(0xFFB8531E);
  static const danger = Color(0xFFD93829);
  static const scheduleSelected = Color(0xFFF5B293);
  static const posterBackground = Color(0xFF12141B);
  static const posterGradient = [Color(0x2E000000), Color(0x6B000000), Color(0xEB000000)];

  // Iridescent Pearl (方案 A) atmospheric silk-mesh aura stops.
  static const auraSky = Color(0xFF82C0FF);
  static const auraPeach = Color(0xFFFFC6AA);
  static const auraLavender = Color(0xFFD2C4FF);

  static const steps = Color(0xFF2C8A6E);
  static const calories = Color(0xFFE06D53);
  static const active = Color(0xFF3B78F2);
  static const heart = Color(0xFFE05263);
  static const sleep = Color(0xFF5A49D6);
  static const oxygen = Color(0xFF1F757D);
  static const hrv = Color(0xFFE06D7A);
  static const bloodPressure = Color(0xFFD46A34);
  static const stress = Color(0xFF5B8FF9);
  static const mood = Color(0xFF8B74F2);

  static const sleepAwake = Color(0xFF78B7FF);
  static const sleepRem = Color(0xFF5B8FF9);
  static const sleepLight = Color(0xFFB4A5FF);
  static const sleepDeep = Color(0xFF5B46B8);

  static const List<BoxShadow> cardShadow = [
    BoxShadow(color: Color(0x0E0F172A), blurRadius: 24, spreadRadius: -6, offset: Offset(0, 8)),
    BoxShadow(color: Color(0x0B0B0C0F), blurRadius: 1.5, offset: Offset(0, 0.5)),
  ];

  static const List<BoxShadow> ctaShadow = [
    BoxShadow(color: Color(0x4D0B0C0F), blurRadius: 20, spreadRadius: -5, offset: Offset(0, 8)),
  ];
}

abstract final class HmType {
  static const recordingDigits = [FontFeature.tabularFigures()];
  static TextStyle get display => TextStyle(
        fontSize: 34,
        fontWeight: FontWeight.w700,
        color: HmColors.text,
        letterSpacing: -0.6,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
  static TextStyle get pageTitle =>
      TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: HmColors.text, height: 1.2);
  static TextStyle get dockTitle => pageTitle.copyWith(fontSize: 21, fontWeight: FontWeight.w600);
  static TextStyle get section => TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: HmColors.text);
  static TextStyle get cardTitle => TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: HmColors.text);
  static TextStyle get body => TextStyle(fontSize: 16, fontWeight: FontWeight.w400, color: HmColors.text);
  static TextStyle get secondary => TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: HmColors.textSecondary);
  static const caption = TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: HmColors.textTertiary);
  static const posterMetadata = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    color: Colors.white,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const posterTitle = TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white, height: 1.25);
  static TextStyle get unit => TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: HmColors.textSecondary);
}

/// Iridescent Pearl (方案 A) page backdrop: pure porcelain/OLED canvas with a soft top silk-mesh aura.
class HmBackground extends StatelessWidget {
  const HmBackground({super.key, required this.child, this.washHeight = 320});

  final Widget child;
  final double washHeight;

  @override
  Widget build(BuildContext context) {
    final dark = HmColors._dark;
    final skyAlpha = dark ? 0.28 : 0.50;
    final peachAlpha = dark ? 0.25 : 0.52;
    final lavAlpha = dark ? 0.16 : 0.30;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: HmColors.page,
        gradient: dark
            ? null
            : const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.0, 0.45, 1.0],
                colors: [Color(0xFFFFFFFF), Color(0xFFF8FAFF), Color(0xFFF6F7FB)],
              ),
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: washHeight,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(-0.64, -0.84),
                          radius: 1.08,
                          stops: const [0.0, 0.46, 0.78],
                          colors: [
                            HmColors.auraSky.withValues(alpha: skyAlpha),
                            HmColors.auraSky.withValues(alpha: skyAlpha * 0.36),
                            HmColors.auraSky.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0.68, -0.80),
                          radius: 1.02,
                          stops: const [0.0, 0.46, 0.78],
                          colors: [
                            HmColors.auraPeach.withValues(alpha: peachAlpha),
                            HmColors.auraPeach.withValues(alpha: peachAlpha * 0.35),
                            HmColors.auraPeach.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0.04, -0.40),
                          radius: 0.88,
                          colors: [
                            HmColors.auraLavender.withValues(alpha: lavAlpha),
                            HmColors.auraLavender.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                    // Fade the last band cleanly into the canvas before clipping.
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [.62, 1],
                          colors: [
                            (dark ? HmColors.page : const Color(0xFFF8FAFF)).withValues(alpha: 0),
                            dark ? HmColors.page : const Color(0xFFF8FAFF),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

/// A frosted pearl rounded card. With [onTap] the whole card is one button.
class HmCard extends StatelessWidget {
  const HmCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(OmiSpacing.md),
    this.margin = const EdgeInsets.only(bottom: OmiSpacing.sm),
    this.color,
    this.borderColor,
    this.borderWidth,
    this.corners = radius,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? color;
  final Color? borderColor;
  final double? borderWidth;
  final BorderRadiusGeometry corners;
  final String? semanticLabel;

  static const radius = BorderRadius.all(Radius.circular(18));
  static const radiusSm = BorderRadius.all(Radius.circular(20));
  static const radiusMd = BorderRadius.all(Radius.circular(22));
  static const radiusLg = BorderRadius.all(Radius.circular(24));
  static const radiusHero = BorderRadius.all(Radius.circular(28));

  @override
  Widget build(BuildContext context) {
    final resolvedCorners = corners.resolve(Directionality.of(context));
    Widget content = Padding(padding: padding, child: child);
    if (onTap != null) {
      content = InkWell(onTap: onTap, borderRadius: resolvedCorners, child: content);
    }
    final dark = HmColors._dark;
    return Semantics(
      button: onTap != null,
      label: semanticLabel,
      child: Padding(
        padding: margin,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color ?? (dark ? HmColors.card : HmColors.glassStrong),
            borderRadius: resolvedCorners,
            border: Border.all(
              color: borderColor ?? (dark ? HmColors.cardBorder : HmColors.glassBorder),
              width: borderWidth ?? (dark ? 0.8 : 1.0),
            ),
            boxShadow: dark ? null : HmColors.cardShadow,
          ),
          child: Material(
              type: MaterialType.transparency,
              borderRadius: resolvedCorners,
              clipBehavior: Clip.antiAlias,
              child: content),
        ),
      ),
    );
  }
}

/// Compact frosted pearl circle button matching the demo's 36pt glass header buttons inside a 44pt tap target.
class HmGlassIconButton extends StatelessWidget {
  const HmGlassIconButton({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.color,
    this.size = 36,
  });

  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = HmColors._dark;
    final ink = color ?? (onPressed == null ? HmColors.textTertiary : HmColors.text);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: label,
        excludeSemantics: true,
        onTap: onPressed,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: dark ? HmColors.card : HmColors.glassStrong,
                  shape: BoxShape.circle,
                  border: Border.all(color: dark ? HmColors.cardBorder : HmColors.glassBorder, width: 1),
                  boxShadow: dark ? null : HmColors.cardShadow,
                ),
                child: SizedBox(
                  width: size,
                  height: size,
                  child: Center(
                    child: IconTheme.merge(
                      data: IconThemeData(size: 18, color: ink),
                      child: icon,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact frosted pearl pill button for top-bar shortcuts (`待办 1`, `Wiki`, `去工坊`, `切换 Wiki →`).
class HmGlassPill extends StatelessWidget {
  const HmGlassPill({
    super.key,
    required this.child,
    this.onTap,
    this.semanticLabel,
    this.height = 34,
    this.padding = const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
  });

  final Widget child;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final double height;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final dark = HmColors._dark;
    final pill = Container(
      constraints: BoxConstraints(minHeight: height),
      padding: padding,
      decoration: BoxDecoration(
        color: dark ? HmColors.card : HmColors.glassStrong,
        borderRadius: OmiRadius.pillAll,
        border: Border.all(color: dark ? HmColors.cardBorder : HmColors.glassBorder, width: 1),
        boxShadow: dark ? null : HmColors.cardShadow,
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: DefaultTextStyle.merge(
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: HmColors.text,
            fontFeatures: HmType.recordingDigits,
          ),
          child: child,
        ),
      ),
    );
    if (onTap == null) return Center(widthFactor: 1, heightFactor: 1, child: pill);
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Center(widthFactor: 1, heightFactor: 1, child: pill),
        ),
      ),
    );
  }
}

class HmSectionTitle extends StatelessWidget {
  const HmSectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(OmiSpacing.xxs, OmiSpacing.md, OmiSpacing.xxs, OmiSpacing.sm),
        child: Row(
          children: [
            Expanded(child: Semantics(header: true, child: Text(text, style: HmType.section))),
            if (trailing != null) trailing!,
          ],
        ),
      );
}

/// A glyph on a tinted circle, or on a solid one when [solid].
class HmIconBadge extends StatelessWidget {
  const HmIconBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 36,
    this.solid = false,
    this.roundedSquare = false,
  });

  final IconData icon;
  final Color color;
  final double size;
  final bool solid;
  final bool roundedSquare;

  @override
  Widget build(BuildContext context) {
    final foreground = solid
        ? (ThemeData.estimateBrightnessForColor(color) == Brightness.light ? HmColors.primaryInk : Colors.white)
        : color;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: roundedSquare ? BoxShape.rectangle : BoxShape.circle,
          borderRadius: roundedSquare ? OmiRadius.smAll : null,
          color: solid ? color : color.withValues(alpha: .13),
        ),
        child: Icon(icon, size: size * .52, color: foreground),
      ),
    );
  }
}

/// "● Connected" on a white capsule.
class HmStatusPill extends StatelessWidget {
  const HmStatusPill({super.key, required this.label, required this.color, this.onTap});

  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: onTap != null,
        child: Material(
          color: HmColors.card,
          shape: const StadiumBorder(),
          child: InkWell(
            onTap: onTap,
            customBorder: const StadiumBorder(),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: HmColors.text)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

/// A 44pt white circle holding one icon.
class HmCircleButton extends StatelessWidget {
  const HmCircleButton({super.key, required this.icon, required this.tooltip, this.onTap, this.size = 40});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          label: tooltip,
          excludeSemantics: true,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: Material(
                color: HmColors.card.withValues(alpha: .9),
                shape: const CircleBorder(),
                elevation: 0,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onTap,
                  child: SizedBox(
                    width: size,
                    height: size,
                    child: Icon(icon, size: 20, color: onTap == null ? HmColors.textTertiary : HmColors.text),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// The large left-aligned title row at the top of a tab.
class HmPageHeader extends StatelessWidget {
  const HmPageHeader({super.key, required this.title, this.subtitle, this.actions = const []});

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(OmiSpacing.lg, OmiSpacing.xs, OmiSpacing.sm, OmiSpacing.xs),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(header: true, child: Text(title, style: HmType.pageTitle)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle!, style: HmType.secondary),
                  ],
                ],
              ),
            ),
            ...actions,
          ],
        ),
      );
}

/// White grouped card whose rows are separated by inset hairlines.
class HmGroup extends StatelessWidget {
  const HmGroup({super.key, required this.children, this.header});

  final List<Widget> children;
  final String? header;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var index = 0; index < children.length; index++) {
      if (index > 0) rows.add(Divider(height: 1, thickness: 1, indent: 64, color: HmColors.divider));
      rows.add(children[index]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(OmiSpacing.xxs, OmiSpacing.xs, OmiSpacing.xxs, OmiSpacing.xs),
            child: Text(header!, style: HmType.section),
          ),
        HmCard(padding: EdgeInsets.zero, child: Column(children: rows)),
      ],
    );
  }
}

/// One row in an [HmGroup]: tinted icon, title, optional subtitle, trailing value and chevron.
class HmRow extends StatelessWidget {
  const HmRow({
    super.key,
    required this.title,
    this.icon,
    this.color,
    this.subtitle,
    this.value,
    this.valueColor,
    this.trailing,
    this.onTap,
    this.destructive = false,
    this.showChevron,
    this.solidIcon = false,
    this.roundedIcon = false,
    this.iconSize = 34,
  });

  final String title;
  final IconData? icon;
  final Color? color;
  final String? subtitle;
  final String? value;
  final Color? valueColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;
  final bool? showChevron;
  final bool solidIcon;
  final bool roundedIcon;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final chevron = showChevron ?? onTap != null;
    return Semantics(
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md, vertical: OmiSpacing.sm),
            child: Row(
              children: [
                if (icon != null) ...[
                  HmIconBadge(
                    icon: icon!,
                    color: destructive ? HmColors.danger : (color ?? HmColors.primary),
                    size: iconSize,
                    solid: solidIcon,
                    roundedSquare: roundedIcon || solidIcon,
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, style: HmType.body.copyWith(color: destructive ? HmColors.danger : HmColors.text)),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle!, style: HmType.caption.copyWith(fontSize: 13)),
                      ],
                    ],
                  ),
                ),
                if (value != null && trailing == null)
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.only(left: OmiSpacing.xs),
                      child: Text(
                        value!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: HmType.secondary.copyWith(color: valueColor ?? HmColors.textTertiary),
                      ),
                    ),
                  ),
                if (trailing != null) ...[const SizedBox(width: OmiSpacing.xs), trailing!],
                if (chevron) ...[
                  const SizedBox(width: 2),
                  const ExcludeSemantics(
                      child: Icon(Icons.chevron_right_rounded, size: 22, color: HmColors.textTertiary)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Primary filled capsule button.
class HmPrimaryButton extends StatelessWidget {
  const HmPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.color = HmColors.primaryFill,
    this.foregroundColor = HmColors.primaryInk,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color color;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 50,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: color,
            foregroundColor: foregroundColor,
            disabledBackgroundColor: HmColors.track,
            shape: const StadiumBorder(),
            textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          child: Text(label),
        ),
      );
}

/// Translucent iOS navigation bar backdrop (`backdrop-filter: blur(20px)`).
class HmNavGlass extends StatelessWidget {
  const HmNavGlass({super.key, this.child, this.bottomBorder = false});

  final Widget? child;
  final bool bottomBorder;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: HmColors.navGlass,
            border: bottomBorder ? Border(bottom: BorderSide(color: HmColors.divider, width: .5)) : null,
          ),
          child: child ?? const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// Overrides repeating ambient animations (`HmRecordFabSurface`, `HmBreathingOrb`) in widget tests.
@visibleForTesting
bool? debugHmRepeatAnimations;

bool _shouldAnimateRepeating(BuildContext context) {
  if (OmiMotion.of(context).standard == Duration.zero || !TickerMode.valuesOf(context).enabled) {
    return false;
  }
  if (debugHmRepeatAnimations case final override?) return override;
  return !WidgetsBinding.instance.runtimeType.toString().contains('AutomatedTestWidgetsFlutterBinding');
}

/// Luminous Mint-to-Sky circular button surface with a breathing mint halo.
class HmRecordFabSurface extends StatefulWidget {
  const HmRecordFabSurface({super.key, required this.icon});

  final Widget icon;

  @override
  State<HmRecordFabSurface> createState() => _HmRecordFabSurfaceState();
}

class _HmRecordFabSurfaceState extends State<HmRecordFabSurface> with SingleTickerProviderStateMixin {
  late final AnimationController _halo = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  @override
  void dispose() {
    _halo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animate = _shouldAnimateRepeating(context);
    if (animate) {
      if (!_halo.isAnimating) _halo.repeat(reverse: true);
    } else if (_halo.isAnimating) {
      _halo.stop();
    }

    final dark = HmColors._dark;
    final button = Container(
      width: 56,
      height: 56,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.52, 1.0],
          colors: dark
              ? const [Color(0xFF7AB8FF), Color(0xFF8A80FF), Color(0xFFF2A086)]
              : const [Color(0xFF6EAFF8), Color(0xFF7E88FF), Color(0xFFF6A68E)],
        ),
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.35 : 0.65),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: (dark ? const Color(0xFF7AB8FF) : const Color(0xFF6E96F8)).withValues(alpha: dark ? 0.42 : 0.40),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: widget.icon,
    );

    return SizedBox(
      width: 56,
      height: 56,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (animate)
            ExcludeSemantics(
              child: AnimatedBuilder(
                animation: _halo,
                builder: (context, _) {
                  final t = Curves.easeInOut.transform(_halo.value);
                  final scale = 1.0 + 0.22 * t;
                  final opacity = 0.38 - 0.30 * t;
                  return Transform.scale(
                    scale: scale,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: HmColors.mint.withValues(alpha: opacity),
                      ),
                      child: const SizedBox(width: 56, height: 56),
                    ),
                  );
                },
              ),
            ),
          button,
        ],
      ),
    );
  }
}

/// Breathing Hollamuse AI orb matching `.ai-orb-breathe` (4.8s gentle scale & opacity pulse).
class HmBreathingOrb extends StatefulWidget {
  const HmBreathingOrb({super.key, this.size = 28});

  final double size;

  @override
  State<HmBreathingOrb> createState() => _HmBreathingOrbState();
}

class _HmBreathingOrbState extends State<HmBreathingOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animate = _shouldAnimateRepeating(context);
    if (animate) {
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    } else if (_breath.isAnimating) {
      _breath.stop();
    }

    final orb = HmAuraOrb(size: widget.size, animated: false);

    if (!animate) return orb;

    return AnimatedBuilder(
      animation: _breath,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_breath.value);
        return Transform.scale(
          scale: 1.0 + 0.045 * t,
          child: Opacity(opacity: 0.94 + 0.06 * t, child: child),
        );
      },
      child: orb,
    );
  }
}

/// Tracks active modal sheets on iOS so [HmSheetRecoilHost] can apply native depth recoil.
abstract final class HmSheetDepth {
  static final ValueNotifier<int> openCount = ValueNotifier<int>(0);
}

/// Scales and rounds the underlying page gently when an iOS sheet is presented (`scale: 0.942`).
class HmSheetRecoilHost extends StatelessWidget {
  const HmSheetRecoilHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = OmiMotion.of(context);
    return ColoredBox(
      color: Colors.black,
      child: ValueListenableBuilder<int>(
        valueListenable: HmSheetDepth.openCount,
        builder: (context, count, content) {
          final recoil = count > 0;
          return TweenAnimationBuilder<double>(
            tween: Tween<double>(end: recoil ? 1.0 : 0.0),
            duration: motion.standard,
            curve: Curves.easeOutCubic,
            builder: (context, t, inner) {
              if (t == 0.0) return inner!;
              final scale = 1.0 - (1.0 - 0.942) * t;
              final dy = 12.0 * t;
              final radius = 20.0 * t;
              return Transform.translate(
                offset: Offset(0, dy),
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topCenter,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius),
                    child: inner,
                  ),
                ),
              );
            },
            child: content,
          );
        },
        child: child,
      ),
    );
  }
}

/// Glowing Iridescent Pearl (方案 A) breathing AI energy orb.
class HmAuraOrb extends StatefulWidget {
  const HmAuraOrb({super.key, this.size = 56, this.animated = true});

  final double size;
  final bool animated;

  @override
  State<HmAuraOrb> createState() => _HmAuraOrbState();
}

class _HmAuraOrbState extends State<HmAuraOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animate = widget.animated && _shouldAnimateRepeating(context);
    if (animate) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else if (_pulse.isAnimating) {
      _pulse.stop();
    }

    final dark = HmColors._dark;
    final orb = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          center: const Alignment(-0.38, -0.45),
          radius: 0.95,
          colors: dark
              ? const [Color(0xFFF4F9FF), Color(0xFF8FC6FF), Color(0xFFF2A88B), Color(0xFF8E7BFF)]
              : const [Color(0xFFFFFFFF), Color(0xFFBCE0FF), Color(0xFFFFCCB3), Color(0xFFB8A4FF)],
          stops: const [0.0, 0.30, 0.64, 1.0],
        ),
        border: Border.all(
          color: dark ? const Color(0x38FFFFFF) : const Color(0xCCFFFFFF),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: HmColors.auraSky.withValues(alpha: dark ? 0.34 : 0.38),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
          BoxShadow(
            color: HmColors.auraPeach.withValues(alpha: dark ? 0.18 : 0.22),
            blurRadius: 14,
            offset: const Offset(4, 4),
          ),
        ],
      ),
    );

    if (!animate) return orb;

    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_pulse.value);
        return Transform.scale(scale: 1.0 + 0.055 * t, child: child);
      },
      child: orb,
    );
  }
}

typedef HmTabItem = ({IconData icon, IconData selectedIcon, String label});

/// Floating frosted-glass capsule iOS tab bar (方案 A · 珠光空气) with obsidian/pearl active pill
/// and an optional inline [trailing] action orb (e.g., the luminous record button).
class HmBottomBar extends StatelessWidget {
  const HmBottomBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.trailing,
  });

  final List<HmTabItem> items;
  final int selected;
  final ValueChanged<int> onSelected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final motion = OmiMotion.of(context);
    final dark = HmColors._dark;
    final activeBg = dark ? const Color(0xFFF5F7FA) : const Color(0xFF0B0C0F);
    final activeFg = dark ? const Color(0xFF08090C) : const Color(0xFFFFFFFF);
    final idleFg = HmColors.dockIdle;

    final capsule = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: OmiRadius.pillAll,
        boxShadow: [
          BoxShadow(
            color: dark ? const Color(0xA6000000) : const Color(0x1F0F172A),
            blurRadius: 30,
            spreadRadius: -6,
            offset: const Offset(0, 12),
          ),
          if (!dark)
            const BoxShadow(
              color: Color(0x0D0B0C0F),
              blurRadius: 2,
              offset: Offset(0, 0.5),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: OmiRadius.pillAll,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            decoration: BoxDecoration(
              color: HmColors.tabBarGlass,
              borderRadius: OmiRadius.pillAll,
              border: Border.all(color: HmColors.tabBarBorder, width: 1),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                for (var index = 0; index < items.length; index++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: index == selected,
                      label: items[index].label,
                      excludeSemantics: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (index != selected) OmiHaptics.selection();
                          onSelected(index);
                        },
                        child: AnimatedContainer(
                          duration: motion.standard,
                          curve: OmiMotion.standardCurve,
                          constraints: const BoxConstraints(minHeight: 44),
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                          decoration: BoxDecoration(
                            color: index == selected ? activeBg : Colors.transparent,
                            borderRadius: OmiRadius.pillAll,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                index == selected ? items[index].selectedIcon : items[index].icon,
                                size: 18,
                                color: index == selected ? activeFg : idleFg,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                items[index].label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 10,
                                  height: 1.15,
                                  fontWeight: index == selected ? FontWeight.w600 : FontWeight.w500,
                                  color: index == selected ? activeFg : idleFg,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    final dockBottom = bottom > 14 ? bottom : 14.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            HmColors.page.withValues(alpha: 0),
            HmColors.page.withValues(alpha: 0.72),
            HmColors.page.withValues(alpha: 0.94),
          ],
          stops: const [0.0, 0.52, 1.0],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 8, 14, dockBottom),
        child: trailing == null
            ? capsule
            : Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: capsule),
                  const SizedBox(width: 8),
                  trailing!,
                ],
              ),
      ),
    );
  }
}

Future<DateTime?> showHmDatePickerSheet(
  BuildContext context, {
  String? title,
  required DateTime initialDate,
  required DateTime minimumDate,
  required DateTime maximumDate,
}) {
  final minDay = DateTime(minimumDate.year, minimumDate.month, minimumDate.day);
  final rawMaxDay = DateTime(maximumDate.year, maximumDate.month, maximumDate.day);
  final maxDay = rawMaxDay.isBefore(minDay) ? minDay : rawMaxDay;
  var clamped = DateTime(initialDate.year, initialDate.month, initialDate.day);
  if (clamped.isBefore(minDay)) clamped = minDay;
  if (clamped.isAfter(maxDay)) clamped = maxDay;
  var selected = clamped;

  return showOmiSheet<DateTime>(
    context: context,
    title: title,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 216,
          child: CupertinoTheme(
            data: CupertinoThemeData(brightness: Theme.of(sheetContext).brightness),
            child: CupertinoDatePicker(
              mode: CupertinoDatePickerMode.date,
              initialDateTime: clamped,
              minimumDate: minDay,
              maximumDate: maxDay,
              onDateTimeChanged: (value) => selected = DateTime(value.year, value.month, value.day),
            ),
          ),
        ),
        const SizedBox(height: OmiSpacing.md),
        OmiButton(
          label: sheetContext.l10n.done,
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(selected),
        ),
        const SizedBox(height: OmiSpacing.md),
      ],
    ),
  );
}

Future<TimeOfDay?> showHmTimePickerSheet(
  BuildContext context, {
  String? title,
  required TimeOfDay initialTime,
  bool? use24HourFormat,
}) {
  final is24h = use24HourFormat ?? MediaQuery.alwaysUse24HourFormatOf(context);
  final now = DateTime.now();
  var selected = DateTime(now.year, now.month, now.day, initialTime.hour, initialTime.minute);

  return showOmiSheet<TimeOfDay>(
    context: context,
    title: title,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 216,
          child: CupertinoTheme(
            data: CupertinoThemeData(brightness: Theme.of(sheetContext).brightness),
            child: CupertinoDatePicker(
              mode: CupertinoDatePickerMode.time,
              use24hFormat: is24h,
              initialDateTime: selected,
              onDateTimeChanged: (value) => selected = value,
            ),
          ),
        ),
        const SizedBox(height: OmiSpacing.md),
        OmiButton(
          label: sheetContext.l10n.done,
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(TimeOfDay(hour: selected.hour, minute: selected.minute)),
        ),
        const SizedBox(height: OmiSpacing.md),
      ],
    ),
  );
}

Future<DateTime?> showHmDateTimePickerSheet(
  BuildContext context, {
  String? title,
  required DateTime initialDateTime,
  DateTime? minimumDate,
  DateTime? maximumDate,
  bool? use24HourFormat,
}) {
  final is24h = use24HourFormat ?? MediaQuery.alwaysUse24HourFormatOf(context);
  final effectiveMax =
      (minimumDate != null && maximumDate != null && maximumDate.isBefore(minimumDate)) ? minimumDate : maximumDate;
  var clamped = initialDateTime;
  if (minimumDate != null && clamped.isBefore(minimumDate)) clamped = minimumDate;
  if (effectiveMax != null && clamped.isAfter(effectiveMax)) clamped = effectiveMax;
  var selected = clamped;

  return showOmiSheet<DateTime>(
    context: context,
    title: title,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 216,
          child: CupertinoTheme(
            data: CupertinoThemeData(brightness: Theme.of(sheetContext).brightness),
            child: CupertinoDatePicker(
              mode: CupertinoDatePickerMode.dateAndTime,
              use24hFormat: is24h,
              initialDateTime: clamped,
              minimumDate: minimumDate,
              maximumDate: effectiveMax,
              onDateTimeChanged: (value) => selected = value,
            ),
          ),
        ),
        const SizedBox(height: OmiSpacing.md),
        OmiButton(
          label: sheetContext.l10n.done,
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(selected),
        ),
        const SizedBox(height: OmiSpacing.md),
      ],
    ),
  );
}

Future<T?> showHmOptionPickerSheet<T>(
  BuildContext context, {
  String? title,
  required List<T> options,
  required T initialValue,
  required String Function(T value) labelBuilder,
}) {
  if (options.isEmpty) return Future.value(null);
  final foundIndex = options.indexOf(initialValue);
  final initialIndex = foundIndex >= 0 ? foundIndex : 0;

  return showOmiSheet<T>(
    context: context,
    title: title,
    builder: (sheetContext) => _HmOptionPickerSheetBody<T>(
      options: options,
      initialIndex: initialIndex,
      labelBuilder: labelBuilder,
    ),
  );
}

class _HmOptionPickerSheetBody<T> extends StatefulWidget {
  const _HmOptionPickerSheetBody({
    required this.options,
    required this.initialIndex,
    required this.labelBuilder,
  });

  final List<T> options;
  final int initialIndex;
  final String Function(T value) labelBuilder;

  @override
  State<_HmOptionPickerSheetBody<T>> createState() => _HmOptionPickerSheetBodyState<T>();
}

class _HmOptionPickerSheetBodyState<T> extends State<_HmOptionPickerSheetBody<T>> {
  late final FixedExtentScrollController _controller;
  late int _selectedIndex;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialIndex;
    _controller = FixedExtentScrollController(initialItem: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textColor = Theme.of(context).colorScheme.onSurface;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 216,
          child: CupertinoTheme(
            data: CupertinoThemeData(brightness: Theme.of(context).brightness),
            child: CupertinoPicker(
              scrollController: _controller,
              itemExtent: 44,
              onSelectedItemChanged: (index) => _selectedIndex = index,
              children: [
                for (final option in widget.options)
                  Center(
                    child: Text(
                      widget.labelBuilder(option),
                      style: OmiType.title3.copyWith(color: textColor),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: OmiSpacing.md),
        OmiButton(
          label: context.l10n.done,
          expand: true,
          onPressed: () => Navigator.of(context).pop(widget.options[_selectedIndex]),
        ),
        const SizedBox(height: OmiSpacing.md),
      ],
    );
  }
}

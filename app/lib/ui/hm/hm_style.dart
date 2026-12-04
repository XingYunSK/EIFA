import 'package:flutter/material.dart';

import 'package:omi/ui/omi_theme.dart';
import 'package:omi/ui/omi_tokens.dart';

/// The Hollamuse iOS tab look: a sky-to-cyan wash at the top of a cool off-white page, white
/// rounded cards with a soft shadow, and blue as the one interactive colour. Health metrics keep
/// their own colours (steps green, heart red, sleep indigo) so a value is recognisable at a glance.
///
/// These four tabs are always light. They read [HmColors] directly instead of [OmiColors], which
/// follow the user's appearance setting.
abstract final class HmColors {
  static const page = Color(0xFFF4F7FB);
  static const washTop = Color(0xFFD4E7FF);
  static const washMid = Color(0xFFE2F5F6);
  static const card = Color(0xFFFFFFFF);
  static const primary = Color(0xFF2F7BF6);
  static const primarySoft = Color(0xFFE6F0FF);
  static const text = Color(0xFF0F1B2D);
  static const textSecondary = Color(0xFF5B6B80);
  static const textTertiary = Color(0xFF98A4B3);
  static const divider = Color(0xFFEDF1F6);
  static const track = Color(0xFFEFF2F6);
  static const success = Color(0xFF16B57F);
  static const warning = Color(0xFFFF9500);
  static const danger = Color(0xFFF0353F);

  static const steps = Color(0xFF16C784);
  static const calories = Color(0xFFFF4D4F);
  static const active = Color(0xFF2F6BFF);
  static const heart = Color(0xFFF0353F);
  static const sleep = Color(0xFF5B5BD6);
  static const oxygen = Color(0xFF14B8A6);
  static const hrv = Color(0xFFFF5A5F);
  static const bloodPressure = Color(0xFFFF9500);
  static const stress = Color(0xFF4C8DFF);
  static const mood = Color(0xFF22B8D6);

  static const sleepAwake = Color(0xFF2DD4E3);
  static const sleepRem = Color(0xFF4C8DFF);
  static const sleepLight = Color(0xFF8F86FF);
  static const sleepDeep = Color(0xFF4335D6);

  static const List<BoxShadow> cardShadow = [
    BoxShadow(color: Color(0x0F1B3A66), blurRadius: 24, offset: Offset(0, 8)),
  ];
}

abstract final class HmType {
  static const display = TextStyle(
    fontSize: 34,
    fontWeight: FontWeight.w700,
    color: HmColors.text,
    letterSpacing: -0.6,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static const pageTitle = TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: HmColors.text, height: 1.2);
  static const section = TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: HmColors.text);
  static const cardTitle = TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: HmColors.text);
  static const body = TextStyle(fontSize: 16, fontWeight: FontWeight.w400, color: HmColors.text);
  static const secondary = TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: HmColors.textSecondary);
  static const caption = TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: HmColors.textTertiary);
  static const unit = TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: HmColors.textSecondary);
}

/// Forces the light theme and palette for a tab page, whatever the app's appearance setting.
class HmLight extends StatelessWidget {
  const HmLight({super.key, required this.child});

  final Widget child;

  static final _theme = buildOmiTheme(brightness: Brightness.light);

  @override
  Widget build(BuildContext context) => Theme(data: _theme, child: child);
}

/// The page colour with the blue-to-cyan wash fading out below the header.
class HmBackground extends StatelessWidget {
  const HmBackground({super.key, required this.child, this.washHeight = 340});

  final Widget child;
  final double washHeight;

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          const Positioned.fill(child: ColoredBox(color: HmColors.page)),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: washHeight,
            child: const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomCenter,
                    colors: [HmColors.washTop, HmColors.washMid, Color(0x00F4F7FB)],
                    stops: [0, .55, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: -80,
            right: -60,
            width: 240,
            height: 240,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [Colors.white.withValues(alpha: .55), Colors.white.withValues(alpha: 0)]),
                ),
              ),
            ),
          ),
          Positioned.fill(child: child),
        ],
      );
}

/// A white rounded card. With [onTap] the whole card is one button.
class HmCard extends StatelessWidget {
  const HmCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(OmiSpacing.md),
    this.margin = const EdgeInsets.only(bottom: OmiSpacing.sm),
    this.color = HmColors.card,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color color;
  final String? semanticLabel;

  static const radius = BorderRadius.all(Radius.circular(20));

  @override
  Widget build(BuildContext context) {
    Widget content = Padding(padding: padding, child: child);
    if (onTap != null) {
      content = InkWell(onTap: onTap, borderRadius: radius, child: content);
    }
    return Semantics(
      button: onTap != null,
      label: semanticLabel,
      child: Padding(
        padding: margin,
        child: DecoratedBox(
          decoration: BoxDecoration(color: color, borderRadius: radius, boxShadow: HmColors.cardShadow),
          child: Material(type: MaterialType.transparency, borderRadius: radius, clipBehavior: Clip.antiAlias, child: content),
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
  const HmIconBadge({super.key, required this.icon, required this.color, this.size = 36, this.solid = false});

  final IconData icon;
  final Color color;
  final double size;
  final bool solid;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: solid ? color : color.withValues(alpha: .13),
          ),
          child: Icon(icon, size: size * .52, color: solid ? Colors.white : color),
        ),
      );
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
                    Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: HmColors.text)),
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
      if (index > 0) rows.add(const Divider(height: 1, thickness: 1, indent: 64, color: HmColors.divider));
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
    this.color = HmColors.primary,
    this.subtitle,
    this.value,
    this.valueColor,
    this.trailing,
    this.onTap,
    this.destructive = false,
    this.showChevron,
  });

  final String title;
  final IconData? icon;
  final Color color;
  final String? subtitle;
  final String? value;
  final Color? valueColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;
  final bool? showChevron;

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
                  HmIconBadge(icon: icon!, color: destructive ? HmColors.danger : color, size: 34),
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
                  const ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, size: 22, color: HmColors.textTertiary)),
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
  const HmPrimaryButton({super.key, required this.label, required this.onPressed, this.color = HmColors.primary});

  final String label;
  final VoidCallback? onPressed;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 50,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            disabledBackgroundColor: HmColors.track,
            shape: const StadiumBorder(),
            textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          child: Text(label),
        ),
      );
}

typedef HmTabItem = ({IconData icon, IconData selectedIcon, String label});

/// The floating capsule tab bar. The selected tab sits on a soft blue capsule with its label.
class HmBottomBar extends StatelessWidget {
  const HmBottomBar({super.key, required this.items, required this.selected, required this.onSelected});

  final List<HmTabItem> items;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final motion = OmiMotion.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(OmiSpacing.md, 6, OmiSpacing.md, bottom > 0 ? bottom - 6 : OmiSpacing.sm),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: HmColors.card,
          borderRadius: BorderRadius.all(Radius.circular(32)),
          boxShadow: [BoxShadow(color: Color(0x1A1B3A66), blurRadius: 28, offset: Offset(0, 10))],
        ),
        child: Padding(
          padding: const EdgeInsets.all(6),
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
                        height: 52,
                        decoration: BoxDecoration(
                          color: index == selected ? HmColors.primarySoft : Colors.transparent,
                          borderRadius: const BorderRadius.all(Radius.circular(26)),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              index == selected ? items[index].selectedIcon : items[index].icon,
                              size: 23,
                              color: index == selected ? HmColors.primary : HmColors.textSecondary,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              items[index].label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: index == selected ? FontWeight.w600 : FontWeight.w500,
                                color: index == selected ? HmColors.primary : HmColors.textSecondary,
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
    );
  }
}

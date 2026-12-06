import 'package:flutter/material.dart';

import 'package:omi/ui/omi_tokens.dart';

/// Hollamuse grouped surfaces and colours for iOS light and dark appearance.
abstract final class HmColors {
  static bool get _dark => identical(OmiColors.active, OmiPalette.dark);
  static Color get page => _dark ? const Color(0xFF0A0A0C) : const Color(0xFFF2F2F7);
  static Color get recordingPage => _dark ? const Color(0xFF161A22) : const Color(0xFFF0F0F5);
  static Color get recordingSelection => _dark ? const Color(0xFF73C9F2) : const Color(0xFF5BBCE9);
  static Color get recordingLink => _dark ? const Color(0xFF83CDF4) : const Color(0xFF086DA5);
  static Color get recordingPeak => _dark ? const Color(0xFFFFCF66) : const Color(0xFF8E5D03);
  static const recordingHeartTrace = Color(0xFFFFCC43);
  static Color get card => _dark ? const Color(0xFF1C1C1E) : Colors.white;
  static const primary = Color(0xFF0A78B8);
  static const primaryFill = Color(0xFF61BFF3);
  static const primaryInk = Color(0xFF052438);
  static Color get primarySoft => _dark ? const Color(0xFF173448) : const Color(0xFFD9F0FC);
  static Color get tabBar => _dark ? const Color(0xFF161618) : const Color(0xFFF9F9F9);
  static Color get text => _dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  static Color get textSecondary => _dark ? const Color(0xFF98989F) : const Color(0xFF6C6C70);
  static const textTertiary = Color(0xFF8E8E93);
  static Color get divider => _dark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E5EA);
  static Color get track => _dark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA);
  static const success = Color(0xFF16B57F);
  static const mint = Color(0xFF5BE4AC);
  static Color get methodologyInk => _dark ? mint : const Color(0xFF0D8A5A);
  static const warning = Color(0xFFFF9500);
  static const danger = Color(0xFFF0353F);
  static const scheduleSelected = Color(0xFFFFCC43);
  static const posterBackground = Color(0xFF1C1C1E);
  static const posterGradient = [Color(0x2E000000), Color(0x6B000000), Color(0xEB000000)];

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
    BoxShadow(color: Color(0x08000000), blurRadius: 2, offset: Offset(0, 1)),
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

/// The neutral iOS grouped page surface used behind inset white cards.
class HmBackground extends StatelessWidget {
  const HmBackground({super.key, required this.child, this.washHeight = 340});

  final Widget child;
  final double washHeight;

  @override
  Widget build(BuildContext context) => ColoredBox(color: HmColors.page, child: child);
}

/// A white rounded card. With [onTap] the whole card is one button.
class HmCard extends StatelessWidget {
  const HmCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(OmiSpacing.md),
    this.margin = const EdgeInsets.only(bottom: OmiSpacing.sm),
    this.color,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? color;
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
          decoration: BoxDecoration(
            color: color ?? HmColors.card,
            borderRadius: radius,
            border: Border.all(color: HmColors.divider, width: .5),
            boxShadow: HmColors.cardShadow,
          ),
          child: Material(
              type: MaterialType.transparency, borderRadius: radius, clipBehavior: Clip.antiAlias, child: content),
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
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: roundedSquare ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: roundedSquare ? OmiRadius.smAll : null,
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
    this.color = HmColors.primary,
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
  final Color color;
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
                    color: destructive ? HmColors.danger : color,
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
  const HmPrimaryButton({super.key, required this.label, required this.onPressed, this.color = HmColors.primaryFill});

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
            foregroundColor: HmColors.primaryInk,
            disabledBackgroundColor: HmColors.track,
            shape: const StadiumBorder(),
            textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          child: Text(label),
        ),
      );
}

typedef HmTabItem = ({IconData icon, IconData selectedIcon, String label});

/// Full-width iOS tab bar with a soft selected-tab capsule.
class HmBottomBar extends StatelessWidget {
  const HmBottomBar({super.key, required this.items, required this.selected, required this.onSelected});

  final List<HmTabItem> items;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final motion = OmiMotion.of(context);
    return Container(
      decoration: BoxDecoration(
        color: HmColors.tabBar,
        border: Border(top: BorderSide(color: HmColors.divider, width: .5)),
      ),
      padding: EdgeInsets.fromLTRB(OmiSpacing.md, 4, OmiSpacing.md, bottom),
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
    );
  }
}

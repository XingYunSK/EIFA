import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/omi_tokens.dart';
import 'package:omi/utils/l10n_extensions.dart';

/// The two-bubbles glyph (FontAwesome `comments`, regular weight) that marks Ask Omi everywhere it
/// appears, so every entry point reads as one family.
const FaIconData kAskOmiGlyph = FontAwesomeIcons.comments;

/// Height of the fade that dissolves list content just above the chat bar. Paint only.
const double kHomeBottomFadeHeight = 20;

/// Gap between the chat bar and the system inset (or the screen edge when there is none).
const double kHomeChatBarBottomGap = 8;

/// Height of Home's floating chat bar.
const double kHomeChatBarHeight = 62;

/// Space every Home-shell page leaves below its last row so it can scroll clear of the screen edge.
const double kHomeScrollEndPadding = 24;

/// Tracks whether the iOS [HmBottomBar] is currently mounted in `Scaffold.bottomNavigationBar`.
///
/// With extendBody, Scaffold reports the measured dock height as bottom padding.
/// On tabs laid out above the dock, the same padding is already zero.
class HomeBottomInsetScope extends InheritedWidget {
  const HomeBottomInsetScope({
    super.key,
    required this.bottomBarVisible,
    this.floatingBarVisible = true,
    required super.child,
  });

  final bool bottomBarVisible;
  final bool floatingBarVisible;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HomeBottomInsetScope>()?.bottomBarVisible ?? false;

  @override
  bool updateShouldNotify(HomeBottomInsetScope oldWidget) =>
      bottomBarVisible != oldWidget.bottomBarVisible || floatingBarVisible != oldWidget.floatingBarVisible;
}

/// The bottom inset the shell reserves for system chrome.
///
/// Read the dock's layout inset inside the Scaffold. Without a dock, preserve
/// the system inset even while the keyboard temporarily zeroes padding.
double homeBottomInset(BuildContext context) =>
    HomeBottomInsetScope.of(context) ? MediaQuery.paddingOf(context).bottom : MediaQuery.viewPaddingOf(context).bottom;

/// Distance from the bottom of the screen that a Home-shell page without the chat bar (Tasks)
/// clears: the system inset plus a little air.
double homeBottomClearance(BuildContext context) => homeBottomInset(context) + kHomeScrollEndPadding;

/// Offset from the bottom of the screen to the bottom edge of Home's chat bar.
double homeChatBarOffset(BuildContext context) => homeBottomInset(context) + kHomeChatBarBottomGap;

/// Distance from the bottom of the screen that Home content clears to stay out from under the
/// floating chat bar, with a little air above it.
double homeChatBarClearance(BuildContext context) {
  final shell = context.dependOnInheritedWidgetOfExactType<HomeBottomInsetScope>();
  if (shell?.floatingBarVisible == false) return homeBottomClearance(context);
  return homeChatBarOffset(context) + kHomeChatBarHeight + 20;
}

/// The backdrop behind Home's floating [Ask Omi | record] row: solid page colour from the screen
/// edge up through the row, fading out above it, so list content never shows between the chat bar
/// and the record button or around them. Paint only; a [Stack] child placed before the row.
class HomeChatBarBackdrop extends StatelessWidget {
  const HomeChatBarBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final solid = homeChatBarOffset(context) + kHomeChatBarHeight;
    final height = solid + kHomeBottomFadeHeight;
    final surface = defaultTargetPlatform == TargetPlatform.iOS ? HmColors.page : OmiColors.surface0;
    // Interpolate through transparent page-coloured pixels so light mode has no grey band.
    final fadeStart = surface.withValues(alpha: 0);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0.0, kHomeBottomFadeHeight / height, 1.0],
              colors: [fadeStart, surface, surface],
            ),
          ),
        ),
      ),
    );
  }
}

/// Centred "Ask anything" button in Home's bottom bar (#19854).
class HomeAskAnythingButton extends StatelessWidget {
  final VoidCallback? onTap;

  const HomeAskAnythingButton({super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    final label = context.l10n.askAnything;
    return Semantics(
      container: true,
      button: true,
      label: label,
      child: GestureDetector(
        key: const ValueKey('home_ask_omi_bar'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: kHomeChatBarHeight,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: OmiColors.surface1,
            borderRadius: OmiRadius.pillAll,
            border: Border.all(color: OmiColors.border, width: 1),
          ),
          child: Text(
            label,
            style: OmiType.subhead.copyWith(
              color: OmiColors.textPrimary,
              fontWeight: FontWeight.w500,
            ),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

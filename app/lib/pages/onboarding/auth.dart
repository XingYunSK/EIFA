import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:omi/services/auth/hollamuse_auth.dart';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';

import 'package:omi/branding/app_brand.dart';
import 'package:omi/pages/onboarding/widgets/onboarding_card.dart';
import 'package:omi/providers/auth_provider.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

class AuthComponent extends StatefulWidget {
  final VoidCallback onSignIn;

  const AuthComponent({super.key, required this.onSignIn});

  @override
  State<AuthComponent> createState() => _AuthComponentState();
}

class _AuthComponentState extends State<AuthComponent> {
  @override
  Widget build(BuildContext context) {
    return Consumer<AuthenticationProvider>(
      builder: (context, provider, child) {
        return OnboardingStep(
          card: OnboardingCard(
            padding: const EdgeInsets.fromLTRB(OmiSpacing.xxl, 26, OmiSpacing.xxl, OmiSpacing.xs),
            content: [
              // Loading indicator or spacing
              SizedBox(
                height: 20,
                child: provider.loading ? const Center(child: OmiSpinner(size: OmiSpinnerSize.small)) : null,
              ),

              // Title text
              Text(
                context.l10n.speakTranscribeSummarize,
                style: TextStyle(
                  color: OmiColors.textPrimary,
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  height: 1.2,
                  fontFamily: 'Manrope',
                ),
                textAlign: TextAlign.center,
              ),

              const SizedBox(height: 32),

              if (HollamuseAuth.enabled) ...[
                _HollamusePhoneLogin(provider: provider, onSignIn: widget.onSignIn),
                const SizedBox(height: 16),
              ],
              if (!provider.isLocalDevProfile &&
                  !(AppBrand.chinaRelease && const bool.fromEnvironment('HOLLAMUSE_SMS_ONLY')) &&
                  (Platform.isIOS || (Platform.isAndroid && !AppBrand.chinaRelease))) ...[
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: ElevatedButton(
                    onPressed: () {
                      OmiHaptics.selection();
                      provider.onAppleSignIn(widget.onSignIn);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: OmiColors.accent,
                      foregroundColor: OmiColors.onAccent,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const FaIcon(FontAwesomeIcons.apple, size: 24),
                        const SizedBox(width: 8),
                        Text(
                          context.l10n.signInWithApple,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'Manrope',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Google sign in button
              if (!AppBrand.chinaRelease && !provider.isLocalDevProfile)
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: ElevatedButton(
                    onPressed: () {
                      OmiHaptics.selection();
                      provider.onGoogleSignIn(widget.onSignIn);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: OmiColors.accent,
                      foregroundColor: OmiColors.onAccent,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const FaIcon(FontAwesomeIcons.google, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          context.l10n.signInWithGoogle,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, fontFamily: 'Manrope'),
                        ),
                      ],
                    ),
                  ),
                ),

              // Local development sign-in. Only rendered for a local_dev
              // build: community builds cannot complete a real OAuth flow,
              // because provider OAuth clients are bound to the official
              // bundle id and a community build is signed with a suffixed
              // one. Never shown in a production-family build.
              if (provider.isLocalDevProfile) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: OutlinedButton(
                    onPressed: () {
                      OmiHaptics.selection();
                      provider.onLocalDevSignIn(widget.onSignIn);
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: OmiColors.textPrimary,
                      side: BorderSide(color: OmiColors.textPrimary.withValues(alpha: 0.4)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                    ),
                    child: Text(
                      context.l10n.signInButton,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, fontFamily: 'Manrope'),
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 24),

              if (AppBrand.privacyUrl.isNotEmpty && AppBrand.termsUrl.isNotEmpty)
                RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: TextStyle(
                      color: OmiColors.textPrimary.withValues(alpha: 0.6),
                      fontSize: 11,
                      fontFamily: 'Manrope',
                    ),
                    children: [
                      TextSpan(text: context.l10n.byContinuingAgree),
                      TextSpan(
                        text: context.l10n.privacyPolicy,
                        style: const TextStyle(decoration: TextDecoration.underline),
                        recognizer: TapGestureRecognizer()..onTap = provider.openPrivacyPolicy,
                      ),
                      const TextSpan(text: ' & '),
                      TextSpan(
                        text: context.l10n.termsOfUse,
                        style: const TextStyle(decoration: TextDecoration.underline),
                        recognizer: TapGestureRecognizer()..onTap = provider.openTermsOfService,
                      ),
                      const TextSpan(text: '.'),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _HollamusePhoneLogin extends StatefulWidget {
  const _HollamusePhoneLogin({required this.provider, required this.onSignIn});
  final AuthenticationProvider provider;
  final VoidCallback onSignIn;

  @override
  State<_HollamusePhoneLogin> createState() => _HollamusePhoneLoginState();
}

class _HollamusePhoneLoginState extends State<_HollamusePhoneLogin> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  Timer? _timer;
  int _remaining = 0;
  bool _sending = false;
  bool _failed = false;

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _failed = false;
    });
    try {
      await HollamuseAuth.instance.sendCode(_phone.text);
      if (!mounted) return;
      _remaining = 60;
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        setState(() => _remaining--);
        if (_remaining == 0) timer.cancel();
      });
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = !widget.provider.loading && !_sending && RegExp(r'^1[3-9][0-9]{9}$').hasMatch(_phone.text);
    return AutofillGroup(
        child: Column(children: [
      TextField(
        controller: _phone,
        enabled: !_sending && !widget.provider.loading,
        decoration: InputDecoration(prefixText: '+86 ', labelText: context.l10n.phoneNumberHint),
        keyboardType: TextInputType.phone,
        autofillHints: const [AutofillHints.telephoneNumberNational],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(11)],
        onChanged: (_) => setState(() {
          _failed = false;
          _code.clear();
        }),
      ),
      TextField(
        controller: _code,
        enabled: !widget.provider.loading,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: context.l10n.phoneSetupStep2Title,
          errorText: _failed ? context.l10n.somethingWentWrong : null,
          suffixIcon: TextButton(
              onPressed: ready && _remaining == 0 ? _send : null,
              child: Text(_remaining > 0 ? '${_remaining}s' : context.l10n.chatAppsGetNewCode)),
        ),
      ),
      const SizedBox(height: 20),
      SizedBox(
          width: double.infinity,
          height: 56,
          child: FilledButton(
            onPressed: ready && _code.text.length == 6
                ? () {
                    FocusScope.of(context).unfocus();
                    widget.provider.onHollamuseSignIn(widget.onSignIn, phone: _phone.text, code: _code.text);
                  }
                : null,
            child: Text(context.l10n.signInButton),
          )),
    ]));
  }
}

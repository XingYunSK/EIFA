import 'dart:async';

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/onboarding/widgets/onboarding_card.dart';
import 'package:omi/providers/auth_provider.dart';

import 'package:omi/services/auth/hollamuse_auth.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

enum _LoginMode { sms, password }

class HollaMuseLogin extends StatefulWidget {
  const HollaMuseLogin({super.key, required this.onSignIn});
  final VoidCallback onSignIn;

  @override
  State<HollaMuseLogin> createState() => _HollaMuseLoginState();
}

class _HollaMuseLoginState extends State<HollaMuseLogin> {
  final phone = TextEditingController(),
      code = TextEditingController(),
      invite = TextEditingController(),
      identifier = TextEditingController(),
      password = TextEditingController();
  _LoginMode _mode = _LoginMode.sms;
  String? message;
  bool accepted = false, busy = false, _messageIsError = false, _showPassword = false, reset = false;
  int _resendSeconds = 0;
  Timer? timer;
  bool get _isZh => Localizations.localeOf(context).languageCode == 'zh';
  bool get _canSubmit =>
      accepted &&
      !busy &&
      (_mode == _LoginMode.sms
          ? phone.text.length == 11 && code.text.length == 6 && (!reset || password.text.length >= 10)
          : identifier.text.trim().length == 11 && password.text.length >= 10);
  void _switchMode(_LoginMode value) => setState(() {
        _mode = value;
        password.clear();
        reset = false;
        _showPassword = false;
        message = null;
      });
  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
      _messageIsError = false;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        _messageIsError = true;
        message = context.l10n.somethingWentWrong;
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _sendCode() async {
    await HollamuseAuth.instance.sendCode(phone.text);
    if (!mounted) return;
    message = _isZh ? '验证码已发送' : 'Verification code sent';
    _resendSeconds = 60;
    timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _resendSeconds--);
      if (_resendSeconds == 0) t.cancel();
    });
  }

  Future<void> _submit() async {
    if (!accepted) return;
    final sms = _mode == _LoginMode.sms;
    await context.read<AuthenticationProvider>().onHollamuseSignIn(widget.onSignIn,
        phone: sms ? phone.text : identifier.text.trim(),
        code: sms ? code.text : null,
        password: !sms || reset ? password.text : null,
        invite: sms ? invite.text.trim() : '');
  }

  @override
  void dispose() {
    timer?.cancel();
    for (final c in [phone, code, invite, identifier, password]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _buildModeTabs(BuildContext context) {
    final isZh = _isZh;
    Widget buildTab(_LoginMode tab, String label, {IconData? icon}) {
      final selected = _mode == tab;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: busy ? null : () => _switchMode(tab),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: selected ? OmiColors.accent : OmiColors.border,
                  width: selected ? 2 : 1,
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 15,
                    color: selected ? OmiColors.accent : OmiColors.textSecondary,
                  ),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: OmiType.footnote.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? OmiColors.accent : OmiColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        buildTab(_LoginMode.sms, isZh ? '验证码登录' : 'SMS'),
        buildTab(_LoginMode.password, isZh ? '密码登录' : 'Password'),
      ],
    );
  }

  Widget _buildPhoneAndCodeFields(AppLocalizations l10n, {bool showInvite = true}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: phone,
          enabled: !busy,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumberNational],
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(11)],
          onChanged: (_) => setState(() {
            code.clear();
          }),
          decoration: InputDecoration(labelText: l10n.phone),
        ),
        TextField(
          controller: code,
          enabled: !busy,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: l10n.smsVerificationCode,
            suffixIcon: TextButton(
              onPressed: busy || phone.text.trim().length != 11 || _resendSeconds > 0 ? null : () => _run(_sendCode),
              child: Text(_resendSeconds > 0 ? '${_resendSeconds}s' : l10n.getVerificationCode),
            ),
          ),
        ),
        if (showInvite)
          TextField(
            controller: invite,
            inputFormatters: [LengthLimitingTextInputFormatter(64)],
            enabled: !busy,
            decoration: InputDecoration(labelText: l10n.inviteCodeOptional),
          ),
      ],
    );
  }

  Widget _buildLegalBlock(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IgnorePointer(
          ignoring: busy,
          child: Opacity(
            opacity: busy ? 0.5 : 1,
            child: OmiCheckboxRow(
              label: l10n.acceptTermsAndPrivacy,
              value: accepted,
              onChanged: (v) {
                if (!busy) setState(() => accepted = v);
              },
            ),
          ),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: () => launchUrl(Uri.parse(AppBrand.termsUrl), mode: LaunchMode.externalApplication),
              child: Text(l10n.termsOfService),
            ),
            TextButton(
              onPressed: () => launchUrl(Uri.parse(AppBrand.privacyUrl), mode: LaunchMode.externalApplication),
              child: Text(l10n.privacyPolicy),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isZh = _isZh;

    return OnboardingStep(
      card: OnboardingCard(
        content: [
          Text(
            l10n.signInToBrand(AppBrand.name),
            style: OmiType.title1,
          ),
          _buildModeTabs(context),
          if (_mode == _LoginMode.sms) ...[
            _buildPhoneAndCodeFields(l10n),
            if (reset)
              TextField(
                  controller: password,
                  inputFormatters: [LengthLimitingTextInputFormatter(128)],
                  enabled: !busy,
                  obscureText: true,
                  autofillHints: const [AutofillHints.newPassword],
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(labelText: isZh ? '新密码（至少 10 位）' : 'New password (10+ characters)')),
            _buildLegalBlock(l10n),
          ] else ...[
            TextField(
              controller: identifier,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(11)],
              enabled: !busy,
              keyboardType: TextInputType.phone,
              autofillHints: const [AutofillHints.username],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: isZh ? '手机号' : 'Phone number',
              ),
            ),
            TextField(
              controller: password,
              inputFormatters: [LengthLimitingTextInputFormatter(128)],
              enabled: !busy,
              obscureText: !_showPassword,
              autofillHints: const [AutofillHints.password],
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (_canSubmit) _run(_submit);
              },
              decoration: InputDecoration(
                labelText: isZh ? '密码' : 'Password',
                suffixIcon: IconButton(
                  icon: Icon(_showPassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _showPassword = !_showPassword),
                ),
              ),
            ),
            _buildLegalBlock(l10n),
          ],
          if (message != null)
            Semantics(
              liveRegion: true,
              child: Text(
                message!,
                style: OmiType.footnote.copyWith(color: _messageIsError ? OmiColors.danger : OmiColors.textSecondary),
              ),
            ),
        ],
        footer: [
          OmiButton(
              label: reset ? (isZh ? '设置密码并登录' : 'Set password and sign in') : l10n.signInButton,
              expand: true,
              isLoading: busy,
              onPressed: _canSubmit ? () => _run(_submit) : null),
          if (_mode == _LoginMode.password)
            TextButton(
                onPressed: busy
                    ? null
                    : () {
                        _switchMode(_LoginMode.sms);
                        setState(() {
                          reset = true;
                          phone.text = identifier.text.trim();
                          code.clear();
                        });
                      },
                child: Text(isZh ? '设置或重置密码' : 'Set or reset password')),
          if (Platform.isIOS && !const bool.fromEnvironment('HOLLAMUSE_SMS_ONLY'))
            TextButton(
                onPressed: busy || !accepted
                    ? null
                    : () => _run(() => context.read<AuthenticationProvider>().onHollamuseSignIn(widget.onSignIn)),
                child: Text(l10n.signInWithApple)),
        ],
      ),
    );
  }
}

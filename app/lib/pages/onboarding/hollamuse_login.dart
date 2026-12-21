import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/onboarding/widgets/onboarding_card.dart';
import 'package:omi/providers/auth_provider.dart';
import 'package:omi/services/auth_service.dart';
import 'package:omi/services/hollamuse_session.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

enum _LoginMode { sms, password }

class HollaMuseLogin extends StatefulWidget {
  const HollaMuseLogin({super.key, required this.onSignIn, this.session});
  final VoidCallback onSignIn;
  final HollaMuseSession? session;
  @override
  State<HollaMuseLogin> createState() => _HollaMuseLoginState();
}

class _HollaMuseLoginState extends State<HollaMuseLogin> {
  late final session = widget.session ?? HollaMuseSession.instance;
  final phone = TextEditingController(),
      code = TextEditingController(),
      invite = TextEditingController(),
      identifier = TextEditingController(),
      password = TextEditingController();
  _LoginMode _mode = _LoginMode.sms;
  String? version, message;
  bool accepted = false, pending = false, busy = true, _messageIsError = false, _showPassword = false;
  Timer? _resendTimer;
  int _resendSeconds = 0;

  String? _bindFlowId;
  String? _bindBrowserCookie;
  String? _bindTermsVersion;
  Map<String, dynamic>? _bindProfile;

  bool get _isZh => Localizations.localeOf(context).languageCode.startsWith('zh');

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    pending = await session.saved() != null;
    if (!pending) {
      version = (await session.request('/api/auth/policy'))['terms_version'] as String;
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      busy = true;
      message = null;
      _messageIsError = false;
    });
    try {
      await work();
    } catch (error) {
      if (!mounted) return;
      _messageIsError = true;
      message = error is HollaMuseError
          ? error.message
          : pending
              ? context.l10n.loginServiceUnavailableRetry
              : context.l10n.networkErrorTryAgain;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _finishOmiSignIn() async {
    if (!mounted) return;
    try {
      await context.read<AuthenticationProvider>().onHollamuseSignIn(widget.onSignIn);
    } finally {
      pending = await session.saved() != null;
    }
  }

  Future<void> _submit() async {
    if (pending) {
      await _finishOmiSignIn();
      return;
    }
    if (_bindFlowId != null && _bindBrowserCookie != null) {
      await _submitPhoneBinding(confirmBinding: false);
      return;
    }
    if (_mode == _LoginMode.password) {
      final step = await session.passwordLogin(identifier.text.trim(), password.text);
      if (step.completed) {
        pending = true;
        await _finishOmiSignIn();
      } else {
        if (!mounted) return;
        setState(() {
          _bindFlowId = step.flowId;
          _bindBrowserCookie = step.browserCookie;
          _bindProfile = step.wechatProfile;
          _bindTermsVersion = step.termsVersion ?? version;
          _resendTimer?.cancel();
          _resendSeconds = 0;
          code.clear();
          message = _isZh ? '请先绑定手机号以完成登录' : 'Bind your phone number to finish signing in';
          _messageIsError = false;
        });
      }
      return;
    }
    await session.login(phone.text.trim(), code.text.trim(), version!, invite.text.trim());
    pending = true;
    await _finishOmiSignIn();
  }

  Future<String> _ensureTermsVersion() async {
    final existing = _bindTermsVersion ?? version;
    if (existing != null && existing.isNotEmpty) return existing;
    try {
      final fetched = (await session.request('/api/auth/policy'))['terms_version'] as String?;
      if (fetched != null && fetched.isNotEmpty) {
        version = fetched;
        _bindTermsVersion = fetched;
        return fetched;
      }
    } catch (_) {
      // Allow binding submission to proceed or surface backend error if policy fetch fails.
    }
    return '';
  }

  Future<void> _submitPhoneBinding({required bool confirmBinding}) async {
    final termsVer = await _ensureTermsVersion();
    try {
      await session.completePhoneFlow(
        flowId: _bindFlowId!,
        browserCookie: _bindBrowserCookie!,
        phone: phone.text.trim(),
        code: code.text.trim(),
        termsVersion: termsVer,
        confirmBinding: confirmBinding,
        invite: invite.text.trim(),
      );
      pending = true;
      _bindFlowId = null;
      _bindBrowserCookie = null;
      _bindProfile = null;
      _bindTermsVersion = null;
      await _finishOmiSignIn();
    } on HollaMuseError catch (error) {
      if (!confirmBinding && error.code == 'BIND_CONFIRM_REQUIRED' && mounted) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(_isZh ? '确认绑定已有账号' : 'Confirm account binding'),
            content: Text(error.message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(_isZh ? '取消' : 'Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(_isZh ? '确认绑定' : 'Confirm'),
              ),
            ],
          ),
        );
        if (confirmed == true) {
          await _submitPhoneBinding(confirmBinding: true);
        }
        return;
      }
      rethrow;
    }
  }

  Future<void> _sendCode() async {
    if (_bindFlowId != null && _bindBrowserCookie != null) {
      await session.sendBindPhoneSms(phone.text.trim(), _bindFlowId!, _bindBrowserCookie!);
      if (!mounted) return;
      _messageIsError = false;
      message = _isZh ? '验证码已发送' : 'Verification code sent';
      _startResendTimer(60);
      return;
    }
    final result = await session.request('/api/auth/mobile/sms/send', body: {'phone': phone.text.trim()});
    if (!mounted) return;
    _messageIsError = false;
    message = result['message'] as String? ?? (_isZh ? '验证码已发送' : 'Verification code sent');
    _startResendTimer(result['resend_after'] as int? ?? 60);
  }

  void _startResendTimer(int seconds) {
    _resendTimer?.cancel();
    _resendSeconds = seconds;
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _resendSeconds--);
      if (_resendSeconds <= 0) timer.cancel();
    });
  }

  void _switchMode(_LoginMode next) {
    if (busy || _mode == next) return;
    setState(() {
      _mode = next;
      message = null;
      _messageIsError = false;
    });
  }

  void _clearBindFlow() {
    setState(() {
      _bindFlowId = null;
      _bindBrowserCookie = null;
      _bindProfile = null;
      _bindTermsVersion = null;
      message = null;
      _messageIsError = false;
      code.clear();
      _resendTimer?.cancel();
      _resendSeconds = 0;
    });
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    phone.dispose();
    code.dispose();
    invite.dispose();
    identifier.dispose();
    password.dispose();
    super.dispose();
  }

  bool get _canSubmit {
    if (busy) return false;
    if (pending) return true;
    if (_bindFlowId != null) {
      return accepted && phone.text.trim().length == 11 && code.text.trim().length == 6;
    }
    if (_mode == _LoginMode.password) {
      return accepted && identifier.text.trim().isNotEmpty && password.text.isNotEmpty;
    }
    if (_mode == _LoginMode.sms) {
      return accepted && version != null && phone.text.trim().length == 11 && code.text.trim().length == 6;
    }
    return false;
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
          onChanged: (_) => setState(() {}),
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
              onPressed: () => launchUrl(
                  Uri.parse(AppBrand.termsUrl.isEmpty ? '${AppBrand.website}legal/terms' : AppBrand.termsUrl),
                  mode: LaunchMode.externalApplication),
              child: Text(l10n.termsOfService),
            ),
            TextButton(
              onPressed: () => launchUrl(
                  Uri.parse(AppBrand.privacyUrl.isEmpty ? '${AppBrand.website}legal/privacy' : AppBrand.privacyUrl),
                  mode: LaunchMode.externalApplication),
              child: Text(l10n.privacyPolicy),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBindProfileBanner() {
    final profile = _bindProfile;
    if (profile == null) return const SizedBox.shrink();
    final name = (profile['name'] ?? profile['nickname']) as String?;
    final avatar = profile['avatar'] as String?;
    if ((name == null || name.isEmpty) && (avatar == null || avatar.isEmpty)) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: OmiColors.surface2,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          if (avatar != null && avatar.isNotEmpty)
            CircleAvatar(radius: 16, backgroundImage: NetworkImage(avatar))
          else
            const CircleAvatar(radius: 16, child: Icon(CupertinoIcons.person_fill, size: 16)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              name ?? '',
              style: OmiType.callout.copyWith(fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isZh = _isZh;
    final isBindingPhone = !pending && _bindFlowId != null;

    return OnboardingStep(
      card: OnboardingCard(
        content: [
          Text(
            isBindingPhone ? (isZh ? '绑定手机号' : 'Bind Phone Number') : l10n.signInToBrand(l10n.appTitle),
            style: OmiType.title1,
          ),
          if (pending)
            Text(l10n.phoneVerifiedConnectService)
          else if (isBindingPhone) ...[
            _buildBindProfileBanner(),
            _buildPhoneAndCodeFields(l10n),
            _buildLegalBlock(l10n),
          ] else ...[
            _buildModeTabs(context),
            if (_mode == _LoginMode.sms) ...[
              _buildPhoneAndCodeFields(l10n),
              _buildLegalBlock(l10n),
            ] else ...[
              TextField(
                controller: identifier,
                enabled: !busy,
                keyboardType: TextInputType.text,
                autofillHints: const [AutofillHints.username, AutofillHints.email],
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: isZh ? '账号 / 手机号 / 邮箱' : 'Account / Phone / Email',
                ),
              ),
              TextField(
                controller: password,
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
          if (!pending && !isBindingPhone && _mode == _LoginMode.sms && version == null && !busy)
            TextButton(onPressed: () => _run(_load), child: Text(l10n.reloadSignInSettings)),
          OmiButton(
            label: pending
                ? l10n.connectRecordingService
                : isBindingPhone
                    ? (isZh ? '绑定并登录' : 'Bind & Sign In')
                    : l10n.signInButton,
            expand: true,
            isLoading: busy,
            onPressed: _canSubmit ? () => _run(_submit) : null,
          ),
          if (isBindingPhone)
            TextButton(
              onPressed: busy ? null : _clearBindFlow,
              child: Text(isZh ? '返回其他登录方式' : 'Back to sign in options'),
            ),
          if (pending)
            TextButton(
              onPressed: busy
                  ? null
                  : () => _run(() async {
                        await session.logout();
                        await AuthService.instance.signOut();
                        await _load();
                      }),
              child: Text(l10n.useAnotherPhoneNumber),
            ),
        ],
      ),
    );
  }
}

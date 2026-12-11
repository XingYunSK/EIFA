import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:omi/pages/onboarding/widgets/onboarding_card.dart';
import 'package:omi/providers/auth_provider.dart';
import 'package:omi/services/auth_service.dart';
import 'package:omi/services/hollamuse_session.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

class HollaMuseLogin extends StatefulWidget {
  const HollaMuseLogin({super.key, required this.onSignIn});
  final VoidCallback onSignIn;
  @override
  State<HollaMuseLogin> createState() => _HollaMuseLoginState();
}

class _HollaMuseLoginState extends State<HollaMuseLogin> {
  final session = HollaMuseSession.instance;
  final phone = TextEditingController(), code = TextEditingController(), invite = TextEditingController();
  String? version, message;
  bool accepted = false, pending = false, busy = true;
  Timer? _resendTimer;
  int _resendSeconds = 0;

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
    });
    try {
      await work();
    } catch (error) {
      message = error is HollaMuseError
          ? error.message
          : pending
              ? '账号已登录，暂时连不上录音服务。请重试。'
              : '连接失败，请检查网络后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _submit() async {
    if (!pending) {
      await session.login(phone.text.trim(), code.text.trim(), version!, invite.text.trim());
      pending = true;
    }
    if (!mounted) return;
    try {
      await context.read<AuthenticationProvider>().onHollaMuseSignIn(widget.onSignIn);
    } finally {
      pending = await session.saved() != null;
    }
  }

  Future<void> _sendCode() async {
    final result = await session.request('/api/auth/mobile/sms/send', body: {'phone': phone.text});
    if (!mounted) return;
    message = result['message'] as String;
    final seconds = result['resend_after'] as int;
    _resendTimer?.cancel();
    _resendSeconds = seconds;
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _resendSeconds--);
      if (_resendSeconds <= 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    phone.dispose();
    code.dispose();
    invite.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OnboardingStep(
          card: OnboardingCard(content: [
        Text('登录 HollaMuse', style: OmiType.title1),
        if (pending)
          const Text('手机号已验证，继续连接录音服务。')
        else ...[
          TextField(
              controller: phone,
              enabled: !busy,
              keyboardType: TextInputType.phone,
              autofillHints: const [AutofillHints.telephoneNumberNational],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(11)],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: context.l10n.phone)),
          TextField(
              controller: code,
              enabled: !busy,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                  labelText: '短信验证码',
                  suffixIcon: TextButton(
                      onPressed: busy || phone.text.length != 11 || _resendSeconds > 0 ? null : () => _run(_sendCode),
                      child: Text(_resendSeconds > 0 ? '${_resendSeconds}s' : '获取验证码')))),
          TextField(controller: invite, enabled: !busy, decoration: const InputDecoration(labelText: '邀请码（选填）')),
          CheckboxListTile(
              value: accepted,
              onChanged: busy ? null : (v) => setState(() => accepted = v ?? false),
              title: const Text('我已阅读并同意用户协议和隐私政策')),
          Wrap(children: [
            TextButton(
                onPressed: () => launchUrl(HollaMuseSession.origin.resolve('/legal/terms')),
                child: Text(context.l10n.termsOfService)),
            TextButton(
                onPressed: () => launchUrl(HollaMuseSession.origin.resolve('/legal/privacy')),
                child: Text(context.l10n.privacyPolicy)),
          ]),
        ],
        if (message != null) Text(message!, semanticsLabel: message),
      ], footer: [
        if (!pending && version == null && !busy)
          TextButton(onPressed: () => _run(_load), child: const Text('重新加载登录设置')),
        OmiButton(
            label: pending ? '连接录音服务' : context.l10n.signInButton,
            expand: true,
            isLoading: busy,
            onPressed:
                busy || (!pending && (!accepted || version == null || phone.text.length != 11 || code.text.length != 6))
                    ? null
                    : () => _run(_submit)),
        if (pending)
          TextButton(
              onPressed: busy
                  ? null
                  : () => _run(() async {
                        await AuthService.instance.signOut();
                        await _load();
                      }),
              child: const Text('使用其他手机号')),
      ]));
}

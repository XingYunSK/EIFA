import 'package:flutter/material.dart';
import 'package:omi/backend/http/api/ip_card_api.dart';
import 'package:omi/pages/ip_card/ip_card_poster_sheet.dart';
import 'package:omi/pages/ip_card/ip_card_preview_view.dart';
import 'package:omi/pages/ip_card/ip_card_theme.dart';

class IpCardPage extends StatefulWidget {
  const IpCardPage({super.key});

  @override
  State<IpCardPage> createState() => _IpCardPageState();
}

class _IpCardPageState extends State<IpCardPage> {
  IpCardEnvelope? _envelope;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  bool _previewMode = false;
  String _previewScope = 'public'; // 'public' | 'circle'
  bool _manualStarted = false;

  final _blacklistController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _blacklistController.dispose();
    super.dispose();
  }

  void _toast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? IpCardTheme.dangerInk : IpCardTheme.inkPrimary,
      ),
    );
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final env = await IpCardApi.fetchCard();
      if (!mounted) return;
      setState(() {
        _envelope = env;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _generate({required String mode}) async {
    setState(() => _busy = true);
    try {
      final env = await IpCardApi.generate(mode: mode);
      if (!mounted) return;
      setState(() {
        _envelope = env;
        _manualStarted = true;
      });
      _toast(switch (mode) {
        'refresh' => '已为你提名最新素材，请在收件箱查看',
        'regenerate' => '已按 V1.5 杂志标准重新生成草稿',
        _ => '已生成名片草稿，请审核后发布',
      });
    } on IpCardApiException catch (e) {
      if (e.code == 'no_ip_card_evidence') {
        _toast('还没有足够的记忆或 Wiki 素材，可以先手动填写', isError: true);
      } else {
        _toast('生成失败：${e.code}', isError: true);
      }
    } catch (e) {
      _toast('生成失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _patch(Map<String, dynamic> patch, {String? successToast}) async {
    setState(() => _busy = true);
    try {
      final env = await IpCardApi.patchCard(patch);
      if (!mounted) return;
      setState(() => _envelope = env);
      if (successToast != null) _toast(successToast);
    } on IpCardApiException catch (e) {
      final msg = switch (e.code) {
        'invalid_handle_format' => '短地址格式需为 3–32 位字母/数字/下划线/短横线，且以字母或数字开头',
        'reserved_handle' => '该短地址为系统保留词，请换一个',
        _ => '保存失败：${e.code}',
      };
      _toast(msg, isError: true);
    } catch (e) {
      _toast('保存失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleInbox(String id, String action) async {
    setState(() => _busy = true);
    try {
      final env = await IpCardApi.handleInboxSuggestion(id, action);
      if (!mounted) return;
      setState(() => _envelope = env);
      _toast(action == 'accept' ? '已采纳到名片' : '已忽略该提名');
    } catch (e) {
      _toast('操作失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _publish({bool allowSoftWarnings = false}) async {
    final env = _envelope;
    if (env == null) return;
    setState(() => _busy = true);
    try {
      final updated = await IpCardApi.publish(
        handle: env.draft.handle,
        allowSoftWarnings: allowSoftWarnings,
      );
      if (!mounted) return;
      setState(() => _envelope = updated);
      _toast('已发布！可通过右上角分享链接或导出海报');
    } on IpCardPublishException catch (e) {
      if (!mounted) return;
      await _showPrivacyDialog(e);
    } on IpCardApiException catch (e) {
      final msg = switch (e.code) {
        'handle_already_taken' => '这个短地址已被占用，请换一个再试',
        'invalid_handle_format' => '短地址格式不正确',
        'reserved_handle' => '该短地址为系统保留词',
        _ => '发布失败：${e.code}',
      };
      _toast(msg, isError: true);
    } catch (e) {
      _toast('发布失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unpublish() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: IpCardTheme.cardBg,
        title: const Text('下线公开名片？', style: TextStyle(color: IpCardTheme.inkPrimary)),
        content: const Text(
          '下线后，公开链接与扫码链接将立刻返回 404，草稿内容会安全保留。',
          style: TextStyle(color: IpCardTheme.inkSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: IpCardTheme.dangerInk),
            child: const Text('确认下线'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => _busy = true);
    try {
      final updated = await IpCardApi.unpublish();
      if (!mounted) return;
      setState(() => _envelope = updated);
      _toast('名片已下线');
    } catch (e) {
      _toast('下线失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<IpCardEnvelope?> _rotateToken() async {
    try {
      final updated = await IpCardApi.rotateCircleToken();
      if (mounted) setState(() => _envelope = updated);
      return updated;
    } catch (e) {
      _toast('重置失败：$e', isError: true);
      return null;
    }
  }

  Future<void> _showPrivacyDialog(IpCardPublishException err) async {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: IpCardTheme.cardBg,
        title: Text(
          err.isBlocked ? '检测到敏感信息，已拦截发布' : '发布前请确认以下提示',
          style: const TextStyle(color: IpCardTheme.inkPrimary, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                err.isBlocked
                    ? '以下内容命中了隐私黑名单或敏感信息规则，请修改或设为「隐藏」后再发布。'
                    : '以下条目包含具体金额或偏纪要口吻，建议确认无误后再公开。',
                style: IpCardTheme.body(size: 13),
              ),
              const SizedBox(height: 12),
              for (final v in err.violations)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: v.isBlocker ? IpCardTheme.dangerBg : IpCardTheme.warnBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        v.message,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: v.isBlocker ? IpCardTheme.dangerInk : IpCardTheme.warnInk,
                        ),
                      ),
                      if (v.matched.isNotEmpty)
                        Text('命中：「${v.matched}」', style: IpCardTheme.body(size: 11.5)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('返回修改')),
          if (!err.isBlocked)
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: IpCardTheme.inkPrimary,
                foregroundColor: IpCardTheme.paperBg,
              ),
              child: const Text('确认继续发布'),
            ),
        ],
      ),
    );
    if (proceed == true) {
      await _publish(allowSoftWarnings: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final env = _envelope;
    return Theme(
      data: Theme.of(context).copyWith(
        scaffoldBackgroundColor: IpCardTheme.paperBg,
        appBarTheme: const AppBarTheme(
          backgroundColor: IpCardTheme.paperBg,
          foregroundColor: IpCardTheme.inkPrimary,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
      ),
      child: Scaffold(
        backgroundColor: IpCardTheme.paperBg,
        appBar: AppBar(
          title: Text('我的名片', style: IpCardTheme.displaySerif(size: 20)),
          actions: [
            if (env != null && (env.exists || _manualStarted || env.draft.hasContent))
              TextButton.icon(
                onPressed: () => IpCardPosterSheet.show(
                  context,
                  envelope: env,
                  onRotateToken: _rotateToken,
                ),
                icon: const Icon(Icons.ios_share_rounded, size: 16),
                label: const Text('分享', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                style: TextButton.styleFrom(foregroundColor: IpCardTheme.inkPrimary),
              ),
            const SizedBox(width: 6),
          ],
        ),
        body: _buildBody(env),
      ),
    );
  }

  Widget _buildBody(IpCardEnvelope? env) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: IpCardTheme.inkPrimary));
    }
    if (_error != null || env == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('加载名片失败', style: IpCardTheme.displaySerif(size: 18)),
              const SizedBox(height: 8),
              Text(_error ?? '', style: IpCardTheme.body(size: 13), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _load,
                style: ElevatedButton.styleFrom(backgroundColor: IpCardTheme.inkPrimary, foregroundColor: Colors.white),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    if (!env.exists && !env.draft.hasContent && !_manualStarted) {
      return _buildColdStart(env);
    }

    return Column(
      children: [
        _buildTopModeBar(),
        Expanded(
          child: _previewMode
              ? SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 8, bottom: 24),
                  child: Column(
                    children: [
                      _buildPreviewScopeToggle(),
                      const SizedBox(height: 8),
                      IpCardPreviewView(
                        draft: env.draft,
                        qrMatrix: _previewScope == 'circle' ? env.circleQrMatrix : env.publicQrMatrix,
                        scope: _previewScope,
                      ),
                    ],
                  ),
                )
              : _buildEditor(env),
        ),
      ],
    );
  }

  Widget _buildColdStart(IpCardEnvelope env) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 36, 24, 48),
      child: Container(
        decoration: IpCardTheme.bentoCard(radius: 22),
        padding: const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('LIVING IDENTITY', style: IpCardTheme.labelUpper()),
            const SizedBox(height: 12),
            Text('让你的真实经历\n自动长成一张名片', style: IpCardTheme.displaySerif(size: 28)),
            const SizedBox(height: 12),
            Text(
              '我们会从你的长期记忆、个人 Wiki 和高分观点中自动脱敏起草一份初版名片。所有内容都必须经过你审核，才会生成公开 H5 与海报。',
              style: IpCardTheme.body(size: 14),
            ),
            const SizedBox(height: 18),
            _coldStartBullet(Icons.shield_outlined, '私密草稿与公开快照硬隔离，默认排除他人信息'),
            const SizedBox(height: 8),
            _coldStartBullet(Icons.qr_code_2_rounded, '同一张名片支持「公开版」与「线下扫码解锁版」'),
            const SizedBox(height: 8),
            _coldStartBullet(Icons.auto_stories_outlined, '一键导出极简浅色杂志风 H5 与 3:4 小红书海报'),
            const SizedBox(height: 26),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _busy ? null : () => _generate(mode: 'initial'),
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text(_busy ? '正在提炼你的 IP 名片…' : '从我的记忆生成名片'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: IpCardTheme.inkPrimary,
                  foregroundColor: IpCardTheme.paperBg,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: _busy ? null : () => setState(() => _manualStarted = true),
                style: TextButton.styleFrom(foregroundColor: IpCardTheme.inkSecondary),
                child: const Text('先手动填写'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _coldStartBullet(IconData icon, String text) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: IpCardTheme.inkPrimary),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: IpCardTheme.body(size: 13))),
        ],
      );

  Widget _buildTopModeBar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: IpCardTheme.pillBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              _modeTab('编辑审核', !_previewMode, () => setState(() => _previewMode = false)),
              _modeTab('预览名片', _previewMode, () => setState(() => _previewMode = true)),
            ],
          ),
        ),
      );

  Widget _modeTab(String label, bool active, VoidCallback onTap) => Expanded(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
              color: active ? IpCardTheme.cardBg : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? IpCardTheme.inkPrimary : IpCardTheme.inkSecondary,
              ),
            ),
          ),
        ),
      );

  Widget _buildPreviewScopeToggle() => Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
        child: Row(
          children: [
            Text('当前视角：', style: IpCardTheme.body(size: 12, color: IpCardTheme.inkMuted)),
            ChoiceChip(
              label: const Text('全网公开视角'),
              selected: _previewScope == 'public',
              onSelected: (_) => setState(() => _previewScope = 'public'),
              selectedColor: IpCardTheme.inkPrimary,
              labelStyle: TextStyle(
                fontSize: 11.5,
                color: _previewScope == 'public' ? IpCardTheme.paperBg : IpCardTheme.inkPrimary,
              ),
              backgroundColor: IpCardTheme.cardBg,
              side: const BorderSide(color: IpCardTheme.hairline),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('线下扫码视角'),
              selected: _previewScope == 'circle',
              onSelected: (_) => setState(() => _previewScope = 'circle'),
              selectedColor: IpCardTheme.inkPrimary,
              labelStyle: TextStyle(
                fontSize: 11.5,
                color: _previewScope == 'circle' ? IpCardTheme.paperBg : IpCardTheme.inkPrimary,
              ),
              backgroundColor: IpCardTheme.cardBg,
              side: const BorderSide(color: IpCardTheme.hairline),
            ),
          ],
        ),
      );

  Widget _buildEditor(IpCardEnvelope env) {
    final draft = env.draft;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
      children: [
        _buildPublishCard(env),
        if (draft.inboxSuggestions.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildInboxCard(draft.inboxSuggestions),
        ],
        const SizedBox(height: 18),
        _buildIdentitySection(draft),
        const SizedBox(height: 18),
        _buildSpecialtiesSection(draft),
        const SizedBox(height: 18),
        _buildExperiencesSection(draft),
        const SizedBox(height: 18),
        _buildOpinionsSection(draft),
        const SizedBox(height: 18),
        _buildActivitiesSection(draft),
        const SizedBox(height: 18),
        _buildBeyondWorkSection(draft),
        const SizedBox(height: 18),
        _buildTopicsSection(draft),
        const SizedBox(height: 18),
        _buildBlacklistSection(draft),
      ],
    );
  }

  Widget _buildPublishCard(IpCardEnvelope env) {
    final draft = env.draft;
    return Container(
      decoration: IpCardTheme.bentoCard(radius: 16),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: draft.isPublished ? IpCardTheme.successBg : IpCardTheme.pillBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  draft.isPublished ? '已发布 · v${draft.publishedVersion}' : '草稿未发布',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: draft.isPublished ? IpCardTheme.successInk : IpCardTheme.inkSecondary,
                  ),
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _busy ? null : _confirmRegenerate,
                icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                label: Text(draft.hasContent ? '重新深度生成' : 'AI 生成', style: const TextStyle(fontSize: 12.5)),
                style: TextButton.styleFrom(foregroundColor: IpCardTheme.inkPrimary),
              ),
              if (draft.hasContent)
                TextButton(
                  onPressed: _busy ? null : () => _generate(mode: 'refresh'),
                  style: TextButton.styleFrom(foregroundColor: IpCardTheme.inkSecondary, visualDensity: VisualDensity.compact),
                  child: const Text('挖新提名', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: () => _editHandle(draft.handle),
            child: Row(
              children: [
                Text('/u/${draft.handle}', style: IpCardTheme.body(size: 14, color: IpCardTheme.inkPrimary, weight: FontWeight.w600)),
                const SizedBox(width: 6),
                const Icon(Icons.edit_outlined, size: 14, color: IpCardTheme.inkMuted),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: _busy ? null : () => _publish(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: IpCardTheme.inkPrimary,
                    foregroundColor: IpCardTheme.paperBg,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: Text(draft.isPublished ? '更新发布' : '审核并发布', style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
              if (draft.isPublished) ...[
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: _busy ? null : _unpublish,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: IpCardTheme.dangerInk,
                    side: const BorderSide(color: IpCardTheme.hairline),
                    padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('下线'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInboxCard(List<IpCardInboxSuggestion> suggestions) => Container(
        decoration: IpCardTheme.bentoCard(radius: 16, color: const Color(0xFFFDFBF6)),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('IP 更新收件箱 (${suggestions.length})', style: IpCardTheme.sectionTitle()),
            const SizedBox(height: 4),
            Text('新内容不会自动改动线上名片，确认后再采纳', style: IpCardTheme.body(size: 12, color: IpCardTheme.inkMuted)),
            const SizedBox(height: 12),
            for (final s in suggestions) ...[
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: IpCardTheme.bentoCard(radius: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.reason, style: IpCardTheme.body(size: 11, color: IpCardTheme.inkMuted)),
                    const SizedBox(height: 4),
                    Text(s.previewText, style: IpCardTheme.body(size: 13.5, color: IpCardTheme.inkPrimary, weight: FontWeight.w500)),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: _busy ? null : () => _handleInbox(s.id, 'dismiss'),
                          child: const Text('忽略', style: TextStyle(fontSize: 12, color: IpCardTheme.inkMuted)),
                        ),
                        const SizedBox(width: 6),
                        ElevatedButton(
                          onPressed: _busy ? null : () => _handleInbox(s.id, 'accept'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: IpCardTheme.inkPrimary,
                            foregroundColor: IpCardTheme.paperBg,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          ),
                          child: const Text('加入名片', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );

  Widget _buildIdentitySection(IpCardDraft draft) {
    final ident = draft.identity;
    return _sectionCard(
      num: '00',
      title: '基础人设',
      onAdd: () => _editIdentity(ident),
      addLabel: '编辑',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (ident.domainKicker.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(ident.domainKicker.toUpperCase(), style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: IpCardTheme.gold, letterSpacing: 1.2)),
            ),
          Text(ident.displayName.isEmpty ? '点击编辑填写昵称' : ident.displayName, style: IpCardTheme.displaySerif(size: 22)),
          if (ident.roleHeadline.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(ident.roleHeadline, style: IpCardTheme.body(size: 13, color: IpCardTheme.inkSecondary)),
          ],
          if (ident.tagline.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(ident.tagline, style: IpCardTheme.quoteSerif(size: 15.5)),
          ],
          if (ident.bioParagraphs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('关于我（${ident.bioParagraphs.length} 段）：${ident.bioParagraphs.first}',
                style: IpCardTheme.body(size: 12.5, color: IpCardTheme.inkSecondary), maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
          if (ident.keyMetrics.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final m in ident.keyMetrics)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: IpCardTheme.goldSoft, borderRadius: BorderRadius.circular(10)),
                    child: Text('${m.value} · ${m.label}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: IpCardTheme.gold)),
                  ),
              ],
            ),
          ],
          if (ident.taglineCandidates.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('AI 推荐定位（点选切换）：', style: IpCardTheme.body(size: 11.5, color: IpCardTheme.inkMuted)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in ident.taglineCandidates)
                  GestureDetector(
                    onTap: () => _patch({'identity': ident.copyWith(tagline: c).toJson()}),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: ident.tagline == c ? IpCardTheme.inkPrimary : IpCardTheme.pillBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        c,
                        style: TextStyle(
                          fontSize: 12,
                          color: ident.tagline == c ? IpCardTheme.paperBg : IpCardTheme.inkPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (ident.city.isNotEmpty || ident.nowFocus.isNotEmpty || ident.lookingFor.isNotEmpty) ...[
            const SizedBox(height: 10),
            if (ident.city.isNotEmpty) Text('城市：${ident.city}', style: IpCardTheme.body(size: 12.5)),
            if (ident.nowFocus.isNotEmpty) Text('最近在忙：${ident.nowFocus}', style: IpCardTheme.body(size: 12.5)),
            if (ident.lookingFor.isNotEmpty) Text('正在寻找：${ident.lookingFor}', style: IpCardTheme.body(size: 12.5)),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Text('社交方式', style: IpCardTheme.body(size: 12, color: IpCardTheme.inkMuted, weight: FontWeight.w600)),
              const Spacer(),
              TextButton.icon(
                onPressed: () => _editSocialLink(ident, null),
                icon: const Icon(Icons.add_rounded, size: 15),
                label: const Text('添加', style: TextStyle(fontSize: 12)),
                style: TextButton.styleFrom(foregroundColor: IpCardTheme.inkPrimary),
              ),
            ],
          ),
          for (final link in ident.socialLinks)
            _itemRow(
              title: '${IpCardTheme.platformLabel(link.platform)} · ${link.label.isNotEmpty ? link.label : link.value}',
              subtitle: link.value,
              visibility: link.visibility,
              riskFlags: const [],
              onToggleVisibility: () {
                final updatedLinks = ident.socialLinks
                    .map((l) => l.id == link.id ? l.copyWith(visibility: IpCardTheme.nextVisibility(l.visibility)) : l)
                    .toList();
                _patch({'identity': ident.copyWith(socialLinks: updatedLinks).toJson()});
              },
              onEdit: () => _editSocialLink(ident, link),
              onDelete: () {
                final updatedLinks = ident.socialLinks.where((l) => l.id != link.id).toList();
                _patch({'identity': ident.copyWith(socialLinks: updatedLinks).toJson()});
              },
            ),
        ],
      ),
    );
  }

  Widget _buildSpecialtiesSection(IpCardDraft draft) => _sectionCard(
        num: '01',
        title: '特长与能力',
        onAdd: () => _editSpecialty(draft, null),
        child: draft.specialties.isEmpty
            ? Text('暂无特长条目，可点右上角添加。', style: IpCardTheme.body(size: 12.5, color: IpCardTheme.inkMuted))
            : Column(
                children: [
                  for (final item in draft.specialties)
                    _itemRow(
                      title: item.title,
                      subtitle: item.proof,
                      visibility: item.visibility,
                      riskFlags: item.riskFlags,
                      onToggleVisibility: () {
                        final list = draft.specialties
                            .map((i) => i.id == item.id ? i.copyWith(visibility: IpCardTheme.nextVisibility(i.visibility)) : i)
                            .toList();
                        _patch({'specialties': list.map((e) => e.toJson()).toList()});
                      },
                      onEdit: () => _editSpecialty(draft, item),
                      onDelete: () {
                        final list = draft.specialties.where((i) => i.id != item.id).toList();
                        _patch({'specialties': list.map((e) => e.toJson()).toList()});
                      },
                    ),
                ],
              ),
      );

  Widget _buildExperiencesSection(IpCardDraft draft) => _sectionCard(
        num: '02',
        title: '经历与项目',
        onAdd: () => _editExperience(draft, null),
        child: draft.experiences.isEmpty
            ? Text('暂无经历条目，可点右上角添加。', style: IpCardTheme.body(size: 12.5, color: IpCardTheme.inkMuted))
            : Column(
                children: [
                  for (final item in draft.experiences)
                    _itemRow(
                      title: item.title,
                      subtitle: [item.highlightResult, item.role, item.period, item.summary].where((e) => e.isNotEmpty).join(' · '),
                      visibility: item.visibility,
                      riskFlags: item.riskFlags,
                      onToggleVisibility: () {
                        final list = draft.experiences
                            .map((i) => i.id == item.id ? i.copyWith(visibility: IpCardTheme.nextVisibility(i.visibility)) : i)
                            .toList();
                        _patch({'experiences': list.map((e) => e.toJson()).toList()});
                      },
                      onEdit: () => _editExperience(draft, item),
                      onDelete: () {
                        final list = draft.experiences.where((i) => i.id != item.id).toList();
                        _patch({'experiences': list.map((e) => e.toJson()).toList()});
                      },
                    ),
                ],
              ),
      );

  Widget _buildOpinionsSection(IpCardDraft draft) => _sectionCard(
        num: '03',
        title: '观点与金句',
        onAdd: () => _editOpinion(draft, null),
        child: draft.opinions.isEmpty
            ? Text('暂无观点金句，可点右上角添加。', style: IpCardTheme.body(size: 12.5, color: IpCardTheme.inkMuted))
            : Column(
                children: [
                  for (final item in draft.opinions)
                    _itemRow(
                      title: item.headline.isNotEmpty ? item.headline : '“${item.quote}”',
                      subtitle: [
                        if (item.topicTag.isNotEmpty) item.topicTag else IpCardTheme.angleLabel(item.angle),
                        if (item.headline.isNotEmpty) item.quote,
                        if (item.example.isNotEmpty) item.example else item.note,
                      ].where((e) => e.isNotEmpty).join(' · '),
                      visibility: item.visibility,
                      riskFlags: item.riskFlags,
                      onToggleVisibility: () {
                        final list = draft.opinions
                            .map((i) => i.id == item.id ? i.copyWith(visibility: IpCardTheme.nextVisibility(i.visibility)) : i)
                            .toList();
                        _patch({'opinions': list.map((e) => e.toJson()).toList()});
                      },
                      onEdit: () => _editOpinion(draft, item),
                      onDelete: () {
                        final list = draft.opinions.where((i) => i.id != item.id).toList();
                        _patch({'opinions': list.map((e) => e.toJson()).toList()});
                      },
                    ),
                ],
              ),
      );

  Widget _buildActivitiesSection(IpCardDraft draft) => _sectionCard(
        num: '04',
        title: '活动足迹',
        onAdd: () => _editActivity(draft, null),
        child: draft.activities.isEmpty
            ? Text('暂无活动足迹，可 10 秒手动补录参与过的沙龙/活动。', style: IpCardTheme.body(size: 12.5, color: IpCardTheme.inkMuted))
            : Column(
                children: [
                  for (final item in draft.activities)
                    _itemRow(
                      title: item.name,
                      subtitle: [item.date, item.city, item.role, item.takeaway].where((e) => e.isNotEmpty).join(' · '),
                      visibility: item.visibility,
                      riskFlags: item.riskFlags,
                      onToggleVisibility: () {
                        final list = draft.activities
                            .map((i) => i.id == item.id ? i.copyWith(visibility: IpCardTheme.nextVisibility(i.visibility)) : i)
                            .toList();
                        _patch({'activities': list.map((e) => e.toJson()).toList()});
                      },
                      onEdit: () => _editActivity(draft, item),
                      onDelete: () {
                        final list = draft.activities.where((i) => i.id != item.id).toList();
                        _patch({'activities': list.map((e) => e.toJson()).toList()});
                      },
                    ),
                ],
              ),
      );

  Widget _buildBeyondWorkSection(IpCardDraft draft) {
    final bw = draft.beyondWork;
    return _sectionCard(
      num: '05',
      title: '写在履历之外 & 价值观',
      onAdd: () => _editBeyondWork(bw),
      addLabel: '编辑',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _visibilityPill(bw.visibility, () {
            _patch({'beyond_work': bw.copyWith(visibility: IpCardTheme.nextVisibility(bw.visibility)).toJson()});
          }),
          const SizedBox(height: 8),
          if (bw.personaTags.isNotEmpty)
            Text(bw.personaTags.join(' · '), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: IpCardTheme.gold)),
          if (bw.motto.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(bw.motto, style: IpCardTheme.quoteSerif(size: 16)),
          ],
          if (bw.valueOrder.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '价值观：${bw.valueOrder.map((v) => v.name).join(' > ')}',
              style: IpCardTheme.body(size: 12.5),
            ),
          ],
          if (bw.traits.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final tr in bw.traits)
              Text('• ${tr.title}${tr.detail.isNotEmpty ? '：${tr.detail}' : ''}', style: IpCardTheme.body(size: 12.5)),
          ],
          if (bw.isEmpty) Text('暂未填写生活底色与价值观，点「重新深度生成」或手动编辑。', style: IpCardTheme.body(size: 12.5, color: IpCardTheme.inkMuted)),
        ],
      ),
    );
  }

  Widget _buildTopicsSection(IpCardDraft draft) => _sectionCard(
        num: '06',
        title: '可聊话题与边界',
        onAdd: () => _editTopics(draft.topics),
        addLabel: '编辑',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _visibilityPill(draft.topics.visibility, () {
              _patch({
                'topics': draft.topics.copyWith(visibility: IpCardTheme.nextVisibility(draft.topics.visibility)).toJson(),
              });
            }),
            const SizedBox(height: 8),
            if (draft.topics.openToTalk.isNotEmpty)
              Text('欢迎聊：${draft.topics.openToTalk.join('、')}', style: IpCardTheme.body(size: 13)),
            if (draft.topics.canHelp.isNotEmpty)
              Text('可以帮：${draft.topics.canHelp.join('、')}', style: IpCardTheme.body(size: 13)),
            if (draft.topics.notInterested.isNotEmpty)
              Text('暂不接待：${draft.topics.notInterested.join('、')}', style: IpCardTheme.body(size: 13, color: IpCardTheme.inkMuted)),
            if (draft.topics.isEmpty)
              Text('暂未填写话题标签', style: IpCardTheme.body(size: 12.5, color: IpCardTheme.inkMuted)),
          ],
        ),
      );

  Widget _buildBlacklistSection(IpCardDraft draft) => _sectionCard(
        num: '🔒',
        title: '隐私黑名单（永不提及）',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('填入现东家、家人或保密项目代号，系统会在 AI 提炼与发布前全链路拦截。', style: IpCardTheme.body(size: 12, color: IpCardTheme.inkMuted)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _blacklistController,
                    style: const TextStyle(fontSize: 13.5, color: IpCardTheme.inkPrimary),
                    decoration: InputDecoration(
                      hintText: '输入敏感词后点添加',
                      isDense: true,
                      filled: true,
                      fillColor: IpCardTheme.paperBg,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: IpCardTheme.hairline),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () {
                    final word = _blacklistController.text.trim();
                    if (word.isEmpty) return;
                    _blacklistController.clear();
                    _patch({'never_mention': [...draft.neverMention, word]}, successToast: '已加入黑名单');
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: IpCardTheme.inkPrimary,
                    foregroundColor: IpCardTheme.paperBg,
                    elevation: 0,
                  ),
                  child: const Text('添加'),
                ),
              ],
            ),
            if (draft.neverMention.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final w in draft.neverMention)
                    Chip(
                      label: Text(w, style: const TextStyle(fontSize: 12, color: IpCardTheme.inkPrimary)),
                      backgroundColor: IpCardTheme.pillBg,
                      side: BorderSide.none,
                      onDeleted: () => _patch({'never_mention': draft.neverMention.where((x) => x != w).toList()}),
                    ),
                ],
              ),
            ],
          ],
        ),
      );

  Widget _sectionCard({
    required String num,
    required String title,
    required Widget child,
    VoidCallback? onAdd,
    String addLabel = '添加',
  }) =>
      Container(
        decoration: IpCardTheme.bentoCard(radius: 16),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(num, style: IpCardTheme.sectionNum()),
                const SizedBox(width: 8),
                Text(title, style: IpCardTheme.sectionTitle()),
                const Spacer(),
                if (onAdd != null)
                  TextButton(
                    onPressed: onAdd,
                    style: TextButton.styleFrom(foregroundColor: IpCardTheme.inkPrimary),
                    child: Text(addLabel, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      );

  Widget _visibilityPill(String visibility, VoidCallback onTap) {
    final (bg, fg) = switch (visibility) {
      'public' => (IpCardTheme.successBg, IpCardTheme.successInk),
      'circle' => (const Color(0xFFECEFF4), const Color(0xFF284266)),
      _ => (IpCardTheme.pillBg, IpCardTheme.inkMuted),
    };
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
        child: Text(
          IpCardTheme.visibilityLabel(visibility),
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg),
        ),
      ),
    );
  }

  Widget _itemRow({
    required String title,
    required String subtitle,
    required String visibility,
    required List<String> riskFlags,
    required VoidCallback onToggleVisibility,
    required VoidCallback onEdit,
    required VoidCallback onDelete,
  }) =>
      Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: IpCardTheme.paperBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: riskFlags.isNotEmpty ? IpCardTheme.warnInk.withValues(alpha: 0.35) : IpCardTheme.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: IpCardTheme.body(size: 13.5, color: IpCardTheme.inkPrimary, weight: FontWeight.w600),
                  ),
                ),
                _visibilityPill(visibility, onToggleVisibility),
              ],
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(subtitle, style: IpCardTheme.body(size: 12.5)),
            ],
            if (riskFlags.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final f in riskFlags)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(color: IpCardTheme.warnBg, borderRadius: BorderRadius.circular(6)),
                      child: Text(
                        IpCardTheme.riskLabel(f),
                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: IpCardTheme.warnInk),
                      ),
                    ),
                ],
              ),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: onEdit,
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('编辑', style: TextStyle(fontSize: 12, color: IpCardTheme.inkSecondary)),
                ),
                TextButton(
                  onPressed: onDelete,
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('删除', style: TextStyle(fontSize: 12, color: IpCardTheme.dangerInk)),
                ),
              ],
            ),
          ],
        ),
      );

  // ---------------------------------------------------------------------------
  // Edit dialogs
  // ---------------------------------------------------------------------------

  Future<void> _confirmRegenerate() async {
    final draft = _envelope?.draft;
    if (draft == null || !draft.hasContent) {
      await _generate(mode: 'initial');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: IpCardTheme.cardBg,
        title: const Text('按 V1.5 杂志标准重新生成？', style: TextStyle(color: IpCardTheme.inkPrimary, fontSize: 17)),
        content: const Text(
          '会基于你的记忆、Wiki、每日总结和对话，用两阶段总编润色重新生成「关于我 / 3 个数字 / 核心观点 / 代表经历 / 履历之外与价值观」。你手动编辑锁定的条目会保留。',
          style: TextStyle(color: IpCardTheme.inkSecondary, fontSize: 13.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: IpCardTheme.inkPrimary, foregroundColor: Colors.white),
            child: const Text('立即生成'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _generate(mode: 'regenerate');
    }
  }

  Future<void> _editHandle(String current) async {
    final ctrl = TextEditingController(text: current);
    final res = await _openFormDialog('修改短地址', [_field('handle（3–32 位字母数字_-）', ctrl)]);
    if (res) {
      await _patch({'handle': ctrl.text.trim()}, successToast: '短地址已更新');
    }
  }

  Future<void> _editIdentity(IpCardIdentity current) async {
    final name = TextEditingController(text: current.displayName);
    final kicker = TextEditingController(text: current.domainKicker);
    final roleHeadline = TextEditingController(text: current.roleHeadline);
    final tagline = TextEditingController(text: current.tagline);
    final bio = TextEditingController(text: current.bioParagraphs.join('\n\n'));
    final city = TextEditingController(text: current.city);
    final nowFocus = TextEditingController(text: current.nowFocus);
    final looking = TextEditingController(text: current.lookingFor);
    final ok = await _openFormDialog('编辑基础人设与关于我', [
      _field('昵称', name),
      _field('领域眉标（如 AI HARDWARE · MEMORY）', kicker),
      _field('一句话身份背书', roleHeadline),
      _field('主定位（Tagline）', tagline, maxLines: 2),
      _field('关于我（空行分段）', bio, maxLines: 5),
      _field('常驻城市', city),
      _field('最近聚焦（NOW）', nowFocus, maxLines: 2),
      _field('正在寻找（LOOKING FOR）', looking, maxLines: 2),
    ]);
    if (ok) {
      final paras = bio.text
          .split(RegExp(r'\n\s*\n|\n'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .take(3)
          .toList();
      await _patch({
        'identity': current
            .copyWith(
              displayName: name.text.trim(),
              domainKicker: kicker.text.trim(),
              roleHeadline: roleHeadline.text.trim(),
              tagline: tagline.text.trim(),
              bioParagraphs: paras,
              city: city.text.trim(),
              nowFocus: nowFocus.text.trim(),
              lookingFor: looking.text.trim(),
            )
            .toJson(),
      });
    }
  }

  Future<void> _editSocialLink(IpCardIdentity ident, IpCardSocialLink? existing) async {
    var platform = existing?.platform ?? 'xiaohongshu';
    final label = TextEditingController(text: existing?.label ?? '');
    final value = TextEditingController(text: existing?.value ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: IpCardTheme.cardBg,
          title: Text(existing == null ? '添加联系方式' : '编辑联系方式', style: const TextStyle(color: IpCardTheme.inkPrimary)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: platform,
                  decoration: const InputDecoration(labelText: '平台'),
                  items: const [
                    DropdownMenuItem(value: 'xiaohongshu', child: Text('小红书')),
                    DropdownMenuItem(value: 'douyin', child: Text('抖音')),
                    DropdownMenuItem(value: 'wechat', child: Text('微信（建议设为仅扫码）')),
                    DropdownMenuItem(value: 'jike', child: Text('即刻')),
                    DropdownMenuItem(value: 'x', child: Text('X')),
                    DropdownMenuItem(value: 'github', child: Text('GitHub')),
                    DropdownMenuItem(value: 'website', child: Text('个人主页')),
                    DropdownMenuItem(value: 'email', child: Text('邮箱')),
                    DropdownMenuItem(value: 'other', child: Text('其他')),
                  ],
                  onChanged: (v) => setLocal(() => platform = v ?? 'other'),
                ),
                const SizedBox(height: 10),
                _field('展示名称', label),
                _field('账号或链接', value),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: IpCardTheme.inkPrimary, foregroundColor: Colors.white),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || (label.text.trim().isEmpty && value.text.trim().isEmpty)) return;
    final newItem = existing != null
        ? existing.copyWith(platform: platform, label: label.text.trim(), value: value.text.trim())
        : IpCardSocialLink(
            id: 'soc_${DateTime.now().microsecondsSinceEpoch}',
            platform: platform,
            label: label.text.trim(),
            value: value.text.trim(),
            visibility: platform == 'wechat' ? 'circle' : 'public',
          );
    final updated = existing != null
        ? ident.socialLinks.map((l) => l.id == existing.id ? newItem : l).toList()
        : [...ident.socialLinks, newItem];
    await _patch({'identity': ident.copyWith(socialLinks: updated).toJson()});
  }

  Future<void> _editSpecialty(IpCardDraft draft, IpCardSpecialty? existing) async {
    final title = TextEditingController(text: existing?.title ?? '');
    final proof = TextEditingController(text: existing?.proof ?? '');
    final ok = await _openFormDialog(existing == null ? '新增特长' : '编辑特长', [
      _field('能力短标题', title),
      _field('一句话实战证明', proof, maxLines: 3),
    ]);
    if (!ok || title.text.trim().isEmpty) return;
    final item = existing != null
        ? existing.copyWith(title: title.text.trim(), proof: proof.text.trim(), lockedByUser: true)
        : IpCardSpecialty(
            id: 'spc_${DateTime.now().microsecondsSinceEpoch}',
            title: title.text.trim(),
            proof: proof.text.trim(),
            lockedByUser: true,
          );
    final list = existing != null
        ? draft.specialties.map((i) => i.id == existing.id ? item : i).toList()
        : [...draft.specialties, item];
    await _patch({'specialties': list.map((e) => e.toJson()).toList()});
  }

  Future<void> _editExperience(IpCardDraft draft, IpCardExperience? existing) async {
    final title = TextEditingController(text: existing?.title ?? '');
    final role = TextEditingController(text: existing?.role ?? '');
    final period = TextEditingController(text: existing?.period ?? '');
    final highlightResult = TextEditingController(text: existing?.highlightResult ?? '');
    final summary = TextEditingController(text: existing?.summary ?? '');
    final link = TextEditingController(text: existing?.link ?? '');
    final ok = await _openFormDialog(existing == null ? '新增经历' : '编辑经历', [
      _field('项目或经历名称', title),
      _field('角色', role),
      _field('时间段（如 2025 – 至今）', period),
      _field('核心结果高亮（一句话）', highlightResult, maxLines: 2),
      _field('做了什么与关键判断', summary, maxLines: 3),
      _field('外链（可选）', link),
    ]);
    if (!ok || title.text.trim().isEmpty) return;
    final item = existing != null
        ? existing.copyWith(
            title: title.text.trim(),
            role: role.text.trim(),
            period: period.text.trim(),
            highlightResult: highlightResult.text.trim(),
            summary: summary.text.trim(),
            link: link.text.trim(),
            lockedByUser: true,
          )
        : IpCardExperience(
            id: 'exp_${DateTime.now().microsecondsSinceEpoch}',
            title: title.text.trim(),
            role: role.text.trim(),
            period: period.text.trim(),
            highlightResult: highlightResult.text.trim(),
            summary: summary.text.trim(),
            link: link.text.trim(),
            lockedByUser: true,
          );
    final list = existing != null
        ? draft.experiences.map((i) => i.id == existing.id ? item : i).toList()
        : [...draft.experiences, item];
    await _patch({'experiences': list.map((e) => e.toJson()).toList()});
  }

  Future<void> _editOpinion(IpCardDraft draft, IpCardOpinion? existing) async {
    final topicTag = TextEditingController(text: existing?.topicTag ?? '');
    final headline = TextEditingController(text: existing?.headline ?? '');
    final quote = TextEditingController(text: existing?.quote ?? '');
    final example = TextEditingController(text: existing?.example ?? '');
    var angle = existing?.angle ?? 'insight';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: IpCardTheme.cardBg,
          title: Text(existing == null ? '新增核心观点' : '编辑核心观点', style: const TextStyle(color: IpCardTheme.inkPrimary)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: angle,
                  decoration: const InputDecoration(labelText: '表达角度'),
                  items: const [
                    DropdownMenuItem(value: 'counter_intuitive', child: Text('反共识')),
                    DropdownMenuItem(value: 'playbook', child: Text('实战心法')),
                    DropdownMenuItem(value: 'case_study', child: Text('真实案例')),
                    DropdownMenuItem(value: 'pain_point', child: Text('痛点洞察')),
                    DropdownMenuItem(value: 'emotion_story', child: Text('经历感悟')),
                    DropdownMenuItem(value: 'insight', child: Text('观点')),
                  ],
                  onChanged: (v) => setLocal(() => angle = v ?? 'insight'),
                ),
                const SizedBox(height: 10),
                _field('主题标签（2–6字）', topicTag),
                _field('破题标题', headline, maxLines: 2),
                _field('核心判断金句', quote, maxLines: 2),
                _field('真实案例/场景展开', example, maxLines: 4),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: IpCardTheme.inkPrimary, foregroundColor: Colors.white),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || (headline.text.trim().isEmpty && quote.text.trim().isEmpty)) return;
    final item = existing != null
        ? existing.copyWith(
            topicTag: topicTag.text.trim(),
            headline: headline.text.trim(),
            quote: quote.text.trim(),
            example: example.text.trim(),
            angle: angle,
            lockedByUser: true,
          )
        : IpCardOpinion(
            id: 'opn_${DateTime.now().microsecondsSinceEpoch}',
            topicTag: topicTag.text.trim(),
            headline: headline.text.trim(),
            quote: quote.text.trim().isNotEmpty ? quote.text.trim() : headline.text.trim(),
            example: example.text.trim(),
            angle: angle,
            lockedByUser: true,
          );
    final list = existing != null
        ? draft.opinions.map((i) => i.id == existing.id ? item : i).toList()
        : [...draft.opinions, item];
    await _patch({'opinions': list.map((e) => e.toJson()).toList()});
  }

  Future<void> _editBeyondWork(IpCardBeyondWork current) async {
    final tags = TextEditingController(text: current.personaTags.join('，'));
    final motto = TextEditingController(text: current.motto);
    final values = TextEditingController(
      text: current.valueOrder.map((v) => v.keywords.isNotEmpty ? '${v.name}: ${v.keywords}' : v.name).join('\n'),
    );
    final ok = await _openFormDialog('编辑履历之外与价值观', [
      _field('人设标签（逗号分隔）', tags),
      _field('生活宣言（Motto）', motto, maxLines: 2),
      _field('价值观排序（每行一条：名称: 关键词）', values, maxLines: 5),
    ]);
    if (!ok) return;
    final parsedTags = tags.text.split(RegExp(r'[,，、]')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    final parsedValues = <IpCardValueOrder>[];
    for (final line in values.text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parts = trimmed.split(RegExp(r'[:：]'));
      parsedValues.add(IpCardValueOrder(name: parts.first.trim(), keywords: parts.length > 1 ? parts.sublist(1).join(':').trim() : ''));
    }
    await _patch({
      'beyond_work': current
          .copyWith(personaTags: parsedTags, motto: motto.text.trim(), valueOrder: parsedValues, lockedByUser: true)
          .toJson(),
    });
  }

  Future<void> _editActivity(IpCardDraft draft, IpCardActivity? existing) async {
    final name = TextEditingController(text: existing?.name ?? '');
    final date = TextEditingController(text: existing?.date ?? '');
    final city = TextEditingController(text: existing?.city ?? '');
    final organizer = TextEditingController(text: existing?.organizer ?? '');
    final role = TextEditingController(text: existing?.role ?? '参与者');
    final takeaway = TextEditingController(text: existing?.takeaway ?? '');
    final ok = await _openFormDialog(existing == null ? '记录活动足迹' : '编辑活动足迹', [
      _field('活动名称', name),
      _field('日期（YYYY-MM-DD）', date),
      _field('城市', city),
      _field('主办社区/方', organizer),
      _field('你的角色（参与者/分享者/组织者）', role),
      _field('一句话收获', takeaway, maxLines: 2),
    ]);
    if (!ok || name.text.trim().isEmpty) return;
    final item = existing != null
        ? existing.copyWith(
            name: name.text.trim(),
            date: date.text.trim(),
            city: city.text.trim(),
            organizer: organizer.text.trim(),
            role: role.text.trim(),
            takeaway: takeaway.text.trim(),
            lockedByUser: true,
          )
        : IpCardActivity(
            id: 'act_${DateTime.now().microsecondsSinceEpoch}',
            name: name.text.trim(),
            date: date.text.trim(),
            city: city.text.trim(),
            organizer: organizer.text.trim(),
            role: role.text.trim().isEmpty ? '参与者' : role.text.trim(),
            takeaway: takeaway.text.trim(),
            lockedByUser: true,
          );
    final list = existing != null
        ? draft.activities.map((i) => i.id == existing.id ? item : i).toList()
        : [...draft.activities, item];
    await _patch({'activities': list.map((e) => e.toJson()).toList()});
  }

  Future<void> _editTopics(IpCardTopics current) async {
    final open = TextEditingController(text: current.openToTalk.join('，'));
    final help = TextEditingController(text: current.canHelp.join('，'));
    final no = TextEditingController(text: current.notInterested.join('，'));
    final ok = await _openFormDialog('编辑可聊话题（逗号分隔）', [
      _field('欢迎找我聊', open, maxLines: 2),
      _field('我可以帮到你', help, maxLines: 2),
      _field('暂不接待', no, maxLines: 2),
    ]);
    if (!ok) return;
    List<String> split(String s) => s
        .split(RegExp(r'[,，、\n]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    await _patch({
      'topics': current
          .copyWith(
            openToTalk: split(open.text),
            canHelp: split(help.text),
            notInterested: split(no.text),
            lockedByUser: true,
          )
          .toJson(),
    });
  }

  Widget _field(String label, TextEditingController ctrl, {int maxLines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: ctrl,
          maxLines: maxLines,
          style: const TextStyle(fontSize: 13.5, color: IpCardTheme.inkPrimary),
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  Future<bool> _openFormDialog(String title, List<Widget> fields) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: IpCardTheme.cardBg,
        title: Text(title, style: const TextStyle(color: IpCardTheme.inkPrimary, fontSize: 17)),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: fields)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: IpCardTheme.inkPrimary, foregroundColor: Colors.white),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    return res == true;
  }
}

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:omi/backend/http/api/ip_card_api.dart';
import 'package:omi/pages/ip_card/ip_card_preview_view.dart';
import 'package:omi/pages/ip_card/ip_card_theme.dart';

class IpCardPosterSheet extends StatefulWidget {
  const IpCardPosterSheet({
    super.key,
    required this.envelope,
    required this.onRotateToken,
  });

  final IpCardEnvelope envelope;
  final Future<IpCardEnvelope?> Function() onRotateToken;

  static Future<void> show(
    BuildContext context, {
    required IpCardEnvelope envelope,
    required Future<IpCardEnvelope?> Function() onRotateToken,
  }) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: IpCardTheme.paperBg,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => IpCardPosterSheet(envelope: envelope, onRotateToken: onRotateToken),
      );

  @override
  State<IpCardPosterSheet> createState() => _IpCardPosterSheetState();
}

class _IpCardPosterSheetState extends State<IpCardPosterSheet> {
  final GlobalKey _posterKey = GlobalKey();
  late IpCardEnvelope _envelope;
  String _scope = 'public'; // 'public' | 'circle'
  bool _compactPoster = true; // true: 3:4 XHS cover, false: full long Bento
  bool _exporting = false;
  bool _rotating = false;

  @override
  void initState() {
    super.initState();
    _envelope = widget.envelope;
  }

  String get _activeUrl => _scope == 'circle' ? _envelope.circleUrl : _envelope.publicUrl;
  List<String> get _activeQr => _scope == 'circle' ? _envelope.circleQrMatrix : _envelope.publicQrMatrix;

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: _activeUrl));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_scope == 'circle' ? '已复制线下解锁链接' : '已复制公开名片链接')),
    );
  }

  Future<void> _openInBrowser() async {
    final uri = Uri.tryParse(_activeUrl);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _rotateToken() async {
    setState(() => _rotating = true);
    try {
      final updated = await widget.onRotateToken();
      if (updated != null && mounted) {
        setState(() => _envelope = updated);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已重置线下解锁码，旧二维码立即失效')),
        );
      }
    } finally {
      if (mounted) setState(() => _rotating = false);
    }
  }

  Future<void> _exportAndShare() async {
    setState(() => _exporting = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary = _posterKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;
      final bytes = byteData.buffer.asUint8List();
      final dir = await getTemporaryDirectory();
      final suffix = _compactPoster ? 'xhs_cover' : 'long_card';
      final file = File('${dir.path}/ip_card_${_envelope.draft.handle}_$suffix.png');
      await file.writeAsBytes(bytes, flush: true);
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: '${_envelope.draft.identity.displayName} 的个人名片',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isPublished = _envelope.draft.isPublished;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      minChildSize: 0.6,
      maxChildSize: 0.96,
      builder: (context, scrollController) => Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(color: IpCardTheme.hairline, borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
            child: Row(
              children: [
                Text('分享名片与海报', style: IpCardTheme.displaySerif(size: 20)),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, color: IpCardTheme.inkSecondary),
                ),
              ],
            ),
          ),
          if (!isPublished)
            Container(
              margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: IpCardTheme.warnBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: IpCardTheme.warnInk),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '名片尚未发布，他人扫码暂无法打开 H5，请先在编辑页点击「发布」。',
                      style: TextStyle(fontSize: 12, color: IpCardTheme.warnInk),
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                _chip('公开版', _scope == 'public', () => setState(() => _scope = 'public')),
                const SizedBox(width: 8),
                _chip('线下解锁版', _scope == 'circle', () => setState(() => _scope = 'circle')),
                const Spacer(),
                _chip('3:4 封面', _compactPoster, () => setState(() => _compactPoster = true)),
                const SizedBox(width: 8),
                _chip('完整长图', !_compactPoster, () => setState(() => _compactPoster = false)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: SingleChildScrollView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: RepaintBoundary(
                key: _posterKey,
                child: IpCardPreviewView(
                  draft: _envelope.draft,
                  qrMatrix: _activeQr,
                  scope: _scope,
                  compactPoster: _compactPoster,
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            decoration: const BoxDecoration(
              color: IpCardTheme.cardBg,
              border: Border(top: BorderSide(color: IpCardTheme.hairline)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _copyLink,
                        icon: const Icon(Icons.link_rounded, size: 16),
                        label: const Text('复制链接'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: IpCardTheme.inkPrimary,
                          side: const BorderSide(color: IpCardTheme.hairline),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _exporting ? null : _exportAndShare,
                        icon: _exporting
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.ios_share_rounded, size: 16),
                        label: Text(_compactPoster ? '导出 3:4 海报' : '导出长图'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: IpCardTheme.inkPrimary,
                          foregroundColor: IpCardTheme.paperBg,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed: isPublished ? _openInBrowser : null,
                      icon: const Icon(Icons.open_in_new_rounded, size: 14),
                      label: const Text('浏览器打开 H5', style: TextStyle(fontSize: 12)),
                      style: TextButton.styleFrom(foregroundColor: IpCardTheme.inkSecondary),
                    ),
                    TextButton.icon(
                      onPressed: _rotating ? null : _rotateToken,
                      icon: const Icon(Icons.refresh_rounded, size: 14),
                      label: Text(_rotating ? '重置中…' : '重置线下解锁码', style: const TextStyle(fontSize: 12)),
                      style: TextButton.styleFrom(foregroundColor: IpCardTheme.inkSecondary),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? IpCardTheme.inkPrimary : IpCardTheme.cardBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? IpCardTheme.inkPrimary : IpCardTheme.hairline),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: selected ? IpCardTheme.paperBg : IpCardTheme.inkSecondary,
            ),
          ),
        ),
      );
}

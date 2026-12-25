import 'package:flutter/material.dart';
import 'package:omi/backend/http/api/ip_card_api.dart';
import 'package:omi/pages/ip_card/ip_card_theme.dart';
import 'package:omi/pages/ip_card/qr_matrix_widget.dart';

/// V1.5 Editorial Monograph preview inspired by peng-shan.com.
class IpCardPreviewView extends StatelessWidget {
  const IpCardPreviewView({
    super.key,
    required this.draft,
    required this.qrMatrix,
    this.scope = 'public', // 'public' | 'circle'
    this.compactPoster = false,
  });

  final IpCardDraft draft;
  final List<String> qrMatrix;
  final String scope;
  final bool compactPoster;

  bool _visible(String visibility) => scope == 'circle' ? visibility != 'private' : visibility == 'public';

  @override
  Widget build(BuildContext context) {
    final ident = draft.identity;
    final name = ident.displayName.trim().isNotEmpty
        ? ident.displayName.trim()
        : (draft.handle.isNotEmpty ? draft.handle : '未命名');
    final monogram = name.characters.first.toUpperCase();

    final visibleMetrics =
        ident.keyMetrics.where((m) => _visible(m.visibility) && m.value.trim().isNotEmpty && m.label.trim().isNotEmpty).toList();
    final visibleLinks = ident.socialLinks
        .where((l) => _visible(l.visibility) && (l.label.trim().isNotEmpty || l.value.trim().isNotEmpty))
        .toList();
    final visibleSpecs = draft.specialties.where((i) => _visible(i.visibility) && i.title.trim().isNotEmpty).toList();
    final visibleExps = draft.experiences.where((i) => _visible(i.visibility) && i.title.trim().isNotEmpty).toList();
    final visibleOps = draft.opinions
        .where((i) => _visible(i.visibility) && (i.headline.trim().isNotEmpty || i.quote.trim().isNotEmpty))
        .toList();
    final visibleActs = draft.activities.where((i) => _visible(i.visibility) && i.name.trim().isNotEmpty).toList();
    final showBeyond = _visible(draft.beyondWork.visibility) && !draft.beyondWork.isEmpty;
    final showTopics = _visible(draft.topics.visibility) && !draft.topics.isEmpty;

    if (compactPoster) {
      return _buildXiaohongshuPoster(
        name: name,
        monogram: monogram,
        metrics: visibleMetrics.take(3).toList(),
        opinions: visibleOps.take(2).toList(),
      );
    }

    return Container(
      color: IpCardTheme.paperBg,
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildMasthead(),
          const SizedBox(height: 20),
          if (ident.domainKicker.trim().isNotEmpty) ...[
            Text(
              ident.domainKicker.toUpperCase(),
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
                color: IpCardTheme.gold,
              ),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _avatar(monogram, 58),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: IpCardTheme.displaySerif(size: 28)),
                    if (ident.roleHeadline.trim().isNotEmpty || ident.city.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        [ident.roleHeadline, ident.city].where((e) => e.trim().isNotEmpty).join(' · '),
                        style: IpCardTheme.body(size: 13),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (ident.tagline.trim().isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(ident.tagline, style: IpCardTheme.quoteSerif(size: 20)),
          ],
          if (visibleMetrics.isNotEmpty) ...[
            const SizedBox(height: 22),
            _buildMetricsStrip(visibleMetrics),
          ],
          if (ident.nowFocus.trim().isNotEmpty || ident.lookingFor.trim().isNotEmpty) ...[
            const SizedBox(height: 18),
            if (ident.nowFocus.trim().isNotEmpty) ...[
              Text('NOW · 最近聚焦', style: IpCardTheme.labelUpper()),
              const SizedBox(height: 3),
              Text(ident.nowFocus, style: IpCardTheme.body(size: 13.5)),
            ],
            if (ident.nowFocus.trim().isNotEmpty && ident.lookingFor.trim().isNotEmpty) const SizedBox(height: 12),
            if (ident.lookingFor.trim().isNotEmpty) ...[
              Text('LOOKING FOR · 正在寻找', style: IpCardTheme.labelUpper()),
              const SizedBox(height: 3),
              Text(ident.lookingFor, style: IpCardTheme.body(size: 13.5)),
            ],
          ],
          if (ident.bioParagraphs.isNotEmpty) ...[
            const SizedBox(height: 30),
            _chapterHeader('01', '关于我', 'ABOUT'),
            const SizedBox(height: 12),
            for (final p in ident.bioParagraphs)
              if (p.trim().isNotEmpty) ...[
                Text(p, style: IpCardTheme.body(size: 14.5, color: IpCardTheme.inkSecondary)),
                const SizedBox(height: 10),
              ],
          ],
          if (visibleOps.isNotEmpty) ...[
            const SizedBox(height: 28),
            _chapterHeader('02', '核心观点', 'PERSPECTIVES'),
            const SizedBox(height: 10),
            for (var i = 0; i < visibleOps.length; i++) _buildPerspectiveRow(i + 1, visibleOps[i]),
          ],
          if (visibleSpecs.isNotEmpty) ...[
            const SizedBox(height: 28),
            _chapterHeader('03', '核心能力', 'SPECIALTIES'),
            const SizedBox(height: 10),
            for (final item in visibleSpecs)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: IpCardTheme.hairline)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, style: IpCardTheme.body(size: 15.5, color: IpCardTheme.inkPrimary, weight: FontWeight.w600)),
                    if (item.proof.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(item.proof, style: IpCardTheme.body(size: 13.5)),
                    ],
                  ],
                ),
              ),
          ],
          if (visibleExps.isNotEmpty) ...[
            const SizedBox(height: 28),
            _chapterHeader('04', '代表经历', 'EXPERIENCES'),
            const SizedBox(height: 10),
            for (final item in visibleExps)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 15),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: IpCardTheme.hairline)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.title,
                            style: IpCardTheme.body(size: 16.5, color: IpCardTheme.inkPrimary, weight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          [item.period, item.status == 'ongoing' ? '进行中' : '过往'].where((e) => e.trim().isNotEmpty).join(' · '),
                          style: IpCardTheme.body(size: 11.5, color: IpCardTheme.inkMuted),
                        ),
                      ],
                    ),
                    if (item.role.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(item.role, style: IpCardTheme.body(size: 12.5, color: IpCardTheme.inkMuted)),
                    ],
                    if (item.highlightResult.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        item.highlightResult,
                        style: IpCardTheme.quoteSerif(size: 15, color: IpCardTheme.gold),
                      ),
                    ],
                    if (item.summary.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(item.summary, style: IpCardTheme.body(size: 13.5)),
                    ],
                  ],
                ),
              ),
          ],
          if (visibleActs.isNotEmpty) ...[
            const SizedBox(height: 28),
            _chapterHeader('05', '公开分享与活动足迹', 'ACTIVITIES'),
            const SizedBox(height: 10),
            for (final item in visibleActs)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: IpCardTheme.hairline)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.name,
                            style: IpCardTheme.body(size: 15, color: IpCardTheme.inkPrimary, weight: FontWeight.w600),
                          ),
                        ),
                        if (item.verified)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: IpCardTheme.goldSoft,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              '社区已认证',
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: IpCardTheme.gold),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [item.date, item.city, item.organizer, item.role].where((e) => e.trim().isNotEmpty).join(' · '),
                      style: IpCardTheme.body(size: 12, color: IpCardTheme.inkMuted),
                    ),
                    if (item.takeaway.trim().isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(item.takeaway, style: IpCardTheme.body(size: 13)),
                    ],
                  ],
                ),
              ),
          ],
          if (showBeyond) ...[
            const SizedBox(height: 30),
            _chapterHeader('06', '写在履历之外', 'BEYOND WORK'),
            const SizedBox(height: 12),
            if (draft.beyondWork.personaTags.isNotEmpty) ...[
              Text(
                draft.beyondWork.personaTags.join(' · '),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.6, color: IpCardTheme.gold),
              ),
              const SizedBox(height: 8),
            ],
            if (draft.beyondWork.motto.trim().isNotEmpty) ...[
              Text(draft.beyondWork.motto, style: IpCardTheme.displaySerif(size: 22)),
              const SizedBox(height: 14),
            ],
            for (final tr in draft.beyondWork.traits)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: IpCardTheme.hairline)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr.title, style: IpCardTheme.body(size: 14.5, color: IpCardTheme.inkPrimary, weight: FontWeight.w600)),
                    if (tr.detail.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(tr.detail, style: IpCardTheme.body(size: 13)),
                    ],
                  ],
                ),
              ),
            if (draft.beyondWork.valueOrder.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('VALUE ORDER · 价值观排序', style: IpCardTheme.labelUpper()),
              const SizedBox(height: 8),
              for (final vo in draft.beyondWork.valueOrder)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      SizedBox(
                        width: 72,
                        child: Text(vo.name, style: IpCardTheme.body(size: 14, color: IpCardTheme.inkPrimary, weight: FontWeight.w600)),
                      ),
                      Expanded(child: Text(vo.keywords, style: IpCardTheme.body(size: 12.5, color: IpCardTheme.inkMuted))),
                    ],
                  ),
                ),
            ],
          ],
          if (showTopics) ...[
            const SizedBox(height: 28),
            _chapterHeader('07', '交流话题与边界', 'TOPICS'),
            const SizedBox(height: 12),
            if (draft.topics.openToTalk.isNotEmpty) _topicGroup('欢迎找我聊', draft.topics.openToTalk, false),
            if (draft.topics.canHelp.isNotEmpty) ...[
              const SizedBox(height: 10),
              _topicGroup('我可以帮到你', draft.topics.canHelp, false),
            ],
            if (draft.topics.notInterested.isNotEmpty) ...[
              const SizedBox(height: 10),
              _topicGroup('暂不接待', draft.topics.notInterested, true),
            ],
          ],
          const SizedBox(height: 26),
          _buildFooter(name, visibleLinks),
        ],
      ),
    );
  }

  Widget _buildMetricsStrip(List<IpCardKeyMetric> metrics) => Container(
        decoration: const BoxDecoration(
          border: Border(
            top: BorderSide(color: IpCardTheme.hairline),
            bottom: BorderSide(color: IpCardTheme.hairline),
          ),
        ),
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < metrics.length; i++) ...[
              if (i > 0)
                Container(
                  width: 1,
                  height: 44,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  color: IpCardTheme.hairline,
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      metrics[i].value,
                      style: IpCardTheme.displaySerif(size: 24, color: IpCardTheme.gold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      metrics[i].label,
                      style: IpCardTheme.body(size: 11.5, color: IpCardTheme.inkPrimary, weight: FontWeight.w600),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (metrics[i].context.trim().isNotEmpty)
                      Text(
                        metrics[i].context,
                        style: IpCardTheme.body(size: 10, color: IpCardTheme.inkMuted),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );

  Widget _buildPerspectiveRow(int index, IpCardOpinion item) => Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: IpCardTheme.hairline)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(index.toString().padLeft(2, '0'), style: IpCardTheme.displaySerif(size: 16, color: IpCardTheme.gold)),
                const SizedBox(width: 8),
                Text(
                  item.topicTag.trim().isNotEmpty ? item.topicTag : IpCardTheme.angleLabel(item.angle),
                  style: IpCardTheme.body(size: 11.5, color: IpCardTheme.inkMuted, weight: FontWeight.w600),
                ),
              ],
            ),
            if (item.headline.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(item.headline, style: IpCardTheme.displaySerif(size: 18.5)),
            ],
            if (item.quote.trim().isNotEmpty && item.quote.trim() != item.headline.trim()) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.only(left: 11),
                decoration: const BoxDecoration(
                  border: Border(left: BorderSide(color: IpCardTheme.gold, width: 2)),
                ),
                child: Text(item.quote, style: IpCardTheme.body(size: 14, color: IpCardTheme.inkPrimary, weight: FontWeight.w500)),
              ),
            ],
            if (item.example.trim().isNotEmpty || item.note.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(item.example.trim().isNotEmpty ? item.example : item.note, style: IpCardTheme.body(size: 13.5)),
            ],
          ],
        ),
      );

  Widget _buildXiaohongshuPoster({
    required String name,
    required String monogram,
    required List<IpCardKeyMetric> metrics,
    required List<IpCardOpinion> opinions,
  }) {
    final ident = draft.identity;
    return AspectRatio(
      aspectRatio: 3 / 4,
      child: Container(
        decoration: BoxDecoration(
          color: IpCardTheme.paperBg,
          border: Border.all(color: IpCardTheme.hairline),
          borderRadius: BorderRadius.circular(16),
        ),
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildMasthead(),
            const SizedBox(height: 16),
            if (ident.domainKicker.trim().isNotEmpty) ...[
              Text(
                ident.domainKicker.toUpperCase(),
                style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, letterSpacing: 1.5, color: IpCardTheme.gold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
            ],
            Row(
              children: [
                _avatar(monogram, 46),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: IpCardTheme.displaySerif(size: 24), maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (ident.roleHeadline.trim().isNotEmpty)
                        Text(ident.roleHeadline, style: IpCardTheme.body(size: 11.5, color: IpCardTheme.inkMuted), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              ],
            ),
            if (ident.tagline.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(ident.tagline, style: IpCardTheme.quoteSerif(size: 16), maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
            if (metrics.isNotEmpty) ...[
              const SizedBox(height: 14),
              _buildMetricsStrip(metrics),
            ],
            if (opinions.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('PERSPECTIVES', style: IpCardTheme.labelUpper()),
              const SizedBox(height: 8),
              for (final op in opinions) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.only(left: 10, top: 4, bottom: 4),
                  decoration: const BoxDecoration(
                    border: Border(left: BorderSide(color: IpCardTheme.gold, width: 2)),
                  ),
                  child: Text(
                    op.headline.trim().isNotEmpty ? op.headline : op.quote,
                    style: IpCardTheme.quoteSerif(size: 13.5),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ],
            const Spacer(),
            Container(
              padding: const EdgeInsets.only(top: 12),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: IpCardTheme.hairline))),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('扫码阅读完整人物主页', style: IpCardTheme.body(size: 12, color: IpCardTheme.inkPrimary, weight: FontWeight.w600)),
                        Text(
                          scope == 'circle' ? '线下解锁版 · @${draft.handle}' : 'Living Identity · @${draft.handle}',
                          style: IpCardTheme.body(size: 10.5, color: IpCardTheme.inkMuted),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: IpCardTheme.bentoCard(radius: 8),
                    child: QrMatrixWidget(matrix: qrMatrix, size: 56),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMasthead() {
    final isCircle = scope == 'circle';
    return Container(
      padding: const EdgeInsets.only(bottom: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: IpCardTheme.hairline))),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '@${draft.handle.isNotEmpty ? draft.handle : "me"}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: IpCardTheme.inkPrimary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: isCircle ? IpCardTheme.gold : IpCardTheme.pillBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              isCircle ? 'CIRCLE' : 'PUBLIC',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
                color: isCircle ? Colors.white : IpCardTheme.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chapterHeader(String num, String title, String en) => Container(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: IpCardTheme.hairline))),
        padding: const EdgeInsets.only(top: 14),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: -15,
              left: 0,
              child: Container(width: 56, height: 2, color: IpCardTheme.gold),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(num, style: IpCardTheme.sectionNum().copyWith(color: IpCardTheme.gold)),
                const SizedBox(width: 8),
                Text(title, style: IpCardTheme.displaySerif(size: 19)),
                const Spacer(),
                Text(en, style: IpCardTheme.labelUpper()),
              ],
            ),
          ],
        ),
      );

  Widget _avatar(String monogram, double size) {
    final url = draft.identity.avatarUrl.trim();
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          url,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _monogramCircle(monogram, size),
        ),
      );
    }
    return _monogramCircle(monogram, size);
  }

  Widget _monogramCircle(String monogram, double size) => Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(color: IpCardTheme.inkPrimary, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Text(monogram, style: IpCardTheme.displaySerif(size: size * 0.42, color: IpCardTheme.paperBg)),
      );

  Widget _topicGroup(String label, List<String> items, bool muted) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: IpCardTheme.body(size: 11, color: IpCardTheme.inkMuted, weight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final t in items)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: muted ? Colors.transparent : IpCardTheme.pillBg,
                    border: muted ? Border.all(color: IpCardTheme.hairline) : null,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(t, style: IpCardTheme.body(size: 12.5, color: muted ? IpCardTheme.inkMuted : IpCardTheme.inkPrimary)),
                ),
            ],
          ),
        ],
      );

  Widget _buildFooter(String name, List<IpCardSocialLink> links) => Container(
        decoration: IpCardTheme.bentoCard(radius: 14),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('BUSINESS CARD', style: IpCardTheme.labelUpper().copyWith(color: IpCardTheme.gold)),
            const SizedBox(height: 6),
            if (links.isNotEmpty) ...[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final link in links)
                    Text(
                      '${IpCardTheme.platformLabel(link.platform)}：${link.label.trim().isNotEmpty ? link.label : link.value}',
                      style: IpCardTheme.body(size: 12, color: IpCardTheme.inkSecondary),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: IpCardTheme.displaySerif(size: 17)),
                      Text('Living Identity · Issue #${draft.publishedVersion}', style: IpCardTheme.body(size: 11.5, color: IpCardTheme.inkMuted)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: IpCardTheme.bentoCard(radius: 10),
                  child: QrMatrixWidget(matrix: qrMatrix, size: 68),
                ),
              ],
            ),
          ],
        ),
      );
}

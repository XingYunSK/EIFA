import 'package:flutter/material.dart';
import 'package:omi/backend/http/api/ip_card_api.dart';
import 'package:omi/pages/ip_card/ip_card_theme.dart';
import 'package:omi/pages/ip_card/qr_matrix_widget.dart';

/// Minimalist Light Editorial Bento preview shared by preview mode and long-image PNG export.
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

    final visibleLinks = ident.socialLinks
        .where((l) => _visible(l.visibility) && (l.label.trim().isNotEmpty || l.value.trim().isNotEmpty))
        .toList();
    final visibleSpecs = draft.specialties.where((i) => _visible(i.visibility) && i.title.trim().isNotEmpty).toList();
    final visibleExps = draft.experiences.where((i) => _visible(i.visibility) && i.title.trim().isNotEmpty).toList();
    final visibleOps = draft.opinions.where((i) => _visible(i.visibility) && i.quote.trim().isNotEmpty).toList();
    final visibleActs = draft.activities.where((i) => _visible(i.visibility) && i.name.trim().isNotEmpty).toList();
    final showTopics = _visible(draft.topics.visibility) && !draft.topics.isEmpty;

    if (compactPoster) {
      return _buildXiaohongshuPoster(
        name: name,
        monogram: monogram,
        specs: visibleSpecs.take(3).toList(),
        opinions: visibleOps.take(2).toList(),
      );
    }

    return Container(
      color: IpCardTheme.paperBg,
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildMasthead(),
          const SizedBox(height: 16),
          _buildHeroCard(name, monogram, visibleLinks),
          if (visibleSpecs.isNotEmpty) ...[
            const SizedBox(height: 22),
            _sectionHeader('01', '特长与能力', 'SPECIALTIES'),
            const SizedBox(height: 10),
            for (final item in visibleSpecs) ...[
              Container(
                decoration: IpCardTheme.bentoCard(),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, style: IpCardTheme.body(size: 15.5, color: IpCardTheme.inkPrimary, weight: FontWeight.w600)),
                    if (item.proof.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(item.proof, style: IpCardTheme.body(size: 13)),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
          if (visibleExps.isNotEmpty) ...[
            const SizedBox(height: 14),
            _sectionHeader('02', '经历与项目', 'EXPERIENCES'),
            const SizedBox(height: 10),
            for (final item in visibleExps) ...[
              Container(
                decoration: IpCardTheme.bentoCard(),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.title,
                            style: IpCardTheme.body(size: 15.5, color: IpCardTheme.inkPrimary, weight: FontWeight.w600),
                          ),
                        ),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.status == 'ongoing' ? IpCardTheme.ongoingDot : IpCardTheme.pastDot,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          item.status == 'ongoing' ? '进行中' : '过往',
                          style: IpCardTheme.body(size: 11, color: IpCardTheme.inkMuted),
                        ),
                      ],
                    ),
                    if (item.role.trim().isNotEmpty || item.period.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        [item.role, item.period].where((e) => e.trim().isNotEmpty).join(' · '),
                        style: IpCardTheme.body(size: 12, color: IpCardTheme.inkMuted),
                      ),
                    ],
                    if (item.summary.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(item.summary, style: IpCardTheme.body(size: 13.5)),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
          if (visibleOps.isNotEmpty) ...[
            const SizedBox(height: 14),
            _sectionHeader('03', '观点与金句', 'OPINIONS'),
            const SizedBox(height: 10),
            for (final item in visibleOps) ...[
              Container(
                decoration: IpCardTheme.bentoCard(),
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: IpCardTheme.pillBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        IpCardTheme.angleLabel(item.angle),
                        style: IpCardTheme.body(size: 10.5, color: IpCardTheme.inkSecondary, weight: FontWeight.w500),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text('“${item.quote}”', style: IpCardTheme.quoteSerif(size: 17.5)),
                    if (item.note.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(item.note, style: IpCardTheme.body(size: 13)),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
          if (visibleActs.isNotEmpty) ...[
            const SizedBox(height: 14),
            _sectionHeader('04', '活动足迹', 'ACTIVITIES'),
            const SizedBox(height: 10),
            for (final item in visibleActs) ...[
              Container(
                decoration: IpCardTheme.bentoCard(),
                padding: const EdgeInsets.all(16),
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
                              color: IpCardTheme.successBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              '社区已认证',
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: IpCardTheme.successInk),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [item.date, item.city, item.organizer, item.role].where((e) => e.trim().isNotEmpty).join(' · '),
                      style: IpCardTheme.body(size: 12, color: IpCardTheme.inkMuted),
                    ),
                    if (item.takeaway.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(item.takeaway, style: IpCardTheme.body(size: 13)),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
          if (showTopics) ...[
            const SizedBox(height: 14),
            _sectionHeader('05', '可聊话题与边界', 'TOPICS'),
            const SizedBox(height: 10),
            Container(
              decoration: IpCardTheme.bentoCard(),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
              ),
            ),
          ],
          const SizedBox(height: 22),
          _buildFooter(name),
        ],
      ),
    );
  }

  Widget _buildXiaohongshuPoster({
    required String name,
    required String monogram,
    required List<IpCardSpecialty> specs,
    required List<IpCardOpinion> opinions,
  }) {
    final ident = draft.identity;
    return AspectRatio(
      aspectRatio: 3 / 4,
      child: Container(
        decoration: BoxDecoration(
          color: IpCardTheme.paperBg,
          border: Border.all(color: IpCardTheme.hairline),
          borderRadius: BorderRadius.circular(18),
        ),
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildMasthead(),
            const SizedBox(height: 16),
            Row(
              children: [
                _avatar(monogram, 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: IpCardTheme.displaySerif(size: 24), maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (ident.city.trim().isNotEmpty)
                        Text(ident.city, style: IpCardTheme.body(size: 12, color: IpCardTheme.inkMuted)),
                    ],
                  ),
                ),
              ],
            ),
            if (ident.tagline.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(ident.tagline, style: IpCardTheme.quoteSerif(size: 16.5), maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
            if (specs.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('01 · SPECIALTIES', style: IpCardTheme.labelUpper()),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in specs)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: IpCardTheme.cardBg,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: IpCardTheme.hairline),
                      ),
                      child: Text(
                        s.title,
                        style: IpCardTheme.body(size: 12, color: IpCardTheme.inkPrimary, weight: FontWeight.w500),
                      ),
                    ),
                ],
              ),
            ],
            if (opinions.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('02 · OPINIONS', style: IpCardTheme.labelUpper()),
              const SizedBox(height: 8),
              for (final op in opinions) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: IpCardTheme.bentoCard(radius: 12),
                  child: Text(
                    '“${op.quote}”',
                    style: IpCardTheme.quoteSerif(size: 14),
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
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: IpCardTheme.hairline)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('扫码查看完整名片', style: IpCardTheme.body(size: 12, color: IpCardTheme.inkPrimary, weight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(
                          scope == 'circle' ? '线下解锁版 · @${draft.handle}' : 'Living Identity · @${draft.handle}',
                          style: IpCardTheme.body(size: 10.5, color: IpCardTheme.inkMuted),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: IpCardTheme.bentoCard(radius: 10),
                    child: QrMatrixWidget(matrix: qrMatrix, size: 58),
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
      padding: const EdgeInsets.only(bottom: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: IpCardTheme.hairline)),
      ),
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
              color: isCircle ? IpCardTheme.inkPrimary : IpCardTheme.pillBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              isCircle ? 'CIRCLE ACCESS' : 'PUBLIC EDITION',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.9,
                color: isCircle ? IpCardTheme.paperBg : IpCardTheme.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroCard(String name, String monogram, List<IpCardSocialLink> links) {
    final ident = draft.identity;
    return Container(
      decoration: IpCardTheme.bentoCard(radius: 18),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _avatar(monogram, 58),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: IpCardTheme.displaySerif(size: 26)),
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (ident.city.trim().isNotEmpty) ident.city,
                        if (draft.publishedVersion > 0) 'Issue #${draft.publishedVersion}',
                      ].join(' · '),
                      style: IpCardTheme.body(size: 12, color: IpCardTheme.inkMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (ident.tagline.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(ident.tagline, style: IpCardTheme.quoteSerif(size: 18)),
          ],
          if (ident.nowFocus.trim().isNotEmpty || ident.lookingFor.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.only(top: 12),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: IpCardTheme.hairline))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (ident.nowFocus.trim().isNotEmpty) ...[
                    Text('NOW · 最近在忙', style: IpCardTheme.labelUpper()),
                    const SizedBox(height: 3),
                    Text(ident.nowFocus, style: IpCardTheme.body(size: 13)),
                  ],
                  if (ident.nowFocus.trim().isNotEmpty && ident.lookingFor.trim().isNotEmpty)
                    const SizedBox(height: 10),
                  if (ident.lookingFor.trim().isNotEmpty) ...[
                    Text('LOOKING FOR · 正在寻找', style: IpCardTheme.labelUpper()),
                    const SizedBox(height: 3),
                    Text(ident.lookingFor, style: IpCardTheme.body(size: 13)),
                  ],
                ],
              ),
            ),
          ],
          if (links.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final link in links)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: IpCardTheme.pillBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: RichText(
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: '${IpCardTheme.platformLabel(link.platform)}  ',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: IpCardTheme.inkMuted,
                            ),
                          ),
                          TextSpan(
                            text: link.label.trim().isNotEmpty ? link.label : link.value,
                            style: const TextStyle(fontSize: 12, color: IpCardTheme.inkPrimary),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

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

  Widget _sectionHeader(String num, String title, String en) => Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(num, style: IpCardTheme.sectionNum()),
          const SizedBox(width: 8),
          Text(title, style: IpCardTheme.sectionTitle()),
          const Spacer(),
          Text(en, style: IpCardTheme.labelUpper()),
        ],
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
                  child: Text(
                    t,
                    style: IpCardTheme.body(
                      size: 12.5,
                      color: muted ? IpCardTheme.inkMuted : IpCardTheme.inkPrimary,
                    ),
                  ),
                ),
            ],
          ),
        ],
      );

  Widget _buildFooter(String name) => Container(
        decoration: IpCardTheme.bentoCard(radius: 16),
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: IpCardTheme.displaySerif(size: 17)),
                  const SizedBox(height: 3),
                  Text('Living Identity · 由真实经历与观点持续生长', style: IpCardTheme.body(size: 11.5, color: IpCardTheme.inkMuted)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.all(6),
              decoration: IpCardTheme.bentoCard(radius: 12),
              child: QrMatrixWidget(matrix: qrMatrix, size: 72),
            ),
          ],
        ),
      );
}

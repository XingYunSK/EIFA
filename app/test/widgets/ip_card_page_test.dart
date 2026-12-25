import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omi/backend/http/api/ip_card_api.dart';
import 'package:omi/pages/ip_card/ip_card_preview_view.dart';
import 'package:omi/pages/ip_card/qr_matrix_widget.dart';

void main() {
  const sampleMatrix = [
    '0000000',
    '0111110',
    '0100010',
    '0101010',
    '0100010',
    '0111110',
    '0000000',
  ];

  const sampleDraft = IpCardDraft(
    handle: 'alice_ai',
    status: 'published',
    publishedVersion: 2,
    identity: IpCardIdentity(
      displayName: 'Alice',
      domainKicker: 'AI HARDWARE · MEMORY',
      roleHeadline: 'AI 硬件产品负责人',
      tagline: '把真实经历沉淀成可复利的产品判断',
      bioParagraphs: ['我长期聚焦穿戴式 AI 与个人记忆系统。'],
      keyMetrics: [
        IpCardKeyMetric(id: 'm1', value: '5 年+', label: '产品实战', context: '0 到 1 交付'),
      ],
      city: '深圳',
      nowFocus: '打磨 AI 硬件',
      lookingFor: '线下共创伙伴',
      socialLinks: [
        IpCardSocialLink(id: 's1', platform: 'xiaohongshu', label: '@alice', value: 'alice', visibility: 'public'),
        IpCardSocialLink(id: 's2', platform: 'wechat', label: 'wx_secret', value: 'wx_secret', visibility: 'circle'),
      ],
    ),
    specialties: [
      IpCardSpecialty(id: 'sp1', title: 'AI 硬件产品', proof: '0 到 1 交付经验', visibility: 'public'),
      IpCardSpecialty(id: 'sp2', title: '圈内私享能力', proof: '仅扫码可见', visibility: 'circle'),
      IpCardSpecialty(id: 'sp3', title: '私密草稿能力', proof: '绝不展示', visibility: 'private'),
    ],
    opinions: [
      IpCardOpinion(
        id: 'op1',
        topicTag: '产品观',
        headline: '好名片是你的判断集合',
        quote: '观点让人记住你是谁',
        example: '与其罗列头衔，不如写清楚一个真实踩坑后的判断。',
        angle: 'counter_intuitive',
      ),
    ],
    activities: [
      IpCardActivity(id: 'ac1', name: 'AGI Playground 深圳', date: '2026-11-20', verified: true),
    ],
    beyondWork: IpCardBeyondWork(
      personaTags: ['创造者', '徒步'],
      motto: '想做成事，也保留自由。',
      valueOrder: [IpCardValueOrder(name: '自由', keywords: '时间 · 选择权')],
      traits: [IpCardLifeTrait(id: 't1', title: '周末上山', detail: '用徒步清空脑子')],
    ),
    topics: IpCardTopics(openToTalk: ['AI 硬件'], canHelp: ['冷启动'], notInterested: ['外包']),
  );

  testWidgets('IpCardPreviewView renders V1.5 editorial sections and respects scope', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: IpCardPreviewView(draft: sampleDraft, qrMatrix: sampleMatrix, scope: 'public'),
          ),
        ),
      ),
    );

    expect(find.text('PUBLIC'), findsOneWidget);
    expect(find.text('5 年+'), findsOneWidget);
    expect(find.text('关于我'), findsOneWidget);
    expect(find.text('好名片是你的判断集合'), findsOneWidget);
    expect(find.text('写在履历之外'), findsOneWidget);
    expect(find.text('自由'), findsOneWidget);
    expect(find.text('社区已认证'), findsOneWidget);
    expect(find.text('圈内私享能力'), findsNothing);
    expect(find.text('私密草稿能力'), findsNothing);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: IpCardPreviewView(draft: sampleDraft, qrMatrix: sampleMatrix, scope: 'circle'),
          ),
        ),
      ),
    );

    expect(find.text('CIRCLE'), findsOneWidget);
    expect(find.text('圈内私享能力'), findsOneWidget);
    expect(find.text('私密草稿能力'), findsNothing);
  });

  testWidgets('IpCardPreviewView renders 3:4 compact XHS magazine cover poster', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: IpCardPreviewView(
                draft: sampleDraft,
                qrMatrix: sampleMatrix,
                scope: 'public',
                compactPoster: true,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('5 年+'), findsOneWidget);
    expect(find.text('扫码阅读完整人物主页'), findsOneWidget);
    expect(find.byType(QrMatrixWidget), findsOneWidget);
  });

  testWidgets('QrMatrixWidget paints non-empty matrix without error', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(child: QrMatrixWidget(matrix: sampleMatrix, size: 100)),
      ),
    );
    expect(find.byType(QrMatrixWidget), findsOneWidget);
  });
}

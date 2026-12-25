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
      tagline: '把真实经历沉淀成可复利的产品判断',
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
      IpCardOpinion(id: 'op1', quote: '好名片是你的判断集合', note: '观点即人设', angle: 'counter_intuitive'),
    ],
    activities: [
      IpCardActivity(id: 'ac1', name: 'AGI Playground 深圳', date: '2026-11-20', verified: true),
    ],
    topics: IpCardTopics(openToTalk: ['AI 硬件'], canHelp: ['冷启动'], notInterested: ['外包']),
  );

  testWidgets('IpCardPreviewView respects public vs circle scope filtering', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: IpCardPreviewView(draft: sampleDraft, qrMatrix: sampleMatrix, scope: 'public'),
          ),
        ),
      ),
    );

    expect(find.text('PUBLIC EDITION'), findsOneWidget);
    expect(find.text('Alice'), findsWidgets);
    expect(find.text('AI 硬件产品'), findsOneWidget);
    expect(find.text('“好名片是你的判断集合”'), findsOneWidget);
    expect(find.text('AGI Playground 深圳'), findsOneWidget);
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

    expect(find.text('CIRCLE ACCESS'), findsOneWidget);
    expect(find.text('圈内私享能力'), findsOneWidget);
    expect(find.text('私密草稿能力'), findsNothing);
  });

  testWidgets('IpCardPreviewView renders 3:4 compact XHS poster', (tester) async {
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

    expect(find.text('扫码查看完整名片'), findsOneWidget);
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

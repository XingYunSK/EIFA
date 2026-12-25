import 'dart:convert';

import 'package:omi/backend/http/shared.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/env/env.dart';
import 'package:omi/services/auth_service.dart';

class IpCardSessionChanged implements Exception {
  const IpCardSessionChanged();
}

class IpCardApiException implements Exception {
  const IpCardApiException(this.statusCode, this.code, [this.message]);

  final int statusCode;
  final String code;
  final String? message;

  @override
  String toString() => message ?? code;
}

class IpCardPrivacyViolation {
  const IpCardPrivacyViolation({
    required this.field,
    required this.severity,
    required this.code,
    required this.message,
    this.itemId,
    this.matched = '',
  });

  final String field;
  final String? itemId;
  final String severity; // 'block' | 'warn'
  final String code;
  final String message;
  final String matched;

  bool get isBlocker => severity == 'block';

  factory IpCardPrivacyViolation.fromJson(Map<String, dynamic> json) => IpCardPrivacyViolation(
        field: json['field'] as String? ?? '',
        itemId: json['item_id'] as String?,
        severity: json['severity'] as String? ?? 'warn',
        code: json['code'] as String? ?? '',
        message: json['message'] as String? ?? '',
        matched: json['matched'] as String? ?? '',
      );
}

class IpCardPublishException implements Exception {
  const IpCardPublishException({required this.code, required this.violations});

  final String code; // 'privacy_blocked' | 'privacy_warnings'
  final List<IpCardPrivacyViolation> violations;

  bool get isBlocked => code == 'privacy_blocked';
}

class IpCardSocialLink {
  const IpCardSocialLink({
    required this.id,
    required this.platform,
    required this.label,
    required this.value,
    this.visibility = 'public',
  });

  final String id;
  final String platform;
  final String label;
  final String value;
  final String visibility;

  IpCardSocialLink copyWith({String? platform, String? label, String? value, String? visibility}) => IpCardSocialLink(
        id: id,
        platform: platform ?? this.platform,
        label: label ?? this.label,
        value: value ?? this.value,
        visibility: visibility ?? this.visibility,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'platform': platform,
        'label': label,
        'value': value,
        'visibility': visibility,
      };

  factory IpCardSocialLink.fromJson(Map<String, dynamic> json) => IpCardSocialLink(
        id: json['id'] as String? ?? '',
        platform: json['platform'] as String? ?? 'other',
        label: json['label'] as String? ?? '',
        value: json['value'] as String? ?? '',
        visibility: json['visibility'] as String? ?? 'public',
      );
}

class IpCardKeyMetric {
  const IpCardKeyMetric({
    required this.id,
    required this.value,
    required this.label,
    this.context = '',
    this.visibility = 'public',
    this.lockedByUser = false,
  });

  final String id;
  final String value;
  final String label;
  final String context;
  final String visibility;
  final bool lockedByUser;

  IpCardKeyMetric copyWith({
    String? value,
    String? label,
    String? context,
    String? visibility,
    bool? lockedByUser,
  }) =>
      IpCardKeyMetric(
        id: id,
        value: value ?? this.value,
        label: label ?? this.label,
        context: context ?? this.context,
        visibility: visibility ?? this.visibility,
        lockedByUser: lockedByUser ?? this.lockedByUser,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'value': value,
        'label': label,
        'context': context,
        'visibility': visibility,
        'locked_by_user': lockedByUser,
      };

  factory IpCardKeyMetric.fromJson(Map<String, dynamic> json) => IpCardKeyMetric(
        id: json['id'] as String? ?? '',
        value: json['value'] as String? ?? '',
        label: json['label'] as String? ?? '',
        context: json['context'] as String? ?? '',
        visibility: json['visibility'] as String? ?? 'public',
        lockedByUser: json['locked_by_user'] == true,
      );
}

class IpCardIdentity {
  const IpCardIdentity({
    this.displayName = '',
    this.avatarUrl = '',
    this.domainKicker = '',
    this.roleHeadline = '',
    this.tagline = '',
    this.taglineCandidates = const [],
    this.bioParagraphs = const [],
    this.keyMetrics = const [],
    this.city = '',
    this.nowFocus = '',
    this.lookingFor = '',
    this.socialLinks = const [],
  });

  final String displayName;
  final String avatarUrl;
  final String domainKicker;
  final String roleHeadline;
  final String tagline;
  final List<String> taglineCandidates;
  final List<String> bioParagraphs;
  final List<IpCardKeyMetric> keyMetrics;
  final String city;
  final String nowFocus;
  final String lookingFor;
  final List<IpCardSocialLink> socialLinks;

  IpCardIdentity copyWith({
    String? displayName,
    String? avatarUrl,
    String? domainKicker,
    String? roleHeadline,
    String? tagline,
    List<String>? taglineCandidates,
    List<String>? bioParagraphs,
    List<IpCardKeyMetric>? keyMetrics,
    String? city,
    String? nowFocus,
    String? lookingFor,
    List<IpCardSocialLink>? socialLinks,
  }) =>
      IpCardIdentity(
        displayName: displayName ?? this.displayName,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        domainKicker: domainKicker ?? this.domainKicker,
        roleHeadline: roleHeadline ?? this.roleHeadline,
        tagline: tagline ?? this.tagline,
        taglineCandidates: taglineCandidates ?? this.taglineCandidates,
        bioParagraphs: bioParagraphs ?? this.bioParagraphs,
        keyMetrics: keyMetrics ?? this.keyMetrics,
        city: city ?? this.city,
        nowFocus: nowFocus ?? this.nowFocus,
        lookingFor: lookingFor ?? this.lookingFor,
        socialLinks: socialLinks ?? this.socialLinks,
      );

  Map<String, dynamic> toJson() => {
        'display_name': displayName,
        'avatar_url': avatarUrl,
        'domain_kicker': domainKicker,
        'role_headline': roleHeadline,
        'tagline': tagline,
        'tagline_candidates': taglineCandidates,
        'bio_paragraphs': bioParagraphs,
        'key_metrics': keyMetrics.map((e) => e.toJson()).toList(),
        'city': city,
        'now_focus': nowFocus,
        'looking_for': lookingFor,
        'social_links': socialLinks.map((e) => e.toJson()).toList(),
      };

  factory IpCardIdentity.fromJson(Map<String, dynamic> json) => IpCardIdentity(
        displayName: json['display_name'] as String? ?? '',
        avatarUrl: json['avatar_url'] as String? ?? '',
        domainKicker: json['domain_kicker'] as String? ?? '',
        roleHeadline: json['role_headline'] as String? ?? '',
        tagline: json['tagline'] as String? ?? '',
        taglineCandidates: (json['tagline_candidates'] as List?)?.whereType<String>().toList() ?? const [],
        bioParagraphs: (json['bio_paragraphs'] as List?)?.whereType<String>().toList() ?? const [],
        keyMetrics: [
          for (final item in (json['key_metrics'] as List? ?? const []).whereType<Map>())
            IpCardKeyMetric.fromJson(Map<String, dynamic>.from(item)),
        ],
        city: json['city'] as String? ?? '',
        nowFocus: json['now_focus'] as String? ?? '',
        lookingFor: json['looking_for'] as String? ?? '',
        socialLinks: [
          for (final item in (json['social_links'] as List? ?? const []).whereType<Map>())
            IpCardSocialLink.fromJson(Map<String, dynamic>.from(item)),
        ],
      );
}

class IpCardSpecialty {
  const IpCardSpecialty({
    required this.id,
    required this.title,
    this.proof = '',
    this.visibility = 'public',
    this.lockedByUser = false,
    this.riskFlags = const [],
  });

  final String id;
  final String title;
  final String proof;
  final String visibility;
  final bool lockedByUser;
  final List<String> riskFlags;

  IpCardSpecialty copyWith({String? title, String? proof, String? visibility, bool? lockedByUser}) => IpCardSpecialty(
        id: id,
        title: title ?? this.title,
        proof: proof ?? this.proof,
        visibility: visibility ?? this.visibility,
        lockedByUser: lockedByUser ?? this.lockedByUser,
        riskFlags: riskFlags,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'proof': proof,
        'visibility': visibility,
        'locked_by_user': lockedByUser,
        'risk_flags': riskFlags,
      };

  factory IpCardSpecialty.fromJson(Map<String, dynamic> json) => IpCardSpecialty(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        proof: json['proof'] as String? ?? '',
        visibility: json['visibility'] as String? ?? 'public',
        lockedByUser: json['locked_by_user'] == true,
        riskFlags: (json['risk_flags'] as List?)?.whereType<String>().toList() ?? const [],
      );
}

class IpCardExperience {
  const IpCardExperience({
    required this.id,
    required this.title,
    this.role = '',
    this.period = '',
    this.highlightResult = '',
    this.summary = '',
    this.status = 'ongoing',
    this.link = '',
    this.visibility = 'public',
    this.lockedByUser = false,
    this.riskFlags = const [],
  });

  final String id;
  final String title;
  final String role;
  final String period;
  final String highlightResult;
  final String summary;
  final String status;
  final String link;
  final String visibility;
  final bool lockedByUser;
  final List<String> riskFlags;

  IpCardExperience copyWith({
    String? title,
    String? role,
    String? period,
    String? highlightResult,
    String? summary,
    String? status,
    String? link,
    String? visibility,
    bool? lockedByUser,
  }) =>
      IpCardExperience(
        id: id,
        title: title ?? this.title,
        role: role ?? this.role,
        period: period ?? this.period,
        highlightResult: highlightResult ?? this.highlightResult,
        summary: summary ?? this.summary,
        status: status ?? this.status,
        link: link ?? this.link,
        visibility: visibility ?? this.visibility,
        lockedByUser: lockedByUser ?? this.lockedByUser,
        riskFlags: riskFlags,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'role': role,
        'period': period,
        'highlight_result': highlightResult,
        'summary': summary,
        'status': status,
        'link': link,
        'visibility': visibility,
        'locked_by_user': lockedByUser,
        'risk_flags': riskFlags,
      };

  factory IpCardExperience.fromJson(Map<String, dynamic> json) => IpCardExperience(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        role: json['role'] as String? ?? '',
        period: json['period'] as String? ?? '',
        highlightResult: json['highlight_result'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
        status: json['status'] as String? ?? 'ongoing',
        link: json['link'] as String? ?? '',
        visibility: json['visibility'] as String? ?? 'public',
        lockedByUser: json['locked_by_user'] == true,
        riskFlags: (json['risk_flags'] as List?)?.whereType<String>().toList() ?? const [],
      );
}

class IpCardOpinion {
  const IpCardOpinion({
    required this.id,
    this.topicTag = '',
    this.headline = '',
    required this.quote,
    this.note = '',
    this.example = '',
    this.angle = 'insight',
    this.visibility = 'public',
    this.lockedByUser = false,
    this.riskFlags = const [],
  });

  final String id;
  final String topicTag;
  final String headline;
  final String quote;
  final String note;
  final String example;
  final String angle;
  final String visibility;
  final bool lockedByUser;
  final List<String> riskFlags;

  IpCardOpinion copyWith({
    String? topicTag,
    String? headline,
    String? quote,
    String? note,
    String? example,
    String? angle,
    String? visibility,
    bool? lockedByUser,
  }) =>
      IpCardOpinion(
        id: id,
        topicTag: topicTag ?? this.topicTag,
        headline: headline ?? this.headline,
        quote: quote ?? this.quote,
        note: note ?? this.note,
        example: example ?? this.example,
        angle: angle ?? this.angle,
        visibility: visibility ?? this.visibility,
        lockedByUser: lockedByUser ?? this.lockedByUser,
        riskFlags: riskFlags,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'topic_tag': topicTag,
        'headline': headline,
        'quote': quote,
        'note': note,
        'example': example,
        'angle': angle,
        'visibility': visibility,
        'locked_by_user': lockedByUser,
        'risk_flags': riskFlags,
      };

  factory IpCardOpinion.fromJson(Map<String, dynamic> json) => IpCardOpinion(
        id: json['id'] as String? ?? '',
        topicTag: json['topic_tag'] as String? ?? '',
        headline: json['headline'] as String? ?? '',
        quote: json['quote'] as String? ?? '',
        note: json['note'] as String? ?? '',
        example: json['example'] as String? ?? '',
        angle: json['angle'] as String? ?? 'insight',
        visibility: json['visibility'] as String? ?? 'public',
        lockedByUser: json['locked_by_user'] == true,
        riskFlags: (json['risk_flags'] as List?)?.whereType<String>().toList() ?? const [],
      );
}

class IpCardActivity {
  const IpCardActivity({
    required this.id,
    required this.name,
    this.date = '',
    this.city = '',
    this.organizer = '',
    this.role = '参与者',
    this.takeaway = '',
    this.verified = false,
    this.visibility = 'public',
    this.lockedByUser = false,
    this.riskFlags = const [],
  });

  final String id;
  final String name;
  final String date;
  final String city;
  final String organizer;
  final String role;
  final String takeaway;
  final bool verified;
  final String visibility;
  final bool lockedByUser;
  final List<String> riskFlags;

  IpCardActivity copyWith({
    String? name,
    String? date,
    String? city,
    String? organizer,
    String? role,
    String? takeaway,
    String? visibility,
    bool? lockedByUser,
  }) =>
      IpCardActivity(
        id: id,
        name: name ?? this.name,
        date: date ?? this.date,
        city: city ?? this.city,
        organizer: organizer ?? this.organizer,
        role: role ?? this.role,
        takeaway: takeaway ?? this.takeaway,
        verified: verified,
        visibility: visibility ?? this.visibility,
        lockedByUser: lockedByUser ?? this.lockedByUser,
        riskFlags: riskFlags,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'date': date,
        'city': city,
        'organizer': organizer,
        'role': role,
        'takeaway': takeaway,
        'verified': verified,
        'visibility': visibility,
        'locked_by_user': lockedByUser,
        'risk_flags': riskFlags,
      };

  factory IpCardActivity.fromJson(Map<String, dynamic> json) => IpCardActivity(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        date: json['date'] as String? ?? '',
        city: json['city'] as String? ?? '',
        organizer: json['organizer'] as String? ?? '',
        role: json['role'] as String? ?? '参与者',
        takeaway: json['takeaway'] as String? ?? '',
        verified: json['verified'] == true,
        visibility: json['visibility'] as String? ?? 'public',
        lockedByUser: json['locked_by_user'] == true,
        riskFlags: (json['risk_flags'] as List?)?.whereType<String>().toList() ?? const [],
      );
}

class IpCardValueOrder {
  const IpCardValueOrder({required this.name, this.keywords = ''});

  final String name;
  final String keywords;

  Map<String, dynamic> toJson() => {'name': name, 'keywords': keywords};

  factory IpCardValueOrder.fromJson(Map<String, dynamic> json) => IpCardValueOrder(
        name: json['name'] as String? ?? '',
        keywords: json['keywords'] as String? ?? '',
      );
}

class IpCardLifeTrait {
  const IpCardLifeTrait({required this.id, required this.title, this.detail = ''});

  final String id;
  final String title;
  final String detail;

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'detail': detail};

  factory IpCardLifeTrait.fromJson(Map<String, dynamic> json) => IpCardLifeTrait(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        detail: json['detail'] as String? ?? '',
      );
}

class IpCardBeyondWork {
  const IpCardBeyondWork({
    this.personaTags = const [],
    this.motto = '',
    this.valueOrder = const [],
    this.traits = const [],
    this.visibility = 'public',
    this.lockedByUser = false,
  });

  final List<String> personaTags;
  final String motto;
  final List<IpCardValueOrder> valueOrder;
  final List<IpCardLifeTrait> traits;
  final String visibility;
  final bool lockedByUser;

  bool get isEmpty => personaTags.isEmpty && motto.trim().isEmpty && valueOrder.isEmpty && traits.isEmpty;

  IpCardBeyondWork copyWith({
    List<String>? personaTags,
    String? motto,
    List<IpCardValueOrder>? valueOrder,
    List<IpCardLifeTrait>? traits,
    String? visibility,
    bool? lockedByUser,
  }) =>
      IpCardBeyondWork(
        personaTags: personaTags ?? this.personaTags,
        motto: motto ?? this.motto,
        valueOrder: valueOrder ?? this.valueOrder,
        traits: traits ?? this.traits,
        visibility: visibility ?? this.visibility,
        lockedByUser: lockedByUser ?? this.lockedByUser,
      );

  Map<String, dynamic> toJson() => {
        'persona_tags': personaTags,
        'motto': motto,
        'value_order': valueOrder.map((e) => e.toJson()).toList(),
        'traits': traits.map((e) => e.toJson()).toList(),
        'visibility': visibility,
        'locked_by_user': lockedByUser,
      };

  factory IpCardBeyondWork.fromJson(Map<String, dynamic> json) => IpCardBeyondWork(
        personaTags: (json['persona_tags'] as List?)?.whereType<String>().toList() ?? const [],
        motto: json['motto'] as String? ?? '',
        valueOrder: [
          for (final item in (json['value_order'] as List? ?? const []).whereType<Map>())
            IpCardValueOrder.fromJson(Map<String, dynamic>.from(item)),
        ],
        traits: [
          for (final item in (json['traits'] as List? ?? const []).whereType<Map>())
            IpCardLifeTrait.fromJson(Map<String, dynamic>.from(item)),
        ],
        visibility: json['visibility'] as String? ?? 'public',
        lockedByUser: json['locked_by_user'] == true,
      );
}

class IpCardTopics {
  const IpCardTopics({
    this.openToTalk = const [],
    this.canHelp = const [],
    this.notInterested = const [],
    this.visibility = 'public',
    this.lockedByUser = false,
  });

  final List<String> openToTalk;
  final List<String> canHelp;
  final List<String> notInterested;
  final String visibility;
  final bool lockedByUser;

  bool get isEmpty => openToTalk.isEmpty && canHelp.isEmpty && notInterested.isEmpty;

  IpCardTopics copyWith({
    List<String>? openToTalk,
    List<String>? canHelp,
    List<String>? notInterested,
    String? visibility,
    bool? lockedByUser,
  }) =>
      IpCardTopics(
        openToTalk: openToTalk ?? this.openToTalk,
        canHelp: canHelp ?? this.canHelp,
        notInterested: notInterested ?? this.notInterested,
        visibility: visibility ?? this.visibility,
        lockedByUser: lockedByUser ?? this.lockedByUser,
      );

  Map<String, dynamic> toJson() => {
        'open_to_talk': openToTalk,
        'can_help': canHelp,
        'not_interested': notInterested,
        'visibility': visibility,
        'locked_by_user': lockedByUser,
      };

  factory IpCardTopics.fromJson(Map<String, dynamic> json) => IpCardTopics(
        openToTalk: (json['open_to_talk'] as List?)?.whereType<String>().toList() ?? const [],
        canHelp: (json['can_help'] as List?)?.whereType<String>().toList() ?? const [],
        notInterested: (json['not_interested'] as List?)?.whereType<String>().toList() ?? const [],
        visibility: json['visibility'] as String? ?? 'public',
        lockedByUser: json['locked_by_user'] == true,
      );
}

class IpCardInboxSuggestion {
  const IpCardInboxSuggestion({
    required this.id,
    required this.targetBlock,
    required this.item,
    required this.reason,
  });

  final String id;
  final String targetBlock;
  final Map<String, dynamic> item;
  final String reason;

  String get previewText => (item['headline'] ?? item['quote'] ?? item['title'] ?? item['name'] ?? '').toString();

  factory IpCardInboxSuggestion.fromJson(Map<String, dynamic> json) => IpCardInboxSuggestion(
        id: json['id'] as String? ?? '',
        targetBlock: json['target_block'] as String? ?? 'opinions',
        item: json['item'] is Map ? Map<String, dynamic>.from(json['item'] as Map) : const {},
        reason: json['reason'] as String? ?? '',
      );
}

class IpCardDraft {
  const IpCardDraft({
    required this.handle,
    this.theme = 'editorial_light',
    this.status = 'draft',
    this.neverMention = const [],
    this.identity = const IpCardIdentity(),
    this.specialties = const [],
    this.experiences = const [],
    this.opinions = const [],
    this.activities = const [],
    this.beyondWork = const IpCardBeyondWork(),
    this.topics = const IpCardTopics(),
    this.inboxSuggestions = const [],
    this.publishedVersion = 0,
    this.publishedHandle = '',
  });

  final String handle;
  final String theme;
  final String status;
  final List<String> neverMention;
  final IpCardIdentity identity;
  final List<IpCardSpecialty> specialties;
  final List<IpCardExperience> experiences;
  final List<IpCardOpinion> opinions;
  final List<IpCardActivity> activities;
  final IpCardBeyondWork beyondWork;
  final IpCardTopics topics;
  final List<IpCardInboxSuggestion> inboxSuggestions;
  final int publishedVersion;
  final String publishedHandle;

  bool get isPublished => status == 'published';

  bool get hasContent =>
      identity.tagline.trim().isNotEmpty ||
      identity.bioParagraphs.isNotEmpty ||
      specialties.isNotEmpty ||
      experiences.isNotEmpty ||
      opinions.isNotEmpty ||
      activities.isNotEmpty;

  factory IpCardDraft.fromJson(Map<String, dynamic> json) => IpCardDraft(
        handle: json['handle'] as String? ?? '',
        theme: json['theme'] as String? ?? 'editorial_light',
        status: json['status'] as String? ?? 'draft',
        neverMention: (json['never_mention'] as List?)?.whereType<String>().toList() ?? const [],
        identity: json['identity'] is Map
            ? IpCardIdentity.fromJson(Map<String, dynamic>.from(json['identity'] as Map))
            : const IpCardIdentity(),
        specialties: [
          for (final item in (json['specialties'] as List? ?? const []).whereType<Map>())
            IpCardSpecialty.fromJson(Map<String, dynamic>.from(item)),
        ],
        experiences: [
          for (final item in (json['experiences'] as List? ?? const []).whereType<Map>())
            IpCardExperience.fromJson(Map<String, dynamic>.from(item)),
        ],
        opinions: [
          for (final item in (json['opinions'] as List? ?? const []).whereType<Map>())
            IpCardOpinion.fromJson(Map<String, dynamic>.from(item)),
        ],
        activities: [
          for (final item in (json['activities'] as List? ?? const []).whereType<Map>())
            IpCardActivity.fromJson(Map<String, dynamic>.from(item)),
        ],
        beyondWork: json['beyond_work'] is Map
            ? IpCardBeyondWork.fromJson(Map<String, dynamic>.from(json['beyond_work'] as Map))
            : const IpCardBeyondWork(),
        topics: json['topics'] is Map
            ? IpCardTopics.fromJson(Map<String, dynamic>.from(json['topics'] as Map))
            : const IpCardTopics(),
        inboxSuggestions: [
          for (final item in (json['inbox_suggestions'] as List? ?? const []).whereType<Map>())
            IpCardInboxSuggestion.fromJson(Map<String, dynamic>.from(item)),
        ],
        publishedVersion: (json['published_version'] as num?)?.toInt() ?? 0,
        publishedHandle: json['published_handle'] as String? ?? '',
      );
}

class IpCardEnvelope {
  const IpCardEnvelope({
    required this.exists,
    required this.draft,
    required this.publicUrl,
    required this.circleUrl,
    required this.publicQrMatrix,
    required this.circleQrMatrix,
    required this.privacyViolations,
    required this.hasBlockers,
    required this.hasWarnings,
  });

  final bool exists;
  final IpCardDraft draft;
  final String publicUrl;
  final String circleUrl;
  final List<String> publicQrMatrix;
  final List<String> circleQrMatrix;
  final List<IpCardPrivacyViolation> privacyViolations;
  final bool hasBlockers;
  final bool hasWarnings;

  factory IpCardEnvelope.fromJson(Map<String, dynamic> json) => IpCardEnvelope(
        exists: json['exists'] == true,
        draft: IpCardDraft.fromJson(
          json['draft'] is Map ? Map<String, dynamic>.from(json['draft'] as Map) : const {},
        ),
        publicUrl: json['public_url'] as String? ?? '',
        circleUrl: json['circle_url'] as String? ?? '',
        publicQrMatrix: (json['public_qr_matrix'] as List?)?.whereType<String>().toList() ?? const [],
        circleQrMatrix: (json['circle_qr_matrix'] as List?)?.whereType<String>().toList() ?? const [],
        privacyViolations: [
          for (final v in (json['privacy_violations'] as List? ?? const []).whereType<Map>())
            IpCardPrivacyViolation.fromJson(Map<String, dynamic>.from(v)),
        ],
        hasBlockers: json['has_blockers'] == true,
        hasWarnings: json['has_warnings'] == true,
      );
}

class IpCardApi {
  static String get _nameHint {
    try {
      return SharedPreferencesUtil().givenName.trim();
    } catch (_) {
      return '';
    }
  }

  static Future<Map<String, dynamic>> _call(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final origin = Env.apiBaseUrl;
    final session = AuthService.instance.captureSessionSnapshot();
    bool current() =>
        Env.apiBaseUrl == origin && session != null && AuthService.instance.isSessionSnapshotCurrent(session);
    if (!current()) throw const IpCardSessionChanged();

    final response = await makeApiCall(
      url: '${origin}v1/ip-card$path',
      headers: body != null ? {'Content-Type': 'application/json'} : {},
      body: body != null ? jsonEncode(body) : '',
      method: method,
      timeout: timeout,
      retries: 0,
      canSend: current,
    );
    if (!current()) throw const IpCardSessionChanged();
    if (response == null) {
      throw const IpCardApiException(0, 'network_error', '网络请求失败，请稍后重试');
    }

    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(utf8.decode(response.bodyBytes));
      if (raw is Map) decoded = Map<String, dynamic>.from(raw);
    } catch (_) {}

    if (response.statusCode == 200 && decoded != null) {
      return decoded;
    }

    final detail = decoded?['detail'];
    if (response.statusCode == 422 && detail is Map) {
      final code = detail['code']?.toString() ?? 'privacy_blocked';
      final violations = [
        for (final v in (detail['violations'] as List? ?? const []).whereType<Map>())
          IpCardPrivacyViolation.fromJson(Map<String, dynamic>.from(v)),
      ];
      throw IpCardPublishException(code: code, violations: violations);
    }

    final errCode = detail is String ? detail : 'http_${response.statusCode}';
    throw IpCardApiException(response.statusCode, errCode);
  }

  static Future<IpCardEnvelope> fetchCard() async {
    final hint = _nameHint;
    final query = hint.isNotEmpty ? '?display_name_hint=${Uri.encodeQueryComponent(hint)}' : '';
    return IpCardEnvelope.fromJson(await _call(query));
  }

  static Future<IpCardEnvelope> generate({String mode = 'initial'}) async {
    final hint = _nameHint;
    return IpCardEnvelope.fromJson(
      await _call(
        '/generate',
        method: 'POST',
        body: {
          'mode': mode,
          if (hint.isNotEmpty) 'display_name_hint': hint,
        },
        timeout: const Duration(seconds: 90),
      ),
    );
  }

  static Future<IpCardEnvelope> patchCard(Map<String, dynamic> patch) async =>
      IpCardEnvelope.fromJson(await _call('', method: 'PATCH', body: patch));

  static Future<IpCardEnvelope> handleInboxSuggestion(String id, String action) async => IpCardEnvelope.fromJson(
        await _call('/inbox/$id', method: 'POST', body: {'action': action}),
      );

  static Future<IpCardEnvelope> publish({String? handle, bool allowSoftWarnings = false}) async =>
      IpCardEnvelope.fromJson(
        await _call(
          '/publish',
          method: 'POST',
          body: {
            if (handle != null) 'handle': handle,
            'allow_soft_warnings': allowSoftWarnings,
          },
        ),
      );

  static Future<IpCardEnvelope> unpublish() async =>
      IpCardEnvelope.fromJson(await _call('/unpublish', method: 'POST', body: const {}));

  static Future<IpCardEnvelope> rotateCircleToken() async =>
      IpCardEnvelope.fromJson(await _call('/rotate-circle-token', method: 'POST', body: const {}));
}

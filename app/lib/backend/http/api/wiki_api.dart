import 'dart:convert';

import 'package:omi/backend/http/api/knowledge_graph_api.dart';
import 'package:omi/backend/http/shared.dart';
import 'package:omi/env/env.dart';
import 'package:omi/pages/memories/widgets/memory_graph_sources.dart';
import 'package:omi/services/auth_service.dart';
import 'package:omi/utils/logger.dart';

class WikiRevision {
  const WikiRevision({
    required this.version,
    required this.changeNote,
    required this.summary,
    this.updatedAt,
  });

  final int version;
  final String changeNote;
  final String summary;
  final String? updatedAt;

  factory WikiRevision.fromJson(Map<String, dynamic> json) => WikiRevision(
        version: (json['version'] as num?)?.toInt() ?? 0,
        changeNote: json['change_note'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
        updatedAt: json['updated_at'] as String?,
      );
}

typedef WikiCitationTarget = ({String conversationId, String segmentId});

class WikiPageSummary {
  const WikiPageSummary({
    required this.id,
    required this.title,
    required this.pageType,
    required this.summary,
    required this.sourceCount,
    required this.version,
    this.updatedAt,
    this.methodologyPoints = const [],
    this.keyFacts = const [],
    this.citations = const [],
    this.citationRefs = const {},
  });

  final String id;
  final String title;
  final String pageType;
  final String summary;
  final int sourceCount;
  final int version;
  final String? updatedAt;
  final List<String> methodologyPoints;
  final List<String> keyFacts;
  final List<RecordingGraphSource> citations;
  final Map<int, WikiCitationTarget> citationRefs;

  Map<String, List<int>> referencesFor(String conversationId) {
    final bySegment = <String, List<int>>{};
    for (final entry in citationRefs.entries) {
      if (entry.value.conversationId == conversationId) {
        (bySegment[entry.value.segmentId] ??= []).add(entry.key);
      }
    }
    return bySegment;
  }

  factory WikiPageSummary.fromJson(Map<String, dynamic> json) {
    final sources = <String, Set<String>>{};
    for (final item in (json['citations'] as List? ?? const []).whereType<Map>()) {
      final id = item['conversation_id'];
      if (id is! String || id.trim().isEmpty) continue;
      sources.putIfAbsent(id, () => <String>{}).addAll(
            (item['segment_ids'] as List? ?? const []).whereType<String>().where((id) => id.trim().isNotEmpty),
          );
    }
    // Old pages only store segments grouped by recording. Their order is unrelated to inline numbers.
    final targets = <int, WikiCitationTarget>{};
    final ambiguous = <int>{};
    for (final item in (json['citation_refs'] as List? ?? const []).whereType<Map>()) {
      final ref = item['ref'];
      final id = item['conversation_id'];
      final segmentId = item['segment_id'];
      if (ref is! int || ref <= 0) continue;
      if (id is! String || segmentId is! String || sources[id]?.contains(segmentId) != true) {
        ambiguous.add(ref);
        continue;
      }
      final target = (conversationId: id, segmentId: segmentId);
      if (targets.putIfAbsent(ref, () => target) != target) ambiguous.add(ref);
    }
    targets.removeWhere((number, _) => ambiguous.contains(number));
    return WikiPageSummary(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      pageType: json['page_type'] as String? ?? 'entity',
      summary: json['summary'] as String? ?? '',
      sourceCount: (json['source_count'] as num?)?.toInt() ?? 0,
      version: (json['version'] as num?)?.toInt() ?? 1,
      updatedAt: json['updated_at'] as String?,
      methodologyPoints: (json['methodology_points'] as List?)?.whereType<String>().toList() ?? const [],
      keyFacts: (json['key_facts'] as List?)?.whereType<String>().toList() ?? const [],
      citations: [
        for (final source in sources.entries) (conversationId: source.key, segmentIds: source.value.toList())
      ],
      citationRefs: targets,
    );
  }
}

class WikiPageDetail extends WikiPageSummary {
  const WikiPageDetail({
    required super.id,
    required super.title,
    required super.pageType,
    required super.summary,
    required super.sourceCount,
    required super.version,
    super.updatedAt,
    super.methodologyPoints,
    super.keyFacts,
    required this.contentMd,
    required this.changeNote,
    required super.citations,
    super.citationRefs,
    required this.linkedNodeIds,
    required this.revisions,
  });

  final String contentMd;
  final String changeNote;
  final List<String> linkedNodeIds;
  final List<WikiRevision> revisions;

  factory WikiPageDetail.fromJson(Map<String, dynamic> json) {
    final page = WikiPageSummary.fromJson(json);
    return WikiPageDetail(
      id: page.id,
      title: page.title,
      pageType: page.pageType,
      summary: page.summary,
      sourceCount: page.sourceCount,
      version: page.version,
      updatedAt: page.updatedAt,
      methodologyPoints: page.methodologyPoints,
      keyFacts: page.keyFacts,
      contentMd: json['content_md'] as String? ?? '',
      changeNote: json['change_note'] as String? ?? '',
      citations: page.citations,
      citationRefs: page.citationRefs,
      linkedNodeIds: (json['linked_node_ids'] as List?)?.whereType<String>().toList() ?? const [],
      revisions: [
        for (final rev in (json['revisions'] as List? ?? const []).whereType<Map>())
          WikiRevision.fromJson(Map<String, dynamic>.from(rev))
      ],
    );
  }
}

class WikiSuggestion {
  const WikiSuggestion({
    required this.pageId,
    required this.title,
    required this.pageType,
    required this.recordingCount,
    required this.degree,
    required this.hasPage,
    this.needsUpdate = false,
    this.nodeId,
  });

  final String pageId;
  final String? nodeId;
  final String title;
  final String pageType;
  final int recordingCount;
  final int degree;
  final bool hasPage;
  final bool needsUpdate;

  factory WikiSuggestion.fromJson(Map<String, dynamic> json) => WikiSuggestion(
        pageId: json['page_id'] as String? ?? '',
        nodeId: json['node_id'] as String?,
        title: json['title'] as String? ?? '',
        pageType: json['page_type'] as String? ?? 'entity',
        recordingCount: (json['recording_count'] as num?)?.toInt() ?? 0,
        degree: (json['degree'] as num?)?.toInt() ?? 0,
        hasPage: json['has_page'] == true,
        needsUpdate: json['needs_update'] == true,
      );
}

class WikiLibraryData {
  const WikiLibraryData({required this.pages, required this.suggestions});

  final List<WikiPageSummary> pages;
  final List<WikiSuggestion> suggestions;
}

class WikiDistillResult {
  const WikiDistillResult({
    required this.compiledCount,
    required this.pages,
    required this.errors,
    this.skippedCount = 0,
    this.alreadyUpToDate = false,
  });

  final int compiledCount;
  final int skippedCount;
  final bool alreadyUpToDate;
  final List<WikiPageSummary> pages;
  final List<String> errors;

  factory WikiDistillResult.fromJson(Map<String, dynamic> json) => WikiDistillResult(
        compiledCount: (json['compiled_count'] as num?)?.toInt() ?? 0,
        skippedCount: (json['skipped_count'] as num?)?.toInt() ?? 0,
        alreadyUpToDate: json['already_up_to_date'] == true,
        pages: [
          for (final page in (json['pages'] as List? ?? const []).whereType<Map>())
            WikiPageSummary.fromJson(Map<String, dynamic>.from(page))
        ],
        errors: (json['errors'] as List?)?.whereType<String>().toList() ?? const [],
      );
}

class WikiConversationSyncResult {
  const WikiConversationSyncResult({
    required this.conversationId,
    required this.compiledCount,
    required this.pages,
    required this.errors,
    this.skippedCount = 0,
    this.alreadyUpToDate = false,
    this.primaryPage,
  });

  final String conversationId;
  final int compiledCount;
  final int skippedCount;
  final bool alreadyUpToDate;
  final List<WikiPageSummary> pages;
  final WikiPageDetail? primaryPage;
  final List<String> errors;

  factory WikiConversationSyncResult.fromJson(Map<String, dynamic> json) {
    final primaryRaw = json['primary_page'];
    return WikiConversationSyncResult(
      conversationId: json['conversation_id'] as String? ?? '',
      compiledCount: (json['compiled_count'] as num?)?.toInt() ?? 0,
      skippedCount: (json['skipped_count'] as num?)?.toInt() ?? 0,
      alreadyUpToDate: json['already_up_to_date'] == true,
      pages: [
        for (final page in (json['pages'] as List? ?? const []).whereType<Map>())
          WikiPageSummary.fromJson(Map<String, dynamic>.from(page))
      ],
      primaryPage: primaryRaw is Map ? WikiPageDetail.fromJson(Map<String, dynamic>.from(primaryRaw)) : null,
      errors: (json['errors'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }
}

class WikiApi {
  static Future<Map<String, dynamic>> _call(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 30),
    int expectedStatus = 200,
  }) async {
    final origin = Env.apiBaseUrl;
    final session = AuthService.instance.captureSessionSnapshot();
    bool current() =>
        Env.apiBaseUrl == origin && session != null && AuthService.instance.isSessionSnapshotCurrent(session);
    if (!current()) throw const KnowledgeGraphSessionChanged();

    final response = await makeApiCall(
      url: '${origin}v1/wiki$path',
      headers: body != null ? {'Content-Type': 'application/json'} : {},
      body: body != null ? jsonEncode(body) : '',
      method: method,
      timeout: timeout,
      retries: 0,
      canSend: current,
    );
    if (!current() || response?.statusCode == 401) throw const KnowledgeGraphSessionChanged();
    if (response == null || response.statusCode != expectedStatus) {
      Logger.debug('Wiki API failed path=$path status=${response?.statusCode}');
      String? detail;
      if (response != null) {
        try {
          final body = jsonDecode(response.body);
          if (body case {'detail': final String code}) detail = code;
        } on FormatException {
          // Intermediary errors may have no JSON body. Preserve their status.
        }
      }
      throw WikiApiException(statusCode: response?.statusCode, detail: detail);
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static Future<WikiLibraryData> listPages({String? pageType}) async {
    final query = pageType != null && pageType.isNotEmpty ? '?page_type=${Uri.encodeQueryComponent(pageType)}' : '';
    final data = await _call('/pages$query');
    final pages = [
      for (final item in (data['pages'] as List? ?? const []).whereType<Map>())
        WikiPageSummary.fromJson(Map<String, dynamic>.from(item))
    ];
    final suggestions = [
      for (final item in (data['suggestions'] as List? ?? const []).whereType<Map>())
        WikiSuggestion.fromJson(Map<String, dynamic>.from(item))
    ];
    return WikiLibraryData(pages: pages, suggestions: suggestions);
  }

  static Future<WikiPageDetail> getPage(String pageId) async {
    final data = await _call('/pages/${Uri.encodeComponent(pageId)}');
    return WikiPageDetail.fromJson(data);
  }

  static Future<WikiPageDetail> compileTopic({
    required String topic,
    String? pageId,
    String? pageType,
    String? nodeId,
    List<String>? conversationIds,
    bool force = false,
  }) async {
    final data = await _call(
      '/pages/compile',
      method: 'POST',
      timeout: const Duration(seconds: 180),
      body: {
        'topic': topic,
        'force': force,
        if (pageId != null) 'page_id': pageId,
        if (pageType != null) 'page_type': pageType,
        if (nodeId != null) 'node_id': nodeId,
        if (conversationIds != null) 'conversation_ids': conversationIds,
      },
    );
    final page = WikiPageDetail.fromJson(data);
    if (pageId != null && page.id != pageId) throw const WikiApiException();
    return page;
  }

  static Future<WikiPageDetail> updatePage(WikiPageDetail page) {
    if (page.id.trim().isEmpty) throw const WikiApiException();
    return compileTopic(
      pageId: page.id,
      topic: page.title,
      pageType: page.pageType,
      nodeId: page.linkedNodeIds.firstOrNull,
      force: true,
    );
  }

  static Future<WikiDistillResult> distill({int maxEntityPages = 2, int maxMethodologies = 3}) async {
    final data = await _call(
      '/distill',
      method: 'POST',
      timeout: const Duration(seconds: 300),
      body: {
        'max_entity_pages': maxEntityPages,
        'max_methodologies': maxMethodologies,
      },
    );
    return WikiDistillResult.fromJson(data);
  }

  static Future<WikiConversationSyncResult> syncConversation(
    String conversationId, {
    int maxPages = 6,
    bool force = false,
  }) async {
    final data = await _call(
      '/conversations/${Uri.encodeComponent(conversationId)}/sync',
      method: 'POST',
      timeout: const Duration(seconds: 300),
      body: {
        'max_pages': maxPages,
        'force': force,
      },
    );
    return WikiConversationSyncResult.fromJson(data);
  }

  static Future<void> deletePage(String pageId) async {
    await _call('/pages/${Uri.encodeComponent(pageId)}', method: 'DELETE');
  }
}

class WikiApiException implements Exception {
  const WikiApiException({this.statusCode, this.detail});

  final int? statusCode;
  final String? detail;
}

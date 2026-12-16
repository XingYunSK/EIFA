import 'package:omi/services/auth/hollamuse_auth.dart';
import 'package:omi/services/hollamuse_session.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:intl/intl.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/env/env.dart';
import 'package:omi/env/environment_profile.dart';

typedef WorkshopJson = Map<String, dynamic>;
typedef WorkshopRecordingDraft = ({String date, String id, String? coverUrl});

class WorkshopFailure implements Exception {
  const WorkshopFailure(this.status, [this.message]);

  final int status;
  final String? message;
}

class WorkshopLink {
  WorkshopLink()
      : id = _randomHex(),
        _verifier = _randomHex();

  final String id;
  final String _verifier;
  final DateTime _expires = DateTime.now().add(const Duration(minutes: 10));

  static String _randomHex() {
    final random = Random.secure();
    return List.generate(32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  static String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

  String get confirmation =>
      (int.parse(_digest('confirm:$_verifier').substring(0, 8), radix: 16) % 1000000).toString().padLeft(6, '0');
  bool get expired => !_expires.isAfter(DateTime.now());

  Uri get url => urlFor(WorkshopApi.origin);

  Uri urlFor(Uri origin) => origin.replace(
        path: '/app/mobile-link',
        queryParameters: {'flow': id, 'challenge': _digest(_verifier)},
      );
}

class WorkshopApi {
  WorkshopApi(this.owner);

  final String owner;
  static final origin = Uri.parse(const String.fromEnvironment('HOLLAMUSE_ORIGIN', defaultValue: AppBrand.website));
  static const _localCertificatePem = String.fromEnvironment('HOLLAMUSE_LOCAL_CA_PEM');
  static const _localCertificateDer = String.fromEnvironment('HOLLAMUSE_LOCAL_CA_DER');
  static const _localWebOrigin = String.fromEnvironment('HOLLAMUSE_LOCAL_WEB_ORIGIN');
  static const _storage = FlutterSecureStorage(iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked));
  static const _notes = '/api/remmy/daily-notes';
  static const _link = '/api/auth/mobile-link';
  http.Client? _client;
  String? _accessToken;
  String? accountId;
  Future<void>? _refreshing;
  bool _closed = false;

  String get _storageKey => 'hollamuse.workshop.${origin.authority}.$owner';
  bool get _current => !_closed && owner.isNotEmpty && SharedPreferencesUtil().uid == owner;
  String? get _centerId => HollamuseAuth.instance.centerAccount(owner);
  bool get usesMainSession => _centerId != null;
  Future<bool> hasCredentials() async => _current && (usesMainSession || await _storage.containsKey(key: _storageKey));

  static Uri? get localWebOrigin =>
      Env.profile == AppEnvironmentProfile.localDev && _localWebOrigin.isNotEmpty ? Uri.parse(_localWebOrigin) : null;

  static http.Client _createClient() {
    if (_localCertificatePem.isEmpty || Env.profile != AppEnvironmentProfile.localDev) return http.Client();

    final context = SecurityContext(withTrustedRoots: false);
    try {
      context.setTrustedCertificatesBytes(base64Decode(_localCertificatePem));
    } on TlsException {
      if (_localCertificateDer.isEmpty) rethrow;
      // Dart's native Apple trust implementation accepts a single DER certificate.
      context.setTrustedCertificatesBytes(base64Decode(_localCertificateDer));
    }
    return IOClient(HttpClient(context: context));
  }

  static String businessDate() =>
      DateFormat('yyyy-MM-dd', 'en') // omi-ux-allow: date-pattern -- HollaMuse business-date API format
          .format(
        DateTime.now().toUtc().add(const Duration(hours: 8)),
      );

  Future<void> exchange(WorkshopLink link) async {
    if (link.expired) throw const WorkshopFailure(410);
    final body = await _send('POST', '$_link/exchange', body: {'flow_id': link.id, 'verifier': link._verifier});
    await _saveSession(body as WorkshopJson);
  }

  Future<void> _saveSession(WorkshopJson body) async {
    if (!_current) throw const WorkshopFailure(401);
    await _storage.write(key: _storageKey, value: body['refresh_token'] as String);
    _accessToken = body['access_token'] as String;
    accountId = body['account_id'] as String;
  }

  Future<void> _refresh() => _refreshing ??= _renew().whenComplete(() => _refreshing = null);

  Future<void> _renew() async {
    final token = await _storage.read(key: _storageKey);
    if (token == null) throw const WorkshopFailure(401);
    final body = await _send('POST', '$_link/refresh', body: {'refresh_token': token});
    await _saveSession(body as WorkshopJson);
  }

  Future<void> disconnect() async {
    if (usesMainSession) throw const WorkshopFailure(409, '请在个人设置中退出当前账号');
    final token = await _storage.read(key: _storageKey);
    if (token != null) await _send('POST', '$_link/revoke', body: {'refresh_token': token});
    await _storage.delete(key: _storageKey);
    _accessToken = null;
    accountId = null;
  }

  void close() {
    _closed = true;
    _client?.close();
  }

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    WorkshopJson? body,
    Map<String, String>? form,
    String? access,
  }) async {
    if (!_current) throw const WorkshopFailure(401);
    if (origin.scheme != 'https' || origin.host.isEmpty) throw const WorkshopFailure(0);
    final uri = origin.replace(path: path, queryParameters: query);
    final http.BaseRequest request;
    if (form != null) {
      request = http.MultipartRequest(method, uri)..fields.addAll(form);
    } else {
      final json = http.Request(method, uri);
      if (body != null) {
        json.headers['Content-Type'] = 'application/json';
        json.body = jsonEncode(body);
      }
      request = json;
    }
    request.followRedirects = false;
    request.headers['Accept'] = 'application/json';
    if (access != null) request.headers['Authorization'] = 'Bearer $access';
    final client = _client ??= _createClient();
    final response = await client.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 35));
    if (!_current) throw const WorkshopFailure(401);
    final code = response.statusCode;
    final json = response.body.isNotEmpty && (response.headers['content-type'] ?? '').contains('application/json')
        ? jsonDecode(utf8.decode(response.bodyBytes))
        : null;
    if (code >= 200 && code < 300) return json;
    final detail = json is WorkshopJson ? json['detail'] : null;
    final message = detail is WorkshopJson ? detail['message'] : detail;
    throw WorkshopFailure(code, message is String ? message : null);
  }

  Future<WorkshopJson> _request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    WorkshopJson? body,
    Map<String, String>? form,
  }) async {
    final account = _centerId;
    if (account != null) {
      final center = HollaMuseSession.instance;
      Future<WorkshopJson> sendCenter(String access) async {
        if (!_current || _centerId != account || origin.origin != HollaMuseSession.origin.origin)
          throw const WorkshopFailure(401);
        accountId = account;
        return await _send(method, path, query: query, body: body, form: form, access: access) as WorkshopJson;
      }

      try {
        final access = await center.token(account);
        try {
          return await sendCenter(access);
        } on WorkshopFailure catch (failure) {
          if (failure.status != 401) rethrow;
          return await sendCenter(await center.token(account, rejected: access));
        }
      } on HollaMuseError catch (error) {
        throw WorkshopFailure(error.status, error.message);
      }
    }
    if (_accessToken == null) await _refresh();
    final usedToken = _accessToken;
    Future<Object?> send() => _send(method, path, query: query, body: body, form: form, access: _accessToken);
    try {
      return (await send()) as WorkshopJson;
    } on WorkshopFailure catch (failure) {
      if (failure.status != 401) rethrow;
      if (usedToken == _accessToken) await _refresh();
      return (await send()) as WorkshopJson;
    }
  }

  Future<WorkshopJson> day({bool generate = false, String? date, String? outputFormat}) {
    date ??= businessDate();
    return _request(
      generate ? 'POST' : 'GET',
      '$_notes/days/$date${generate ? '/generate' : ''}',
      body: generate && outputFormat != null ? {'output_format': outputFormat} : null,
    );
  }

  Future<WorkshopRecordingDraft?> findRecordingDraft(String conversationId, List<String> segmentIds,
      {String? outputFormat}) async {
    final result = await _request('GET', '$_notes/recording-draft', query: {
      'owner_id': owner,
      'conversation_id': conversationId,
      if (segmentIds.length == 1) 'segment_id': segmentIds.single else 'segment_ids': segmentIds,
      'exact_selection': 'true',
      if (outputFormat != null) 'output_format': outputFormat,
    });
    return switch (result) {
      {'date': final String date, 'draft_id': final String id} => (
          date: date,
          id: id,
          coverUrl: result['cover_url'] as String?
        ),
      {'date': null, 'draft_id': null} => null,
      _ => throw const FormatException('Invalid recording draft lookup'),
    };
  }

  Future<WorkshopRecordingDraft?> findAnalysisDraft(
    String conversationId,
    String analysisKey,
    String contentHash, {
    String? outputFormat,
  }) async {
    final WorkshopJson result;
    try {
      result = await _request('GET', '$_notes/analysis-draft', query: {
        'owner_id': owner,
        'conversation_id': conversationId,
        'analysis_key': analysisKey,
        'content_hash': contentHash,
        if (outputFormat != null) 'output_format': outputFormat,
      });
    } on WorkshopFailure catch (failure) {
      // Older HollaMuse gateways without the analysis-draft lookup route return 404;
      // treat that as "no pre-existing draft" so the Workshop day view still loads.
      if (failure.status == 404) return null;
      rethrow;
    }
    return switch (result) {
      {'date': final String date, 'draft_id': final String id} => (date: date, id: id, coverUrl: null),
      {'date': null, 'draft_id': null} => null,
      _ => throw const FormatException('Invalid analysis draft lookup'),
    };
  }

  Future<WorkshopJson> createFromRecording({
    required String conversationId,
    required List<String> segmentIds,
    required String date,
    String? skillId,
    String? outputFormat,
    String? analysisKey,
    String? analysisContent,
  }) async {
    final targetAccount = _centerId ?? await _legacyAccountId();
    final proof = analysisKey == null
        ? await issueWorkshopClip(conversationId, segmentIds, targetAccount)
        : await issueWorkshopAnalysis(conversationId, targetAccount, analysisKey, analysisContent!);
    return _request('POST', '$_notes/days/$date/recording-clip', body: {
      'proof': proof,
      if (skillId != null) 'skill_id': skillId,
      if (outputFormat != null) 'output_format': outputFormat,
    });
  }

  ({WorkshopJson topic, WorkshopJson draft})? analysisDraft(
    WorkshopJson day,
    String conversationId,
    String analysisKey,
    String contentHash, {
    String? draftId,
    String? outputFormat,
  }) {
    for (final topic in [...workshopRows(day['topics']), ...workshopRows(day['previous_topics'])]) {
      for (final draft in workshopRows(topic['drafts'])) {
        if (draftId != null && draft['id'] != draftId) continue;
        if (outputFormat != null && draft['output_format'] != outputFormat) continue;
        if (workshopRows(draft['sources']).any((source) =>
            source['system'] == 'omi_analysis' &&
            source['owner_id'] == owner &&
            source['conversation_id'] == conversationId &&
            source['analysis_key'] == analysisKey &&
            source['content_hash'] == contentHash)) {
          return (topic: topic, draft: draft);
        }
      }
    }
    return null;
  }

  Future<String> _legacyAccountId() async {
    if (accountId == null) await _refresh();
    return accountId!;
  }

  ({WorkshopJson topic, WorkshopJson draft})? recordingDraft(
      WorkshopJson day, String conversationId, List<String> segmentIds,
      {String? draftId, String? outputFormat}) {
    for (final topic in [...workshopRows(day['topics']), ...workshopRows(day['previous_topics'])]) {
      for (final draft in workshopRows(topic['drafts'])) {
        if (draftId != null && draft['id'] != draftId) continue;
        if (outputFormat != null && draft['output_format'] != outputFormat) continue;
        final recordingSources = workshopRows(draft['sources']).where((source) => source['system'] == 'omi');
        final matchingIds = {
          for (final source in recordingSources)
            if (source['owner_id'] == owner && source['conversation_id'] == conversationId) source['segment_id'],
        };
        if (recordingSources.length == segmentIds.length && matchingIds.containsAll(segmentIds)) {
          return (topic: topic, draft: draft);
        }
      }
    }
    return null;
  }

  Future<WorkshopJson> settings() => _request('GET', '$_notes/settings');
  Future<WorkshopJson> saveSettings(WorkshopJson settings) => _request('PUT', '$_notes/settings', body: settings);

  Future<WorkshopJson?> scheduledContent(String id) async {
    try {
      return await _request('GET', '/api/contents/${Uri.encodeComponent(id)}');
    } on WorkshopFailure catch (failure) {
      if (failure.status == 404) return null;
      rethrow;
    }
  }

  Future<WorkshopJson> saveDraft(
    String id,
    String title,
    String body, {
    required List<String> pages,
    required List<String> tags,
    int? coverTaskId,
  }) =>
      _request('PUT', '$_notes/drafts/${Uri.encodeComponent(id)}', body: {
        'title': title,
        'body': body,
        'pages': pages,
        'tags': tags,
        if (coverTaskId != null) 'cover_task_id': coverTaskId,
      });

  Future<WorkshopJson> scheduleDraft(String id, DateTime scheduledAt) => _request(
        'POST',
        '$_notes/drafts/${Uri.encodeComponent(id)}/schedule',
        query: {
          'scheduled_at':
              DateFormat('yyyy-MM-dd HH:mm:ss', 'en') // omi-ux-allow: date-pattern -- HollaMuse API wire format
                  .format(scheduledAt),
        },
      );

  Future<List<WorkshopJson>> coverOptions() async =>
      workshopRows((await _request('GET', '$_notes/cover-options'))['items']);

  Future<WorkshopJson> createCover(String topicId) =>
      _request('POST', '$_notes/topics/${Uri.encodeComponent(topicId)}/cover');

  Future<List<WorkshopJson>> contents() async {
    final contents = <WorkshopJson>[];
    while (true) {
      final page =
          await _request('GET', '/api/contents/page', query: {'limit': '50', 'offset': contents.length.toString()});
      final items = workshopRows(page['items']);
      contents.addAll(items);
      if (!(page['has_more'] as bool)) return contents;
      if (items.isEmpty) throw const FormatException('An incomplete content page contained no items');
    }
  }

  Future<int> countScheduledContents() async {
    final month = DateFormat('yyyy-MM', 'en') // omi-ux-allow: date-pattern -- HollaMuse calendar month query
        .format(DateTime.now());
    final response = await _request('GET', '/api/contents/schedule-count', query: {'month': month});
    return response['total'] as int;
  }

  Future<WorkshopJson> saveContent({
    String? id,
    required String title,
    required String platform,
    String? account,
    required DateTime date,
    bool assignSchedule = false,
  }) =>
      _request(id == null ? 'POST' : 'PUT', id == null ? '/api/contents/' : '/api/contents/${Uri.encodeComponent(id)}',
          form: {
            'title': title,
            'platform': platform,
            if (id == null || account != null) 'account_name': account ?? '',
            'scheduled_at': _scheduleTimestamp(date),
            if (assignSchedule) 'status': 'scheduled',
          });

  Future<WorkshopJson> rescheduleContent(String id, DateTime date) =>
      _request('PUT', '/api/contents/${Uri.encodeComponent(id)}', form: {
        'scheduled_at': _scheduleTimestamp(date),
      });

  String _scheduleTimestamp(DateTime date) =>
      DateFormat('yyyy-MM-dd HH:mm:ss', 'en') // omi-ux-allow: date-pattern -- HollaMuse API wire format
          .format(date);

  Future<WorkshopJson> markPublished(String id) =>
      _request('PUT', '/api/contents/${Uri.encodeComponent(id)}/status', query: {'status': 'published'});

  Future<WorkshopJson> skillOptions() async {
    late final WorkshopJson options;
    late final List<WorkshopJson> runtimeSkills;
    try {
      final results = await Future.wait<Object>([
        _request('GET', '/api/skills/selector-options'),
        _publishedRuntimeSkills(),
      ]);
      options = results[0] as WorkshopJson;
      runtimeSkills = results[1] as List<WorkshopJson>;
    } on WorkshopFailure catch (failure) {
      if (failure.status != 401) rethrow;
      return _publicSkillOptions();
    }
    return _mergeSkillOptions(options, runtimeSkills);
  }

  Future<WorkshopJson> _publicSkillOptions() async {
    final results = await Future.wait<Object?>([
      _send('GET', '/api/skills/categories'),
      _send('GET', '/api/skills/sources'),
      _send('GET', '/api/skills/public', query: {'limit': '100', 'skip': '0'}),
      _publishedRuntimeSkills(authenticated: false),
    ]);
    final categories = results[0] as WorkshopJson? ?? const {};
    final sources = results[1] as WorkshopJson? ?? const {};
    final publicSkills = results[2] as WorkshopJson? ?? const {};
    final runtimeSkills = results[3] as List<WorkshopJson>;
    return _mergeSkillOptions(
      {
        'categories': categories['categories'] ?? const [],
        'sources': sources['sources'] ?? const [],
        'package_skills': const [],
        'official_skills': const [],
        'my_skills': const [],
        'public_skills': publicSkills['items'] ?? const [],
      },
      runtimeSkills,
    );
  }

  WorkshopJson _mergeSkillOptions(WorkshopJson options, List<WorkshopJson> runtimeSkills) {
    final categories = workshopRows(options['categories']).map((category) => category['key']).toSet();
    // Discovery keeps the first row per scoped reference, then applies the selected ownership filter.
    final byReference = <String, WorkshopJson>{};
    for (final (rows, isOwner) in [
      (options['package_skills'], false),
      (runtimeSkills, false),
      (options['official_skills'], false),
      (options['my_skills'], true),
      (options['public_skills'], false),
    ]) {
      for (final skill in workshopRows(rows)) {
        if ((skill['id'] as String).isEmpty) continue;
        byReference.putIfAbsent(
            skill['ref_id'] as String,
            () => {
                  ...skill,
                  'is_owner': isOwner,
                  'category': categories.contains(skill['category']) ? skill['category'] : 'custom',
                });
      }
    }
    return {
      'categories': options['categories'],
      'sources': options['sources'],
      'shared_skills': [
        for (final skill in byReference.values)
          if (skill['is_official'] == true ||
              skill['is_builtin'] == true ||
              skill['is_shared'] == true ||
              skill['visibility'] == 'public')
            skill,
      ],
      'my_skills': [
        for (final skill in byReference.values)
          if (skill['is_owner'] == true) skill,
      ],
    };
  }

  Future<List<WorkshopJson>> _publishedRuntimeSkills({bool authenticated = true}) async {
    final skills = <WorkshopJson>[];
    var skip = 0;
    while (true) {
      const path = '/api/runtime-skills';
      final query = {
        'limit': '200',
        'skip': skip.toString(),
      };
      final page = authenticated
          ? await _request('GET', path, query: query)
          : (await _send('GET', path, query: query)) as WorkshopJson;
      final items = workshopRows(page['items']);
      skills.addAll(items);
      final total = page['total'] as int;
      if (skills.length >= total) return skills;
      if (items.isEmpty) throw const FormatException('An incomplete skill page contained no items');
      skip += items.length;
    }
  }

  Future<WorkshopJson> skill(String id) async {
    try {
      return await _request('GET', '/api/skills/chat-detail/${Uri.encodeComponent(id)}');
    } on WorkshopFailure catch (failure) {
      if (failure.status == 401 && id.startsWith('user:')) {
        final detail = await _send('GET', '/api/skills/public/${Uri.encodeComponent(id.substring(5))}') as WorkshopJson;
        final content = (detail['content_markdown'] as String?)?.trim().isNotEmpty == true
            ? detail['content_markdown'] as String
            : (detail['description'] as String? ?? '');
        return {'content': content, ...detail};
      }
      rethrow;
    }
  }

  Future<List<String>> hotPlatforms() async {
    final response = await _request('GET', '/api/overview/hot-source-config');
    return List<String>.from((response['data'] as WorkshopJson)['platforms'] as List);
  }

  Future<WorkshopJson> hotHistory(String platform) =>
      _request('GET', '/api/overview/historical-hot', query: {'platform': platform, 'hours': '168', 'limit': '50'});

  Future<WorkshopJson> createTrendDraft({
    required String title,
    required String description,
    required String content,
    required String platform,
    required String source,
    required String url,
  }) =>
      _request('POST', '/api/contents/', form: {
        'title': title,
        'description': description,
        'content': content,
        'category': '热点选题',
        'platform': platform,
        'account_name': '',
        'status': 'draft',
        'material_source': source,
        if (url.isNotEmpty) 'material_description': url,
      });

  Future<WorkshopJson> hot(List<String> platforms) => _request('GET', '/api/overview/multi-platform-hot', query: {
        'platform': platforms.join(','),
        'size': '50',
        'brand_id': '__none__',
      });
}

List<WorkshopJson> workshopRows(Object? value) => List<WorkshopJson>.from(value as List);

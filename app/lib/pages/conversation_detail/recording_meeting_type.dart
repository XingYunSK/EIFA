import 'package:flutter/material.dart';

String? recordingMeetingType(BuildContext context, String? type) {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  return switch (type) {
    'interview' => zh ? '访谈' : 'Interview',
    'investor' => zh ? '投资人对谈' : 'Investor meeting',
    'intro' => zh ? '初次对谈' : 'Introduction',
    'sales' => zh ? '销售对谈' : 'Sales conversation',
    'customer' => zh ? '客户对谈' : 'Customer conversation',
    'one_on_one' => zh ? '一对一' : 'One-on-one',
    'team_sync' => zh ? '团队同步' : 'Team sync',
    'planning' => zh ? '计划讨论' : 'Planning',
    'demo' => zh ? '演示' : 'Demo',
    'social' => zh ? '社交对话' : 'Social conversation',
    _ => null,
  };
}

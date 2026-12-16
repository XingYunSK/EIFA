import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';

/// A day group header in the conversation list: "Today", "Yesterday", "Wed, Sep 23", and the year
/// when it is not the current one (hub audit #16). Today gets a header too.
class DateListItem extends StatelessWidget {
  final bool isFirst;
  final DateTime date;

  const DateListItem({super.key, required this.date, required this.isFirst});

  @override
  Widget build(BuildContext context) {
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, isFirst ? 4 : (ios ? 12 : 10), 16, ios ? 4 : 0),
      child: Semantics(
        header: true,
        child: Text(
          OmiDateFormat.of(context).dayHeader(date),
          style: ios
              ? TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: HmColors.textSecondary)
              : OmiType.body.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

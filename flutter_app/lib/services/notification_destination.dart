import 'dart:convert';

import 'package:flutter/foundation.dart';

enum NotificationTarget { letter, group, approvals }

/// Holds the latest tap until the authenticated home can present it.
class NotificationDestination {
  const NotificationDestination(this.target, [this.id]);

  final NotificationTarget target;
  final int? id;

  static final pending = ValueNotifier<NotificationDestination?>(null);

  static void receive(Map<String, dynamic> data) {
    final target = switch (data['route']) {
      'chat' => NotificationTarget.letter,
      'group_chat' => NotificationTarget.group,
      'douyin_approvals' => NotificationTarget.approvals,
      _ => null,
    };
    if (target == null) return;
    if (target == NotificationTarget.approvals) {
      pending.value =
          const NotificationDestination(NotificationTarget.approvals);
      return;
    }
    final field =
        target == NotificationTarget.letter ? 'character_id' : 'group_id';
    final id = int.tryParse(data[field]?.toString() ?? '');
    if (id != null && id > 0) {
      pending.value = NotificationDestination(target, id);
    }
  }

  static void receivePayload(String? payload) {
    if (payload == null || payload.isEmpty) return;
    try {
      final data = jsonDecode(payload);
      if (data is Map<String, dynamic>) receive(data);
    } on FormatException {
      // Other notifications can carry an unrelated payload.
    }
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Files opened through the iOS share/open-in flow are copied into the app's
/// sandbox before they reach Dart. Consumers can drain the queue after their
/// own services are ready, and each item is deleted after successful handling.
class ExternalDocumentInbox {
  ExternalDocumentInbox({
    TargetPlatform? platform,
    EventChannel? channel,
  }) : _platform = platform ?? defaultTargetPlatform,
       _channel = channel ?? const EventChannel('cc.baka.music/documents/events');

  static final instance = ExternalDocumentInbox();

  final TargetPlatform _platform;
  final EventChannel _channel;
  final _pending = <ExternalDocument>[];
  StreamSubscription<dynamic>? _subscription;

  bool get isSupported => _platform == TargetPlatform.iOS;

  Future<void> initialize() async {
    if (!isSupported || _subscription != null) return;
    _subscription = _channel.receiveBroadcastStream().listen(
      (event) {
        final map = Map<String, dynamic>.from(event as Map);
        _pending.add(ExternalDocument.fromMap(map));
      },
      onError: (error, stackTrace) {},
    );
  }

  List<ExternalDocument> takePending() {
    final result = List<ExternalDocument>.of(_pending);
    _pending.clear();
    return result;
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
    _pending.clear();
  }
}

class ExternalDocument {
  const ExternalDocument({
    required this.name,
    required this.path,
    this.error,
  });

  factory ExternalDocument.fromMap(Map<String, dynamic> map) => ExternalDocument(
    name: map['name']?.toString() ?? 'document',
    path: map['path']?.toString() ?? '',
    error: map['error']?.toString(),
  );

  final String name;
  final String path;
  final String? error;

  bool get isReadable => error == null && path.isNotEmpty && File(path).existsSync();

  Future<void> delete() async {
    if (path.isEmpty) return;
    try {
      await File(path).delete();
    } on FileSystemException {
      // The inbox is best-effort cleanup; a later startup can remove stale files.
    }
  }
}

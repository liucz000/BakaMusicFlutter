/// UI-facing state excludes the submitted credential-bearing plugin URL.
class PhoneImportAddress {
  const PhoneImportAddress({required this.name, required this.url});
  final String name;
  final String url;
}

class PhoneImportStatus {
  const PhoneImportStatus({
    required this.sessionId,
    required this.state,
    required this.addresses,
    required this.expiresInSeconds,
    this.submissionId,
    this.sourceHost,
  });
  final String sessionId;
  final String state;
  final List<PhoneImportAddress> addresses;
  final int expiresInSeconds;
  final String? submissionId;
  final String? sourceHost;
}

class PhoneImportPreviewItem {
  const PhoneImportPreviewItem({
    required this.name,
    required this.author,
    required this.version,
    required this.kind,
    this.format = 'v2',
  });
  final String name;
  final String author;
  final String version;
  final String kind;
  final String format;
}

class PhoneImportPreview {
  const PhoneImportPreview({required this.id, required this.items});
  final String id;
  final List<PhoneImportPreviewItem> items;
}

/// One foreground panel owns one client. Stop is idempotent and prevents late
/// start/download results from publishing after dismissal or backgrounding.
abstract class PhonePluginImportClient {
  Future<PhoneImportStatus> start();
  Future<PhoneImportStatus> poll();
  Future<PhoneImportPreview> preview(
    String submissionId, {
    String kind = 'auto',
  });
  Future<void> install(PhoneImportPreview preview);
  Future<void> reject(String submissionId);
  Future<void> stop();
}

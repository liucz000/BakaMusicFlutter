import 'dart:io';

import 'download_cancellation.dart';

/// Each managed redirect is another dispatch boundary. Never allow an automatic
/// redirect to bypass the original workspace permit or forward credentials to
/// a different origin. Legacy callers retain HttpClient's redirect behavior.
Future<HttpClientResponse> sendDownloadRequest({
  required HttpClient client,
  required Uri uri,
  required Map<String, String> headers,
  Future<void> Function()? checkAdmission,
  DownloadCancellationToken? cancellation,
  Duration timeout = const Duration(seconds: 30),
}) async {
  var target = uri;
  var requestHeaders = Map<String, String>.from(headers);
  for (var redirect = 0; ; redirect++) {
    cancellation?.throwIfCancelled();
    await checkAdmission?.call();
    cancellation?.throwIfCancelled();
    final request = await client.getUrl(target);
    if (checkAdmission != null) request.followRedirects = false;
    for (final header in requestHeaders.entries) {
      request.headers.set(header.key, header.value);
    }
    await checkAdmission?.call();
    cancellation?.throwIfCancelled();
    final response = await request.close().timeout(timeout);
    await checkAdmission?.call();
    cancellation?.throwIfCancelled();
    final location = response.headers.value(HttpHeaders.locationHeader);
    if (checkAdmission == null || !response.isRedirect || location == null) {
      return response;
    }
    if (redirect >= 10) throw StateError('download_redirect_limit');
    final next = target.resolve(location);
    if (next.scheme != 'http' && next.scheme != 'https') {
      throw StateError('download_invalid_redirect');
    }
    if (next.origin != target.origin) {
      requestHeaders.removeWhere(
        (key, _) => const {
          'authorization',
          'proxy-authorization',
          'cookie',
          'cookie2',
        }.contains(key.toLowerCase()),
      );
    }
    await response.drain<void>();
    await checkAdmission();
    cancellation?.throwIfCancelled();
    target = next;
  }
}

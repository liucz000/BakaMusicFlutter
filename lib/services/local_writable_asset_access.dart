import 'local_library_service.dart';

/// Optional original-file write access for a [LocalAsset].
///
/// The authorized original remains bound until [operation] finishes. Platform
/// adapters must not substitute a copied music file when access is refused.
abstract interface class LocalWritableAssetAccess {
  Future<T> write<T>(String assetId, Future<T> Function() operation);
}

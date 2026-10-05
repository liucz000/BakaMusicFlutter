import 'package:baka_music/services/android_original_music.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const root = 'content://provider/tree/opaque';
const parent = '$root/document/parent';
const music = '$root/document/music';
const lrc = '$root/document/lyric';
const trans = '$root/document/translation';
const filesChannel = MethodChannel('test/tree-lyric-files');
const treeChannel = MethodChannel('test/tree-lyric-parent');

class Library extends Fake implements LocalLibraryService {
  bool single = false;
  bool failParse = false;
  final held = <String>[];
  final calls = <String>[];
  @override
  Future<LocalAsset> asset(String id) async => LocalAsset.fromJson({
    'id': 'asset',
    'trackId': 'track',
    'sourceId': 'source',
    'available': true,
    'metadataRevision': 0,
    'observed': {'locator': music, 'size': 1, 'modifiedMs': 1},
  });
  @override
  Future<LocalSource> source(String id) async => LocalSource.fromJson({
    'id': 'source',
    'label': 'Music',
    'kind': 'documentTree',
    'availability': 'available',
    'generation': '7',
    'grantRef': single
        ? 'android-original-document-v1:$music'
        : '${LocalLibraryService.documentTreePrefix}$root',
  });
  @override
  Future<void> bindTreeDocument(String id, int fd, String name) async {
    calls.add('bind');
  }

  @override
  Future<void> bindDocument(String id, int fd) async {
    calls.add('bind');
  }

  @override
  Future<void> releaseDocument(String id) async {
    calls.add('release');
  }

  @override
  Future<Map<String, dynamic>> documentLyricsContext(String id) async {
    expect(held, [music]);
    return {'uri': root, 'parentUri': parent, 'name': 'Original.mp3'};
  }

  @override
  Future<List<Map<String, dynamic>>> selectDocumentLyrics(
    String id,
    String parentUri,
    List<Map<String, dynamic>> entries,
  ) async {
    expect(parentUri, parent);
    expect(entries, [
      {'uri': lrc, 'name': 'Original.LRC'},
      {'uri': trans, 'name': 'Original.translation.lrc'},
    ]);
    return [
      {'uri': lrc},
      {'uri': trans},
    ];
  }

  @override
  Future<Map<String, dynamic>> resolveDocumentLyrics(
    String id,
    List<Map<String, dynamic>> entries,
  ) async {
    calls.add('parse');
    expect(held.first, music);
    expect(entries.map((e) => e['uri']), held.skip(1));
    if (failParse) throw StateError('native_parse');
    return {
      'lyrics': {'source': entries.isEmpty ? 'embedded' : 'sidecar'},
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in [
    'normal',
    'missing-sidecar',
    'parse-error',
    'listing-error',
    'single',
  ]) {
    test('tree lyric scope and original lifetime: $mode', () async {
      final library = Library()
        ..single = mode == 'single'
        ..failParse = mode == 'parse-error';
      final closed = <String>[];
      final queried = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(filesChannel, (call) async {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            if (call.method == 'open') {
              final uri = args['uri'] as String;
              if (mode == 'missing-sidecar' && uri == lrc) {
                throw PlatformException(code: 'original_music_unavailable');
              }
              library.held.add(uri);
              return {
                'uri': uri,
                'token': uri,
                'fd': 20 + library.held.length,
                'name': 'Original.mp3',
              };
            }
            if (call.method == 'close') {
              expect(args['token'], library.held.last);
              closed.add(library.held.removeLast());
              return null;
            }
            fail('unexpected file method');
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(treeChannel, (call) async {
            queried.add(call.method);
            expect(call.method, 'siblings');
            expect(call.arguments, {'uri': root, 'parentUri': parent});
            if (mode == 'listing-error') {
              throw PlatformException(code: 'original_music_unavailable');
            }
            return [
              {'uri': lrc, 'name': 'Original.LRC'},
              {'uri': trans, 'name': 'Original.translation.lrc'},
            ];
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(filesChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(treeChannel, null);
      });
      var embedded = 0;
      final access = AndroidOriginalMusicAccess(
        library,
        channel: filesChannel,
        treeChannel: treeChannel,
      );
      final read = access.readLyrics('asset', () async {
        embedded++;
        return {
          'lyrics': {'source': 'embedded'},
        };
      });
      if (mode == 'parse-error') {
        await expectLater(read, throwsStateError);
      } else {
        final result = await read;
        expect(
          result['lyrics']['source'],
          mode == 'single' || mode == 'listing-error' ? 'embedded' : 'sidecar',
        );
      }
      expect(library.held, isEmpty);
      expect(library.calls.last, 'release');
      expect(closed.last, music);
      expect(embedded, mode == 'single' || mode == 'listing-error' ? 1 : 0);
      expect(queried, mode == 'single' ? isEmpty : ['siblings']);
      if (mode == 'normal' || mode == 'parse-error') {
        expect(closed, [trans, lrc, music]);
      }
      if (mode == 'missing-sidecar') expect(closed, [trans, music]);
    });
  }
}

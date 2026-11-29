import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/model/music_comment.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'provider images cross native normalization into Dart comments',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'comment-images-',
      );
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(directory.path);
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      addTearDown(() async {
        await bridge.removePlugins(
          bridge.installedPlugins.map((row) => row['id']!),
        );
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      await bridge.importPlugin(
        'comment-images.js',
        v2Fixture(
          id: 'fixture.comment-images',
          capabilities: ['comments.list'],
          handlers: '''comments: {list: async () => ({items: [{
          id: 'image-only', comment: '',
          images: [{url:'http://images.example/original.jpg',
            thumbnailUrl:'https://images.example/thumbnail.jpg',width:800,height:1200}],
          replies: [{id:'reply',images:['https://images.example/reply.gif']}],
          quote: {id:'quote',images:[{url:'https://images.example/quote.webp'}]}
        }, {id:'text-only',comment:'Still visible'}],nextCursor:null})}''',
        ),
      );
      final page = await bridge.getMusicComments(
        Track(providerId: 'fixture.comment-images', id: 42, title: 'Song'),
        null,
        MusicCommentSort.hot,
      );
      expect(page.items, hasLength(2));
      final comment = page.items.first;
      expect(comment.content, isEmpty);
      expect(comment.images.single.url, 'http://images.example/original.jpg');
      expect(
        comment.images.single.thumbnailUrl,
        'https://images.example/thumbnail.jpg',
      );
      expect(comment.images.single.width, 800);
      expect(comment.images.single.height, 1200);
      expect(
        comment.replies.single.images.single.url,
        'https://images.example/reply.gif',
      );
      expect(
        comment.quote!.images.single.url,
        'https://images.example/quote.webp',
      );
      expect(page.items.last.images, isEmpty);
      expect(page.items.last.content, 'Still visible');
      expect(page.isEnd, isTrue);
    },
  );
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/rust/bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('FFI: Cheerio document text used by Kugou album search', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('cheerio-album-regression.js', r'''
const {load}=require('cheerio');
module.exports={platform:'Album regression',search:async(q,page,type)=>({
  isEnd:true,data:['<em>Jay</em> &amp; friends','plain title','','前<em>中文</em>后'].map((title,id)=>({id,title:load(title).text()}))
}),selection:()=>{const $=load('<p>One</p><p>Two</p>');return [$.text($('p')),$('p').text()];}};
''');
    final result = await bridge.callEntry('Album regression', 'search', [
      'Jay',
      1,
      'album',
    ]) as Map;
    expect((result['data'] as List).map((v) => v['title']), [
      'Jay & friends',
      'plain title',
      '',
      '前中文后',
    ]);
    expect(await bridge.callEntry('Album regression', 'selection', []), [
      'OneTwo',
      'OneTwo',
    ]);
  });
}

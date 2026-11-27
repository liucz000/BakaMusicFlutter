import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/rust/bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('strict host rejects npm DOM and retains generic native HTML decoding', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    const manifest =
        "{apiVersion:2,kind:'provider',id:'test.text',name:'Text',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['search']}";
    await expectLater(
      bridge.importPlugin(
        'legacy-dom.js',
        "// @baka-provider 2\nconst {load}=require('cheerio');module.exports={manifest:$manifest,handlers:{search:()=>({items:[],nextCursor:null})}}",
      ),
      throwsA(isA<RustBridgeException>()),
    );
    expect(bridge.pluginCatalog, isEmpty);
    await bridge.importPlugin(
      'text.js',
      "// @baka-provider 2\nmodule.exports={manifest:$manifest,handlers:{search:(r,sdk)=>({items:['Jay &amp; friends','plain title','','&#21069;&#20013;&#25991;&#21518;'].map((title,id)=>({id,title:sdk.text.decodeHtml(title)})),nextCursor:null})}}",
    );
    final (tracks, next) = await bridge.search('test.text', 'Jay', null);
    expect(tracks.map((t) => t.title), [
      'Jay & friends',
      'plain title',
      '',
      '前中文后',
    ]);
    expect(next, isNull);
    await bridge.removePlugin('test.text');
  });
}

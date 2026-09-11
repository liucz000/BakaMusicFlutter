import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('bootstrap without persisted registry retains explicitly supplied sources', () async {
    SharedPreferences.setMockInitialValues({});
    await expectLater(
      RustBridge.ensure({
        'bad': "module.exports={platform:'Bad',get author(){throw Error('bad catalog')}}",
      }),
      throwsA(anything),
    );
    expect(RustBridge.isReady, isFalse);
    final bridge = await RustBridge.ensure({
      'seed':
          "module.exports={platform:'Seed',search:()=>({data:[],isEnd:true})}",
    });
    expect(bridge.pluginCatalog.single.id, 'seed');
    expect(bridge.platforms, ['Seed']);
    expect((await bridge.search('Seed', 'hello', 1)).$2, isTrue);
  });
}

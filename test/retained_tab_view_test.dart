import 'package:baka_music/ui/shell/retained_tab_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class Probe extends StatefulWidget {
  const Probe(this.index, this.mounts, {super.key});
  final int index;
  final List<int> mounts;
  @override
  State<Probe> createState() => _ProbeState();
}

class _ProbeState extends State<Probe> {
  int count = 0;
  @override
  void initState() {
    super.initState();
    widget.mounts.add(widget.index);
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => count++),
    child: Text('${widget.index}:$count'),
  );
}

void main() {
  for (final reduced in [false, true]) {
    testWidgets(
      'tabs mount once on demand and retain state (reduced=$reduced)',
      (tester) async {
        final mounts = <int>[];
        var selected = 0;
        late StateSetter update;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: reduced),
                  child: RetainedTabView(
                    index: selected,
                    children: [for (var i = 0; i < 3; i++) Probe(i, mounts)],
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(mounts, [0]);
        await tester.tap(find.text('0:0'));
        await tester.pump();
        update(() => selected = 1);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        update(() => selected = 2);
        await tester.pumpAndSettle();
        expect(mounts, [0, 1, 2]);
        expect(find.text('2:0'), findsOneWidget);
        update(() => selected = 0);
        await tester.pumpAndSettle();
        expect(find.text('0:1'), findsOneWidget);
        expect(mounts, [0, 1, 2]);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

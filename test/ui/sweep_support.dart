import 'package:flutter_test/flutter_test.dart';

import 'encore_world.dart';
import 'ui_harness.dart';

/// Sweeps [scenes] through every size and text scale in one world.
void sweepScreens(
  String name,
  List<Scene Function(EncoreWorld world)> scenes, {
  Shelf shelf = Shelf.typical,
}) {
  testWidgets(name, (tester) async {
    final world = (await tester.runAsync(
      () => EncoreWorld.open(shelf: shelf),
    ))!;
    addTearDown(world.close);
    // Lazily, because making a scene can change the world it is shown in.
    await sweep(
      tester,
      scenes.map((scene) => scene(world)),
      wrap: world.wrap,
      extraDevices: const [desktop],
      minTarget: 32,
      // As wide as the audio in it is long.
      smallByNature: ' clip',
    );
  });
}

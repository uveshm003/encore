import 'package:encore/ui/screens/settings_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'encore_world.dart';
import 'ui_harness.dart';

/// Random use of the whole app, with audio running. See [monkey].
///
/// To go looking for trouble rather than guard against it, run more:
///
///     MONKEY_RUNS=100 flutter test test/ui/monkey_test.dart
void main() {
  for (var seed = 0; seed < monkeyRuns(6); seed++) {
    testWidgets('random use, seed $seed', (tester) async {
      final world = (await tester.runAsync(
        () => EncoreWorld.open(
          shelf: Shelf.values[seed % Shelf.values.length],
          onboarded: seed.isOdd,
        ),
      ))!;
      addTearDown(world.close);
      world.files
        ..folder = world.root.path
        ..picks = ['${world.root.path}/library/song0/audio.wav', '/gone.mp3'];
      await monkey(
        tester,
        seed: seed,
        steps: 200,
        app: world.app(),
        everyStep: world.runAudio,
      );
    });
  }

  for (var seed = 0; seed < monkeyRuns(3); seed++) {
    testWidgets('random use while nothing works, seed $seed', (tester) async {
      final world = (await tester.runAsync(EncoreWorld.open))!;
      addTearDown(world.close);
      world
        ..files.failure = PlatformException(code: 'denied')
        ..input.permitted = false
        ..freeSpace = 1000;
      await monkey(
        tester,
        seed: 1000 + seed,
        steps: 200,
        app: seed.isEven ? world.app() : world.wrap(const SettingsScreen()),
        everyStep: world.runAudio,
      );
    });
  }
}

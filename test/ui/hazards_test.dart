import 'dart:async';
import 'dart:io';

import 'package:encore/ui/screens/library_screen.dart';
import 'package:encore/ui/screens/separation_screen.dart';
import 'package:encore/ui/screens/settings_screen.dart';
import 'package:encore/ui/screens/studio_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'encore_world.dart';
import 'ui_harness.dart';

/// Ways of using the app that used to lose work or leave it stuck.
void main() {
  Future<EncoreWorld> open(
    WidgetTester tester, {
    Shelf shelf = Shelf.typical,
    Look look = const Look(phone),
  }) async {
    final world = (await tester.runAsync(
      () => EncoreWorld.open(shelf: shelf),
    ))!;
    addTearDown(world.close);
    addTearDown(() => Look.reset(tester));
    look.apply(tester);
    return world;
  }

  Future<void> show(WidgetTester tester, Widget app) async {
    await tester.pumpWidget(app);
    await settle(tester, rounds: 8);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }

  /// Waits on real work, up to a couple of seconds.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await settle(tester, rounds: 1);
    }
    expect(done(), isTrue, reason: 'it never happened');
  }

  final projectCards = find.byTooltip('Project options');

  Future<void> openStudio(WidgetTester tester, EncoreWorld world) async {
    await show(tester, world.app());
    await until(tester, () => projectCards.evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    // The card, beside its menu.
    await tester.tapAt(
      tester.getTopLeft(projectCards.first) - const Offset(120, 0),
    );
    await until(tester, () => find.byTooltip('Record').evaluate().isNotEmpty);
  }

  testWidgets('leaving the studio during a recording keeps the take', (
    tester,
  ) async {
    final world = await open(tester);
    await openStudio(tester, world);
    final id = world.services.controller.project!.id;

    await tester.tap(find.byTooltip('Record'));
    await settle(tester);
    expect(world.input.isCapturing, isTrue);
    await tester.runAsync(() => world.runAudio(20));

    await tester.binding.handlePopRoute();
    await until(tester, () => !world.services.controller.hasProject);

    expect(
      world.input.isCapturing,
      isFalse,
      reason: 'the microphone must not stay open',
    );
    expect(world.services.controller.isRecording, isFalse);
    final saved = await tester.runAsync(() => world.services.projects.load(id));
    expect(saved!.tracks.last.takes, hasLength(1));
    await close(tester);
  });

  testWidgets('going to the background during a recording keeps the take', (
    tester,
  ) async {
    final world = await open(tester);
    await openStudio(tester, world);
    await tester.tap(find.byTooltip('Record'));
    await settle(tester);
    await tester.runAsync(() => world.runAudio(20));

    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await until(tester, () => !world.input.isCapturing);
    await until(
      tester,
      () => world.services.controller.project!.tracks.last.takes.length == 1,
    );
    for (final state in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await close(tester);
  });

  testWidgets('a refused microphone leaves the playhead where it was', (
    tester,
  ) async {
    final world = await open(tester);
    await openStudio(tester, world);
    world.input.permitted = false;
    final controller = world.services.controller
      ..setMetronomeEnabled(true)
      ..seek(48000);
    final before = controller.engine.transport.value.positionFrames;
    await tester.tap(find.byTooltip('Record'));
    await settle(tester);
    // Anything that makes the engine report where it really is.
    controller.engine.setLoop(enabled: false);

    expect(find.text('Permission denied'), findsOneWidget);
    expect(controller.isRecording, isFalse);
    expect(before, greaterThan(0));
    expect(
      controller.engine.transport.value.positionFrames,
      closeTo(before, 2048),
    );
    await close(tester);
  });

  testWidgets('tapping a project twice opens one studio', (tester) async {
    final world = await open(tester);
    await show(tester, world.app());
    await until(tester, () => projectCards.evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    final card = tester.getTopLeft(projectCards.first) - const Offset(120, 0);
    await tester.tapAt(card);
    await tester.tapAt(card);
    await until(tester, () => find.byTooltip('Record').evaluate().isNotEmpty);

    await tester.binding.handlePopRoute();
    await settle(tester, rounds: 8);
    expect(find.byType(StudioScreen, skipOffstage: false), findsNothing);
    expect(find.byType(LibraryScreen), findsOneWidget);
    await close(tester);
  });

  testWidgets('clearing a search clears the words too', (tester) async {
    final world = await open(tester, shelf: Shelf.awkward);
    await show(tester, world.app());
    await tester.enterText(find.byType(TextField), 'nothing like it');
    await tester.pump();
    expect(find.textContaining('Nothing matches'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear'));
    await tester.pump();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      isEmpty,
    );
    expect(find.textContaining('Nothing matches'), findsNothing);
    await close(tester);
  });

  testWidgets('an import that fails unexpectedly does not stick', (
    tester,
  ) async {
    final world = await open(tester);
    await show(tester, world.app());
    // A file where the library wants to make a folder: a full or read-only disk
    // fails the same way.
    final song = File('${world.root.path}/new.wav');
    final tone = File('${world.root.path}/library/song0/audio.wav');
    song.writeAsBytesSync([...tone.readAsBytesSync(), 0]);
    final library = Directory('${world.root.path}/library');
    library.deleteSync(recursive: true);
    File(library.path).writeAsStringSync('in the way');
    world.files.picks = [song.path];

    await tester.tap(find.byType(FloatingActionButton));
    await until(tester, () => find.byType(AlertDialog).evaluate().isNotEmpty);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('OK'));
    await settle(tester, rounds: 6);
    expect(find.textContaining('Reading'), findsNothing);
    expect(
      tester
          .widget<FloatingActionButton>(find.byType(FloatingActionButton))
          .onPressed,
      isNotNull,
      reason: 'another import can be started',
    );
    File(library.path).deleteSync();
    await close(tester);
  });

  testWidgets('a picker that will not open is reported', (tester) async {
    final world = await open(tester);
    await show(tester, world.app());
    world.files.failure = PlatformException(code: 'denied');
    await tester.tap(find.byType(FloatingActionButton));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsOneWidget);
    await close(tester);
  });

  testWidgets('one malformed project does not hide the others', (tester) async {
    final world = await open(tester);
    final broken = Directory('${world.services.paths.projects.path}/broken')
      ..createSync();
    // Valid JSON of the wrong shape, as an interrupted sync or an edit leaves.
    File('${broken.path}/project.json').writeAsStringSync('{"id": 4}');
    final projects = await tester.runAsync(world.services.projects.list);
    expect(projects, hasLength(2));
  });

  testWidgets('a project whose audio is gone opens without an error', (
    tester,
  ) async {
    final world = await open(tester, shelf: Shelf.awkward);
    final faults = <String>[];
    await trapErrors(() async {
      await tester.runAsync(
        () => world.services.controller.open(world.projects['missing']!),
      );
      await show(tester, world.wrap(const StudioScreen()));
      expect(find.textContaining('could not be found'), findsOneWidget);
      await close(tester);
    }, faults.add);
    expect(faults, isEmpty);
  });

  testWidgets('tapping separate twice starts one job', (tester) async {
    final world = await open(tester);
    await show(
      tester,
      world.wrap(SeparationScreen(item: world.services.library.items.first)),
    );
    final seen = <Object>{};
    world.services.separation.addListener(
      () => seen.addAll(world.services.separation.activeJobs),
    );
    final start = find.text('Separate this song');
    await tester.ensureVisible(start);
    await tester.pump();
    await tester.tap(start);
    await tester.tap(start, warnIfMissed: false);
    await until(tester, () => world.services.separation.activeJobs.isNotEmpty);
    await settle(tester, rounds: 2);
    expect(seen, hasLength(1));
    world.services.separation.cancelAll();
    await settle(tester);
    await close(tester);
  });

  testWidgets('clearing stems asks first when projects still play them', (
    tester,
  ) async {
    final world = await open(tester, look: const Look(tablet));
    final stems = world.services.paths.stemCache;
    final stem = File('${stems.path}/key/model/instrumental.wav')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(2048, 0));
    await tester.runAsync(() async {
      final repository = world.services.projects;
      final project = await repository.load(world.projects['typical']!);
      await repository.save(
        project.copyWith(
          assets: [project.assets.single.copyWith(path: stem.path)],
        ),
      );
    });
    await show(tester, world.wrap(const SettingsScreen()));
    await tester.scrollUntilVisible(
      find.text('Used by Encore'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await until(tester, () => find.text('Clear').evaluate().isNotEmpty);
    await tester.ensureVisible(find.text('Clear'));
    await tester.pump();
    await tester.tap(find.text('Clear'));
    await until(tester, () => find.byType(AlertDialog).evaluate().isNotEmpty);
    expect(find.textContaining('1 project'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(stem.existsSync(), isTrue);
    await close(tester);
  });
}

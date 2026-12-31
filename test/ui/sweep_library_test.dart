import 'package:encore/app/app.dart';
import 'package:encore/ui/screens/library_screen.dart';
import 'package:encore/ui/screens/licences_screen.dart';
import 'package:encore/ui/screens/onboarding_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'encore_world.dart';
import 'sweep_support.dart';
import 'ui_harness.dart';

/// Reading the projects is real work on real files.
Future<void> projectsListed(WidgetTester tester) async {
  final card = find.byTooltip('Project options');
  for (var i = 0; i < 100 && card.evaluate().isEmpty; i++) {
    await settle(tester, rounds: 1);
  }
  await settle(tester);
}

void main() {
  for (final shelf in Shelf.values) {
    sweepScreens('library, ${shelf.name}', shelf: shelf, [
      (world) => Scene(
        'library ${shelf.name}',
        LibraryScreen.new,
        arrange: shelf == Shelf.empty ? null : projectsListed,
      ),
    ]);
  }

  sweepScreens('library, scrolled and searched', shelf: Shelf.awkward, [
    (world) => Scene(
      'library end',
      LibraryScreen.new,
      arrange: (tester) async {
        await projectsListed(tester);
        await tester.drag(find.byType(ListView), const Offset(0, -9000));
      },
    ),
    (world) => Scene(
      'library no match',
      LibraryScreen.new,
      arrange: (tester) =>
          tester.enterText(find.byType(TextField), 'nothing like it'),
    ),
  ]);

  sweepScreens('library, dialogs', shelf: Shelf.awkward, [
    for (final item in ['Rename', 'Delete'])
      (world) => Scene(
        'project $item',
        LibraryScreen.new,
        arrange: (tester) async {
          await projectsListed(tester);
          final menu = find.byTooltip('Project options').first;
          await tester.ensureVisible(menu);
          await tester.pump();
          await tester.tap(menu);
          await settle(tester);
          await tester.tap(find.text(item));
        },
      ),
    (world) {
      world.files.picks = [
        for (var i = 0; i < 25; i++) '/music/A broken file number $i.mp3',
      ];
      return Scene(
        'import failures',
        LibraryScreen.new,
        arrange: (tester) async {
          await tester.tap(find.byType(FloatingActionButton));
          await settle(tester, rounds: 40);
          expect(find.byType(AlertDialog), findsOneWidget);
        },
      );
    },
  ]);

  sweepScreens('onboarding', shelf: Shelf.empty, [
    for (var page = 0; page < 4; page++)
      (world) => Scene(
        'onboarding ${page + 1}',
        OnboardingScreen.new,
        arrange: (tester) async {
          for (var i = 0; i < page; i++) {
            await tester.tap(find.text('Next'));
            await settle(tester);
          }
        },
      ),
  ]);

  sweepScreens('splash and licences', shelf: Shelf.empty, [
    (world) => Scene('splash', SplashScreen.new),
    (world) {
      LicenseRegistry.reset();
      LicenseRegistry.addLicense(() async* {
        yield const LicenseEntryWithLineBreaks(
          ['a_package_with_quite_a_long_name_for_a_package', 'short'],
          'Copyright (c) 2026 Nobody\n\n'
          '     Permission is hereby granted, free of charge.\n\n'
          'https://example.com/a/very/long/address/that/does/not/break',
        );
      });
      return Scene('licences', LicencesScreen.new);
    },
    (world) => Scene(
      'licence text',
      LicencesScreen.new,
      arrange: (tester) async {
        await tester.scrollUntilVisible(
          find.text('short'),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        await tester.tap(find.text('short'));
      },
    ),
  ]);
}

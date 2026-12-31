import 'package:encore/ui/screens/separation_screen.dart';
import 'package:encore/ui/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'encore_world.dart';
import 'sweep_support.dart';
import 'ui_harness.dart';

void main() {
  Future<void> scrollTo(WidgetTester tester, Finder target) async {
    await tester.scrollUntilVisible(
      target,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
  }

  sweepScreens('settings', [
    (world) => Scene('settings', SettingsScreen.new),
    (world) => Scene(
      'settings middle',
      SettingsScreen.new,
      arrange: (tester) => scrollTo(tester, find.text('Used by Encore')),
    ),
    (world) => Scene(
      'settings end',
      SettingsScreen.new,
      arrange: (tester) =>
          tester.drag(find.byType(ListView), const Offset(0, -9000)),
    ),
    (world) => Scene(
      'settings quality',
      SettingsScreen.new,
      arrange: (tester) async {
        await scrollTo(tester, find.text('Default quality'));
        await tester.ensureVisible(find.text('Default quality'));
        await tester.pump();
        await tester.tap(find.text('Default quality'));
      },
    ),
  ]);

  sweepScreens('separation', shelf: Shelf.awkward, [
    (world) => Scene(
      'separation',
      () => SeparationScreen(item: world.services.library.items.first),
    ),
    (world) => Scene(
      'separation end',
      () => SeparationScreen(item: world.services.library.items.first),
      arrange: (tester) => tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -9000),
      ),
    ),
    (world) {
      world.freeSpace = 1000;
      return Scene(
        'separation no space',
        () => SeparationScreen(item: world.services.library.items.first),
        arrange: (tester) async {
          await tester.ensureVisible(find.text('Separate this song'));
          await tester.pump();
          await tester.tap(find.text('Separate this song'));
        },
      );
    },
  ]);
}

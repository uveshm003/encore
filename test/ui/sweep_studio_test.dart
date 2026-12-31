import 'package:encore/ui/screens/export_sheet.dart';
import 'package:encore/ui/screens/studio_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'encore_world.dart';
import 'sweep_support.dart';
import 'ui_harness.dart';

void main() {
  Scene studio(
    EncoreWorld world,
    String project,
    String name, [
    Future<void> Function(WidgetTester tester)? arrange,
  ]) => Scene(
    name,
    StudioScreen.new,
    arrange: (tester) async {
      // From the start each time, whatever the last look left going.
      await tester.runAsync(() async {
        await world.services.controller.close(save: false);
        await world.services.controller.open(world.projects[project]!);
      });
      await settle(tester);
      await arrange?.call(tester);
    },
  );

  sweepScreens('studio', [
    (world) => studio(world, 'typical', 'studio'),
    (world) => studio(world, 'typical', 'studio playing', (tester) async {
      await tester.tap(find.byTooltip('Play'));
      await tester.runAsync(world.runAudio);
    }),
    (world) => studio(world, 'typical', 'studio clip tools', (tester) async {
      await tester.tap(find.bySemanticsLabel('Instrumental clip'));
    }),
    (world) => studio(world, 'typical', 'studio rename', (tester) async {
      await tester.tap(find.byTooltip('Track options').first);
      await settle(tester);
      await tester.tap(find.text('Rename'));
    }),
    (world) => studio(world, 'typical', 'export sheet', (tester) async {
      await tester.tap(find.byIcon(Icons.ios_share_rounded));
      // It saves the project first.
      final sheet = find.byType(ExportSheet);
      for (var i = 0; i < 100 && sheet.evaluate().isEmpty; i++) {
        await settle(tester, rounds: 1);
      }
      expect(sheet, findsOneWidget);
    }),
  ]);

  sweepScreens('studio, awkward', shelf: Shelf.awkward, [
    (world) => studio(world, 'busy', 'studio busy'),
    (world) => studio(world, 'busy', 'studio takes', (tester) async {
      await tester.tap(find.byTooltip('Track options').first);
      await settle(tester);
      await tester.tap(find.text('Choose take…'));
    }),
    (world) => studio(world, 'missing', 'studio missing audio'),
    (world) => studio(world, 'bare', 'studio bare'),
  ]);

  sweepScreens('studio, recording', [
    (world) => studio(world, 'typical', 'studio recording', (tester) async {
      await tester.tap(find.byTooltip('Record'));
      await settle(tester);
      await tester.runAsync(world.runAudio);
    }),
  ]);
}

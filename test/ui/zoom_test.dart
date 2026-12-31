import 'package:encore/ui/screens/studio_screen.dart';
import 'package:encore/ui/widgets/timeline_view.dart';
import 'package:encore/ui/widgets/transport_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'encore_world.dart';
import 'ui_harness.dart';

/// Zooming the timeline from a phone, which has neither the slider nor a wheel.
void main() {
  late EncoreWorld world;

  Future<void> open(
    WidgetTester tester, {
    Look look = const Look(phone),
  }) async {
    world = (await tester.runAsync(EncoreWorld.open))!;
    addTearDown(world.close);
    addTearDown(() => Look.reset(tester));
    look.apply(tester);
    await tester.runAsync(
      () => world.services.controller.open(world.projects['typical']!),
    );
    await tester.pumpWidget(world.wrap(const StudioScreen()));
    await settle(tester);
  }

  double zoom(WidgetTester tester) =>
      tester.widget<TimelineView>(find.byType(TimelineView)).framesPerPixel;

  Finder clip() => find.bySemanticsLabel('Instrumental clip');

  /// The song's lanes scroll sideways; this is how far.
  ScrollPosition lanes(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.ancestor(
          of: clip(),
          matching: find.byWidgetPredicate(
            (widget) => widget is Scrollable && widget.axis == Axis.horizontal,
          ),
        ),
      )
      .position;

  testWidgets('the keys zoom in and out, and stop at the ends', (tester) async {
    await open(tester);
    final start = zoom(tester);
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(zoom(tester), start / 2);
    await tester.tap(find.byTooltip('Zoom out'));
    await tester.pump();
    expect(zoom(tester), start);

    for (final (key, end) in const [
      ('Zoom in', TransportBar.minZoom),
      ('Zoom out', TransportBar.maxZoom),
    ]) {
      for (var i = 0; i < 12; i++) {
        await tester.tap(find.byTooltip(key));
        await tester.pump();
      }
      expect(zoom(tester), end);
      final button = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip(key),
          matching: find.byType(IconButton),
        ),
      );
      expect(button.onPressed, isNull);
    }
    await takeDown(tester);
  });

  testWidgets('a wide window keeps its slider and has no keys', (tester) async {
    await open(tester, look: const Look(desktop));
    expect(find.byTooltip('Zoom in'), findsNothing);
    expect(find.byIcon(Icons.zoom_in_rounded), findsOneWidget);
    await takeDown(tester);
  });

  testWidgets('the playhead stays put while zooming', (tester) async {
    await open(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('Zoom in'));
      await tester.pump();
    }
    final transport = world.services.controller.engine.transport;
    world.services.controller.seek(48000);
    lanes(tester).jumpTo(transport.value.positionFrames / zoom(tester) - 60);
    await tester.pump();
    double playhead() =>
        transport.value.positionFrames / zoom(tester) - lanes(tester).pixels;
    expect(playhead(), closeTo(60, 1));

    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(playhead(), closeTo(60, 1));
    await takeDown(tester);
  });

  testWidgets('a pinch zooms about the fingers and moves nothing', (
    tester,
  ) async {
    await open(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Zoom in'));
      await tester.pump();
    }
    lanes(tester).jumpTo(200);
    await tester.pump();
    final controller = world.services.controller;
    final project = controller.project;
    final playhead = controller.engine.transport.value.positionFrames;
    final start = zoom(tester);
    final left = tester
        .getTopLeft(
          find.ancestor(of: clip(), matching: find.byType(Scrollbar)).first,
        )
        .dx;
    final y = tester.getCenter(clip()).dy;
    double frameAt(double x) =>
        (lanes(tester).pixels + x - left) * zoom(tester);

    final a = await tester.startGesture(Offset(left + 70, y));
    final b = await tester.startGesture(Offset(left + 110, y));
    final held = frameAt(left + 90);
    for (var i = 0; i < 10; i++) {
      await a.moveBy(const Offset(-4, 0));
      await b.moveBy(const Offset(4, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(zoom(tester), closeTo(start / 3, 1));
    expect(frameAt(left + 90), closeTo(held, zoom(tester) * 2));
    await a.up();
    await b.up();
    await settle(tester);

    expect(controller.project, same(project), reason: 'no clip was dragged');
    expect(controller.engine.transport.value.positionFrames, playhead);
    await takeDown(tester);
  });

  testWidgets('scrolling the lanes does not move the playhead', (tester) async {
    await open(tester);
    final transport = world.services.controller.engine.transport;
    world.services.controller.seek(48000);
    final before = transport.value.positionFrames;
    // An empty lane, held a moment as a thumb does before it moves.
    final lane = find.textContaining('Armed');
    final finger = await tester.startGesture(tester.getCenter(lane));
    await tester.pump(const Duration(milliseconds: 300));
    await finger.moveBy(const Offset(-60, 0));
    await tester.pump();
    await finger.up();
    await settle(tester);
    expect(transport.value.positionFrames, before);

    await tester.tap(lane);
    await settle(tester);
    expect(transport.value.positionFrames, isNot(before));
    await takeDown(tester);
  });
}

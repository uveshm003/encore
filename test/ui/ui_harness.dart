/// Finds layout faults and crashes without a device.
///
/// Every screen is built for real, with the app's real fonts, on a range of
/// screen sizes and text scales, and then inspected for the things a person
/// would notice on a phone: overflow stripes, text cut in half, a word broken
/// across two lines, a button under the navigation bar, a control a screen
/// reader cannot name.
///
/// To look at the screens instead of only checking them, name a folder and the
/// same run writes a PNG of each one:
///
///     UI_SHOTS=/tmp/shots flutter test test/ui
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A screen to lay out on, in logical pixels, with the system bars it has.
class Device {
  const Device(this.name, this.size, {this.insets = EdgeInsets.zero});

  final String name;
  final Size size;
  final EdgeInsets insets;
}

const smallPhone = Device(
  'small phone',
  Size(320, 568),
  insets: EdgeInsets.only(top: 20),
);
const compactPhone = Device(
  'compact phone',
  Size(360, 640),
  insets: EdgeInsets.only(top: 24, bottom: 48),
);
const phone = Device(
  'phone',
  Size(412, 915),
  insets: EdgeInsets.only(top: 40, bottom: 24),
);
const smallLandscape = Device('small landscape', Size(568, 320));
const landscape = Device(
  'landscape',
  Size(915, 412),
  insets: EdgeInsets.only(left: 40, right: 24, bottom: 24),
);
const tablet = Device(
  'tablet',
  Size(800, 1280),
  insets: EdgeInsets.only(top: 24, bottom: 24),
);
const desktop = Device('desktop', Size(1280, 800));

/// One way the app can be shown.
class Look {
  const Look(
    this.device, {
    this.textScale = 1,
    this.brightness = Brightness.light,
    this.bold = false,
    this.keyboard = 0,
  });

  final Device device;
  final double textScale;
  final Brightness brightness;
  final bool bold;

  /// Height of an open on-screen keyboard.
  final double keyboard;

  String get label => [
    device.name,
    if (textScale != 1) '${textScale}x text',
    if (brightness == Brightness.dark) 'dark',
    if (bold) 'bold',
    if (keyboard > 0) 'keyboard',
  ].join(', ');

  void apply(WidgetTester tester) {
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = device.size;
    final insets = device.insets;
    view.viewPadding = FakeViewPadding(
      left: insets.left,
      top: insets.top,
      right: insets.right,
      bottom: insets.bottom,
    );
    view.padding = FakeViewPadding(
      left: insets.left,
      top: insets.top,
      right: insets.right,
      // The platform folds the bar into the keyboard while it is open.
      bottom: keyboard > 0 ? 0 : insets.bottom,
    );
    view.viewInsets = FakeViewPadding(bottom: keyboard);
    final dispatcher = tester.platformDispatcher;
    dispatcher.textScaleFactorTestValue = textScale;
    dispatcher.platformBrightnessTestValue = brightness;
    dispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
      boldText: bold,
    );
  }

  static void reset(WidgetTester tester) {
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
  }
}

/// Every size at every text scale, plus dark and bold once each.
List<Look> standardLooks({List<Device> extra = const []}) => [
  for (final device in [
    smallPhone,
    compactPhone,
    phone,
    smallLandscape,
    landscape,
    tablet,
    ...extra,
  ])
    for (final scale in const [1.0, 1.3, 2.0]) Look(device, textScale: scale),
  const Look(phone, brightness: Brightness.dark),
  const Look(compactPhone, bold: true, textScale: 1.3),
];

/// Faults found, each listed once with every look it showed up in.
class Faults {
  final Map<String, Set<String>> _found = {};

  bool get isEmpty => _found.isEmpty;

  void add(String fault, String where) =>
      _found.putIfAbsent(fault, () => {}).add(where);

  @override
  String toString() => [
    for (final MapEntry(key: fault, value: where) in _found.entries)
      '• $fault\n    on: ${where.length > 6 ? '${where.take(6).join('; ')}; and ${where.length - 6} more' : where.join('; ')}',
  ].join('\n');

  void expectNone() {
    if (_found.isNotEmpty) fail('${_found.length} fault(s):\n$this');
  }
}

/// A one-line account of an error, with the app's own line that caused it.
String describeError(FlutterErrorDetails details) {
  final text = details.toString();
  final summary = details.exceptionAsString().split('\n').first;
  // Overflow amounts differ by size; the widget at fault does not.
  final stable = summary.replaceAll(RegExp(r'\d+(\.\d+)? pixels'), 'N pixels');
  final source = RegExp(
    r'(?:lib/|package:(?:cairn|encore)/)[\w/]+\.dart:\d+',
  ).firstMatch(text)?.group(0);
  return source == null ? stable : '$stable [$source]';
}

/// `UI_TRACE=1` prints every fault in full, for when the summary is not enough.
final bool _tracing = Platform.environment['UI_TRACE'] != null;

/// Two of Flutter's own debug checks, with no app code involved. Neither is
/// compiled into a release build.
///
/// * A snack bar caught between two pages, when the second is left before the
///   first has finished leaving.
/// * A text field whose copy and paste menu is open while the screen turns.
bool _isFlutters(FlutterErrorDetails details) {
  final text = details.exceptionAsString();
  return (text.contains('widgets/heroes.dart') && text.contains('manifest.')) ||
      (text.contains('RenderBox.size accessed beyond the scope') &&
          '${details.stack}'.contains('_handleContextMenuOnScroll'));
}

/// Runs [body], sending everything that goes wrong in it to [onError]: errors
/// from the framework, and errors from async work nobody was awaiting, which on
/// a phone are the ones that take a release build down.
Future<void> trapErrors(
  Future<void> Function() body,
  void Function(String fault) onError,
) async {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (_isFlutters(details)) return;
    onError(describeError(details));
    if (_tracing) debugPrint('$details');
  };
  final done = Completer<void>();
  Object? failure;
  StackTrace? failureStack;
  runZonedGuarded(
    () async {
      try {
        await body();
      } catch (error, stack) {
        failure = error;
        failureStack = stack;
      } finally {
        done.complete();
      }
    },
    (error, stack) {
      onError(
        'Unhandled: ${describeError(FlutterErrorDetails(exception: error, stack: stack))}',
      );
      if (_tracing) debugPrint('$error\n$stack');
    },
  );
  try {
    await done.future;
  } finally {
    FlutterError.onError = previous;
  }
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
}

/// Real time for file and channel work, then frames. Not `pumpAndSettle`: both
/// apps have animations that run for as long as they are on screen.
Future<void> settle(WidgetTester tester, {int rounds = 3}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
    await tester.pump(const Duration(milliseconds: 160));
  }
}

/// Takes the app off the screen and lets what it left running finish: an auto-save
/// waiting its turn, a query closing. A timer still pending fails a test, and
/// whether one is depends on how fast the computer is.
Future<void> takeDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 3));
  await settle(tester);
}

bool _fontsLoaded = false;

/// Loads the real fonts. The test font draws every glyph as a full square, so
/// with it a label can be twice its real width and nothing measured is true.
Future<void> loadRealFonts({
  Map<String, List<String>> bundled = const {},
}) async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  final root = Platform.environment['FLUTTER_ROOT'];
  final material = '$root/bin/cache/artifacts/material_fonts';
  final families = {
    'Roboto': [
      for (final weight in ['Regular', 'Medium', 'Bold'])
        '$material/Roboto-$weight.ttf',
    ],
    // What text gets when its style names no family. On a phone that is the
    // system's font; in a test it would be the one that draws squares.
    'FlutterTest': [
      for (final weight in ['Regular', 'Medium', 'Bold'])
        '$material/Roboto-$weight.ttf',
    ],
    'MaterialIcons': ['$material/MaterialIcons-Regular.otf'],
    ...bundled,
  };
  for (final MapEntry(key: family, value: files) in families.entries) {
    final loader = FontLoader(family);
    for (final path in files) {
      final bytes = File(path).readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

/// The bounds of the line of things [element] scrolls sideways in, if it does.
/// Not a page of a pager that itself scrolls down: nothing there is out of reach.
Rect? _sidewaysRow(Element element) {
  final scrollable = Scrollable.maybeOf(element);
  if (scrollable == null ||
      axisDirectionToAxis(scrollable.axisDirection) != Axis.horizontal) {
    return null;
  }
  final box = scrollable.context.findRenderObject();
  return box is RenderBox && box.hasSize ? _globalRect(box) : null;
}

/// Looks over whatever is on screen now.
void inspect(WidgetTester tester, void Function(String fault) report) {
  final screen = Offset.zero & tester.view.physicalSize;
  final insets = tester.view.viewPadding;
  final keyboard = tester.view.viewInsets.bottom > 0;
  final texts = <(Element, Rect, String)>[];

  for (final element in find.byType(RichText).evaluate()) {
    final paragraph = element.renderObject;
    if (paragraph is! RenderParagraph || !paragraph.hasSize) continue;
    final text = paragraph.text.toPlainText();
    // Icons are drawn as text too.
    if (text.trim().isEmpty || _isIcon(paragraph.text)) continue;
    final name =
        '"${text.length > 40 ? '${text.substring(0, 40)}…' : text}"'
        ' [${_sourceOf(element)}]';

    if (paragraph.textSize.height > paragraph.size.height + 1) {
      report('Text cut off top or bottom: $name');
    }
    if (paragraph.didExceedMaxLines &&
        (paragraph.overflow == TextOverflow.clip ||
            // Asked for no limit and got one: an ellipsis on its own means one
            // line.
            (paragraph.maxLines == null && !_inside<InputDecorator>(element)) ||
            _inside<ButtonStyleButton>(element))) {
      report('Label cut short: $name');
    }
    final longest = text
        .split(RegExp(r'\s'))
        .fold<int>(0, (length, word) => math.max(length, word.length));
    if (longest <= 16 &&
        // A line limit means text of any length was expected, a title usually.
        paragraph.maxLines == null &&
        paragraph.softWrap &&
        paragraph.getMinIntrinsicWidth(double.infinity) >
            paragraph.size.width + 1) {
      report('Word broken across lines: $name');
    }
    final rect = _globalRect(paragraph);
    final visible = _clipped(element, rect).intersect(screen);
    if (visible.width > 1 && visible.height > 1 && !_isFaded(element)) {
      texts.add((element, visible, name));
    }
    final row = _sidewaysRow(element);
    if (row != null &&
        (rect.top < row.top - 1 || rect.bottom > row.bottom + 1)) {
      report('Text cut off by its row: $name');
    }
    if (!_scrollsSideways(element)) {
      if (rect.left < screen.left - 1 || rect.right > screen.right + 1) {
        report('Text runs off the side of the screen: $name');
      } else if (rect.left < insets.left - 1 ||
          rect.right > screen.right - insets.right + 1) {
        report('Text under the camera cutout: $name');
      }
    }
  }

  // Two pieces of text in one place, on the same page: neither can be read.
  for (var i = 0; i < texts.length; i++) {
    for (var j = i + 1; j < texts.length; j++) {
      final (first, a, firstName) = texts[i];
      final (second, b, secondName) = texts[j];
      final shared = a.intersect(b);
      if (shared.width <= 2 || shared.height <= 2) continue;
      if (_floats(first) || _floats(second)) continue;
      if (ModalRoute.of(first) != ModalRoute.of(second)) continue;
      report('Text on top of text: $firstName and $secondName');
    }
  }

  // A control under a system bar can be seen but not pressed.
  for (final element in find.byWidgetPredicate(_isPressable).evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox ||
        !box.hasSize ||
        Scrollable.maybeOf(element) != null) {
      continue;
    }
    final centre = _globalRect(box).center;
    if (keyboard) continue;
    if (!screen.contains(centre)) {
      report('Control off the screen: ${_sourceOf(element)}');
    } else if (centre.dy < insets.top ||
        centre.dy > screen.bottom - insets.bottom ||
        centre.dx < insets.left ||
        centre.dx > screen.right - insets.right) {
      report('Control under a system bar: ${_sourceOf(element)}');
    }
  }
}

/// Everything that can be tapped, for the checks that work on what a screen
/// reader is told rather than on what is painted.
void inspectSemantics(
  WidgetTester tester,
  void Function(String fault) report, {
  required double minTarget,
  Pattern? smallByNature,
}) {
  // One cut by the edge of a scroll view is not small, only half in view.
  final edges = [
    Offset.zero & tester.view.physicalSize,
    for (final element in find.byType(Scrollable).evaluate())
      if (element.renderObject case final RenderBox box when box.hasSize)
        _globalRect(box),
  ];
  bool cut(Rect rect) => edges.any(
    (edge) =>
        rect.overlaps(edge) &&
        ((rect.left - edge.left).abs() < 1 ||
            (rect.right - edge.right).abs() < 1 ||
            (rect.top - edge.top).abs() < 1 ||
            (rect.bottom - edge.bottom).abs() < 1),
  );
  void visit(SemanticsNode node, Matrix4 transform) {
    final global = node.transform == null
        ? transform
        : transform.multiplied(node.transform!);
    final rect = MatrixUtils.transformRect(global, node.rect);
    final data = node.getSemanticsData();
    final tappable =
        data.hasAction(SemanticsAction.tap) ||
        data.hasAction(SemanticsAction.longPress);
    if (tappable &&
        !node.isMergedIntoParent &&
        !data.flagsCollection.isHidden &&
        !data.flagsCollection.isTextField) {
      final name = [
        data.label,
        data.tooltip,
        data.value,
      ].firstWhere((part) => part.trim().isNotEmpty, orElse: () => '');
      if (name.isEmpty) {
        report(
          'A control has no name for a screen reader '
          '(${rect.width.round()}x${rect.height.round()})',
        );
      }
      final excused = smallByNature != null && name.contains(smallByNature);
      if (!excused && !cut(rect) && rect.shortestSide < minTarget - 0.5) {
        report(
          'Small target: "${name.split('\n').first}" is '
          '${rect.width.round()}x${rect.height.round()}',
        );
      }
    }
    node.visitChildren((child) {
      visit(child, global);
      return true;
    });
  }

  final root =
      tester.binding.renderViews.first.owner?.semanticsOwner?.rootSemanticsNode;
  if (root != null) visit(root, Matrix4.identity());
}

/// The part of [rect] its scroll views let through.
Rect _clipped(Element element, Rect rect) {
  var visible = rect;
  element.visitAncestorElements((ancestor) {
    if (ancestor.widget is Scrollable) {
      final box = ancestor.renderObject;
      if (box is RenderBox && box.hasSize) {
        visible = visible.intersect(_globalRect(box));
      }
    }
    return true;
  });
  return visible;
}

bool _isFaded(Element element) {
  var faded = false;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    faded =
        (widget is Opacity && widget.opacity < 0.05) ||
        (widget is FadeTransition && widget.opacity.value < 0.05);
    return !faded;
  });
  return faded;
}

/// Drawn over the page on purpose.
bool _floats(Element element) =>
    _inside<FloatingActionButton>(element) ||
    _inside<SnackBar>(element) ||
    _inside<BottomSheet>(element);

bool _isPressable(Widget widget) =>
    (widget is InkResponse && widget.onTap != null) ||
    (widget is ButtonStyleButton && widget.enabled) ||
    (widget is IconButton && widget.onPressed != null);

bool _isIcon(InlineSpan span) =>
    span is TextSpan && (span.style?.fontFamily ?? '').contains('Icons');

Rect _globalRect(RenderBox box) =>
    MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);

bool _inside<T extends Widget>(Element element) {
  var found = false;
  element.visitAncestorElements((ancestor) {
    found = ancestor.widget is T;
    return !found;
  });
  return found;
}

bool _scrollsSideways(Element element) {
  var found = false;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    found =
        (widget is Scrollable &&
            axisDirectionToAxis(widget.axisDirection) == Axis.horizontal) ||
        // Moving on or off, or deliberately not shown.
        (widget is Opacity && widget.opacity == 0);
    return !found;
  });
  return found;
}

/// The nearest line of the app's own code that made this widget.
String _sourceOf(Element element) {
  String? at(Element e) => RegExp(
    r'lib/(?!src/)[\w/]+\.dart:\d+',
  ).firstMatch(_creation(e))?.group(0);
  var source = at(element);
  if (source == null) {
    element.visitAncestorElements((ancestor) {
      source = at(ancestor);
      return source == null;
    });
  }
  return source ?? element.widget.runtimeType.toString();
}

String _creation(Element element) {
  final node = element.toDiagnosticsNode();
  final json = node.toJsonMap(
    InspectorSerializationDelegate(service: WidgetInspectorService.instance),
  );
  final location = json['creationLocation'];
  if (location is! Map) return '';
  final file = '${location['file']}';
  // Only this project's files, not the framework's or a plugin's.
  if (file.contains('/packages/flutter/') || file.contains('.pub-cache')) {
    return '';
  }
  return '$file:${location['line']}';
}

/// One screen in one state, and how to get to it.
class Scene {
  const Scene(this.name, this.build, {this.arrange, this.looks});

  final String name;
  final Widget Function() build;

  /// Steps to take once the screen is up: open a sheet, start editing.
  final Future<void> Function(WidgetTester tester)? arrange;

  /// Looks to use instead of the standard set.
  final List<Look>? looks;
}

final GlobalKey _shotKey = GlobalKey();

/// Shows each of [scenes] in every look and reports all that is wrong at the
/// end, so one run gives the whole list rather than the first item on it.
Future<void> sweep(
  WidgetTester tester,
  Iterable<Scene> scenes, {
  required Widget Function(Widget screen) wrap,
  List<Device> extraDevices = const [],
  double minTarget = 40,
  Pattern? smallByNature,
}) async {
  final faults = Faults();
  for (final scene in scenes) {
    await _sweepScene(
      tester,
      scene,
      faults,
      wrap: wrap,
      extraDevices: extraDevices,
      minTarget: minTarget,
      smallByNature: smallByNature,
    );
  }
  faults.expectNone();
}

Future<void> _sweepScene(
  WidgetTester tester,
  Scene scene,
  Faults faults, {
  required Widget Function(Widget screen) wrap,
  required List<Device> extraDevices,
  required double minTarget,
  required Pattern? smallByNature,
}) async {
  try {
    for (final look in scene.looks ?? standardLooks(extra: extraDevices)) {
      void report(String fault) =>
          faults.add(fault, '${scene.name} on ${look.label}');
      await trapErrors(() async {
        look.apply(tester);
        await tester.pumpWidget(
          RepaintBoundary(
            key: _shotKey,
            // A fresh tree each time: Flutter reports an overflow once per widget.
            child: KeyedSubtree(key: UniqueKey(), child: wrap(scene.build())),
          ),
        );
        await settle(tester);
        try {
          await scene.arrange?.call(tester);
          await settle(tester);
        } on TestFailure catch (error) {
          report('Could not reach this state: ${error.message}');
        } on StateError catch (error) {
          report('Could not reach this state: $error');
        } on FlutterError catch (error) {
          report(
            'Could not reach this state: ${error.message.split('\n').first}',
          );
        }
        inspect(tester, report);
        if (look.textScale == 1 && !look.bold) {
          final semantics = tester.ensureSemantics();
          await tester.pump();
          inspectSemantics(
            tester,
            report,
            minTarget: minTarget,
            smallByNature: smallByNature,
          );
          if (look.device == phone) {
            await inspectContrast(tester, report);
          }
          semantics.dispose();
        }
        await _shoot(tester, scene.name, look);
      }, report);
    }
    await takeDown(tester);
  } finally {
    Look.reset(tester);
  }
}

/// Reports text too faint to read against what is really behind it.
///
/// The colour of the text is the one it asks for, and the colour behind it the one
/// most common just around it. Flutter's own check takes both from the drawn
/// letters, and thin ones come out fainter on one computer than on the next.
Future<void> inspectContrast(
  WidgetTester tester,
  void Function(String fault) report,
) async {
  final boundary =
      _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  late final int width;
  final pixels = (await tester.runAsync(() async {
    final image = await boundary.toImage();
    width = image.width;
    final bytes = await image.toByteData();
    image.dispose();
    return bytes!;
  }))!;
  final screen = Offset.zero & tester.view.physicalSize;

  for (final element in find.byType(RichText).evaluate()) {
    final paragraph = element.renderObject;
    if (paragraph is! RenderParagraph || !paragraph.hasSize) continue;
    final text = paragraph.text.toPlainText();
    final style = _styleOf(paragraph.text);
    final colour = style?.color;
    if (text.trim().isEmpty || _isIcon(paragraph.text) || colour == null) {
      continue;
    }
    // Behind a dialog, or switched off: meant to be faint.
    if (!(ModalRoute.of(element)?.isCurrent ?? true) || _isOff(element)) {
      continue;
    }
    final opacity = _opacityOf(element);
    final box = _clipped(element, _globalRect(paragraph)).intersect(screen);
    if (opacity < 0.05 || box.width < 4 || box.height < 4) continue;
    // Under a floating button, where it is not being read.
    final hits = tester.hitTestOnBinding(box.center);
    if (!hits.path.any((entry) => entry.target == paragraph)) continue;

    final counts = <int, int>{};
    void sample(double x, double y) {
      if (!screen.deflate(1).contains(Offset(x, y))) return;
      final pixel = pixels.getUint32((y.floor() * width + x.floor()) * 4);
      counts[pixel] = (counts[pixel] ?? 0) + 1;
    }

    for (var x = box.left; x < box.right; x++) {
      sample(x, box.top - 1);
      sample(x, box.bottom + 1);
    }
    for (var y = box.top; y < box.bottom; y++) {
      sample(box.left - 1, y);
      sample(box.right + 1, y);
    }
    if (counts.isEmpty) continue;
    final rgba = counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    final behind = Color((rgba >> 8) | 0xFF000000);
    final drawn = Color.alphaBlend(
      colour.withValues(alpha: colour.a * opacity),
      behind,
    );
    final light = math.max(drawn.computeLuminance(), behind.computeLuminance());
    final dark = math.min(drawn.computeLuminance(), behind.computeLuminance());
    final ratio = (light + 0.05) / (dark + 0.05);
    final size = style!.fontSize ?? 14;
    final heavy = (style.fontWeight ?? FontWeight.normal).value >= 700;
    // The accessibility guidelines' own figures for large text and for the rest.
    final needed = size >= 24 || (size >= 18.66 && heavy) ? 3.0 : 4.5;
    if (ratio < needed - 0.05) {
      report(
        'Too faint to read: "${text.split('\n').first}" is '
        '${ratio.toStringAsFixed(2)}:1 and needs $needed:1 '
        '[${_sourceOf(element)}]',
      );
    }
  }
}

TextStyle? _styleOf(InlineSpan span) {
  TextStyle? found;
  span.visitChildren((child) {
    if (child is TextSpan && (child.text ?? '').trim().isNotEmpty) {
      found = child.style ?? span.style;
      return false;
    }
    return true;
  });
  final base = span.style;
  return base == null ? found : base.merge(found);
}

double _opacityOf(Element element) {
  var opacity = 1.0;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is Opacity) opacity *= widget.opacity;
    if (widget is FadeTransition) opacity *= widget.opacity.value;
    return true;
  });
  return opacity;
}

/// Inside a control that is switched off.
bool _isOff(Element element) {
  var off = false;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    off =
        (widget is ButtonStyleButton && !widget.enabled) ||
        (widget is ListTile && !widget.enabled) ||
        (widget is RawChip && !widget.isEnabled) ||
        (widget is Semantics && widget.properties.enabled == false);
    return !off;
  });
  return off;
}

Future<void> _shoot(WidgetTester tester, String scene, Look look) async {
  final folder = Platform.environment['UI_SHOTS'];
  if (folder == null) return;
  final boundary =
      _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final name = '$scene - ${look.label}'.replaceAll(RegExp(r'[^\w.-]+'), '_');
    File('$folder/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Uses the app the way a small child does: random taps, drags, typing, back
/// presses, rotations and trips to the home screen, checking after every step.
///
/// The seed makes a run repeatable. A failure prints the steps that led to it.
///
/// Controls pressed least are the likeliest to be pressed next. Evenly random
/// taps mostly go round and round the first two screens.
///
/// [lingerWhile] names a state worth staying in for real time now and then: a
/// recording that is stopped at once is thrown away as a mis-tap. [everyStep] is
/// for whatever goes on by itself on a real device, like audio playing.
Future<void> monkey(
  WidgetTester tester, {
  required int seed,
  required int steps,
  required Widget app,
  bool Function()? lingerWhile,
  Future<void> Function()? everyStep,
  List<Look> looks = const [
    Look(phone),
    Look(smallPhone),
    Look(landscape),
    Look(compactPhone, textScale: 1.3),
    Look(phone, brightness: Brightness.dark),
  ],
}) async {
  final random = math.Random(seed);
  final trail = <String>[];
  final faults = Faults();
  final pressed = <String, int>{};
  void report(String fault) => faults.add(
    fault,
    'seed $seed, step ${trail.length}\n      ${trail.reversed.take(12).toList().reversed.join('\n      ')}',
  );

  try {
    await trapErrors(() async {
      looks.first.apply(tester);
      await tester.pumpWidget(app);
      await settle(tester);
      for (var step = 0; step < steps && faults.isEmpty; step++) {
        if ((lingerWhile?.call() ?? false) && random.nextInt(3) == 0) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 450)),
          );
          await tester.pump(const Duration(milliseconds: 100));
          trail.add('waited');
        }
        trail.add(await _randomStep(tester, random, looks, pressed));
        await tester.runAsync(() async => everyStep?.call());
        if (Platform.environment['MONKEY_TRACE'] != null) {
          final screens = find
              .byWidgetPredicate(
                (w) => RegExp(
                  r'(Screen|Sheet|Dialog)$',
                ).hasMatch('${w.runtimeType}'),
              )
              .evaluate()
              .map((e) => e.widget.runtimeType);
          debugPrint(
            'MONKEY ${screens.isEmpty ? '-' : screens.last}: '
            '${trail.last}',
          );
        }
        await settle(tester, rounds: 1);
      }
      if (faults.isEmpty) {
        final before = trail.length;
        trail.add('closed the app');
        await takeDown(tester);
        assert(before < trail.length);
      }
    }, report);
  } finally {
    await takeDown(tester);
    Look.reset(tester);
  }
  faults.expectNone();
}

const _typed = [
  'guitar',
  '  ',
  "it's \"quoted\" AND (odd* ^chars",
  'اختبار עברית',
  '👨‍👩‍👧‍👦🎸',
  'a very long name that goes on well past the end of any field it is typed in',
  'one, two,, three',
  '%_\\;--',
];

Future<String> _randomStep(
  WidgetTester tester,
  math.Random random,
  List<Look> looks,
  Map<String, int> pressed,
) async {
  final roll = random.nextInt(100);
  final screen = tester.view.physicalSize;
  if (roll < 62) {
    final targets = <(Offset, String)>[];
    for (final element in find.byWidgetPredicate(_isTappable).evaluate()) {
      final box = element.renderObject;
      if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
      final centre = _globalRect(box).center;
      if (!(Offset.zero & screen).contains(centre)) continue;
      targets.add((
        centre,
        '${element.widget.runtimeType} ${_nameOf(element)}',
      ));
    }
    if (targets.isEmpty) return 'nothing to tap';
    // The least used of a few picks, so rare controls get their turn.
    var (at, name) = targets[random.nextInt(targets.length)];
    for (var i = 0; i < 3; i++) {
      final other = targets[random.nextInt(targets.length)];
      if ((pressed[other.$2] ?? 0) < (pressed[name] ?? 0)) (at, name) = other;
    }
    pressed[name] = (pressed[name] ?? 0) + 1;
    await tester.tapAt(at);
    // Sometimes twice, as an impatient thumb does.
    if (random.nextInt(6) == 0) {
      await tester.tapAt(at);
      return 'double tapped $name';
    }
    return 'tapped $name';
  }
  if (roll < 74) {
    final from = Offset(
      random.nextDouble() * screen.width,
      random.nextDouble() * screen.height,
    );
    final by = Offset(
      random.nextDouble() * 400 - 200,
      random.nextDouble() * 800 - 400,
    );
    await tester.dragFrom(from, by);
    return 'dragged from ${from.dx.round()},${from.dy.round()} '
        'by ${by.dx.round()},${by.dy.round()}';
  }
  if (roll < 82) {
    final fields = find.byType(EditableText).hitTestable().evaluate().toList();
    if (fields.isEmpty) return 'no field to type in';
    final text = _typed[random.nextInt(_typed.length)];
    await tester.enterText(
      find.byWidget(fields[random.nextInt(fields.length)].widget),
      text,
    );
    if (random.nextBool()) {
      await tester.testTextInput.receiveAction(TextInputAction.done);
    }
    return 'typed "$text"';
  }
  if (roll < 92) {
    // The system back button. Left alone at the root, where it leaves the app.
    final navigator = tester.stateList<NavigatorState>(find.byType(Navigator));
    if (navigator.any((state) => state.canPop())) {
      await tester.binding.handlePopRoute();
      return 'pressed back';
    }
    return 'back at the root';
  }
  if (roll < 97) {
    final look = looks[random.nextInt(looks.length)];
    look.apply(tester);
    return 'changed to ${look.label}';
  }
  final binding = tester.binding;
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    binding.handleAppLifecycleStateChanged(state);
  }
  await settle(tester, rounds: 1);
  for (final state in const [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    binding.handleAppLifecycleStateChanged(state);
  }
  return 'left the app and came back';
}

bool _isTappable(Widget widget) =>
    (widget is InkResponse && widget.onTap != null) ||
    (widget is GestureDetector && widget.onTap != null) ||
    widget is Slider ||
    widget is Switch;

String _nameOf(Element element) {
  String? name;
  void visit(Element e) {
    if (name != null) return;
    final widget = e.widget;
    if (widget is Text) name = '"${widget.data}"';
    if (widget is Tooltip) name = '"${widget.message}"';
    if (widget is Icon) {
      name = 'icon ${widget.icon?.codePoint.toRadixString(16)}';
    }
    e.visitChildren(visit);
  }

  visit(element);
  return name ?? '[${_sourceOf(element)}]';
}

/// How many random runs to make: [usual] in the ordinary suite.
int monkeyRuns(int usual) =>
    int.tryParse(Platform.environment['MONKEY_RUNS'] ?? '') ?? usual;

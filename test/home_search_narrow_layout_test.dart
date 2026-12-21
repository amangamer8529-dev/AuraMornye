import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mornye/screens/home_tab.dart';

import 'support/search_results_fixture.dart';

/// What the Search tab paints, as text: every painting box with its global
/// rect and paint attributes, in paint order. Layout-only wrappers are left
/// out, so moving code between widgets keeps the fingerprint while any
/// change to the pixels changes it.
String _paintFingerprint(WidgetTester tester) {
  final lines = <String>[];
  String rect(RenderBox box) {
    final r = box.localToGlobal(Offset.zero) & box.size;
    return '${r.left.toStringAsFixed(1)},${r.top.toStringAsFixed(1)} '
        '${r.width.toStringAsFixed(1)}x${r.height.toStringAsFixed(1)}';
  }

  void visit(RenderObject object) {
    if (object is RenderBox && object.hasSize) {
      final description = switch (object) {
        RenderParagraph() =>
          'text ${object.text.toStringDeep(minLevel: DiagnosticLevel.info)}',
        RenderDecoratedBox() => 'box ${object.decoration}',
        RenderPhysicalShape() =>
          'shape ${object.color} ${object.elevation} ${object.clipper}',
        RenderPhysicalModel() =>
          'model ${object.color} ${object.elevation} ${object.borderRadius}',
        RenderClipRRect() => 'clip ${object.borderRadius}',
        RenderClipPath() => 'path ${object.clipper}',
        RenderClipOval() => 'oval',
        RenderImage() => 'image',
        RenderOpacity() => 'opacity ${object.opacity}',
        RenderCustomPaint() =>
          'paint ${object.painter?.runtimeType} '
              '${object.foregroundPainter?.runtimeType}',
        _ => null,
      };
      if (description != null) lines.add('${rect(object)} $description');
    }
    object.visitChildren(visit);
  }

  visit(tester.renderObject(find.byType(HomeTab)));
  return lines.join('\n');
}

/// SHA-1 of each fingerprint, recorded on the base layout (commit 44cbb57b)
/// before search results gained cover grids and shelves on wide screens, with
/// the Material values re-recorded when sort and view became a grouped
/// toolbar, the Material desktop value when Home took M3's 24dp window
/// margin, the Mornye values when blue became the default accent, and all
/// values after Search became its own tab and Mornye search rows and filter
/// chips dropped content-layer Liquid Glass. Re-recorded when a short window
/// kept its title in the toolbar (landscape phones), Mornye tab titles moved
/// under the status bar and the desktop search bar cleared the title bar.
/// The Mornye phone and tablet values were re-recorded for the reference
/// phone's 20pt margin, 44pt search field and higher tab title.
/// Unified Froggy Search has one set of type filters and Play actions.
/// Downloads are in the track menu.
/// A narrow layout must paint exactly these.
/// A deliberate change to
/// the phone rows records new values; the failure prints the fingerprint.
const _baseFingerprints = {
  'phone Material': '0450d03643187b2bbec8d37abf636f851d6df890',
  'phone Mornye': '1650c77361eb3e88ab665af63443eff08836b756',
  'landscape phone Material': '809ab1159f43fd4551eaf570fc32d1d2c18ed5d8',
  'landscape phone Mornye': '1ec883409a82eb5b89f459c5f1fd4c51f1f0f122',
  'portrait tablet Material': '1f0622919b9b3a38628b758ff6dbf54136045752',
  'portrait tablet Mornye': 'd89b8ac8bf324f15838aa8d866320bd465acd7ae',
  'narrow desktop window Material': 'a00ca1a29d04f6036fe46d0d236fdd95cc4c0899',
  'narrow desktop window Mornye': '6a1ea9d29f5985d59aa90f7189e37b6ffb996740',
};

void main() {
  for (final (name, size, desktop) in [
    ('phone', const Size(430, 1400), false),
    ('landscape phone', const Size(932, 430), false),
    ('portrait tablet', const Size(800, 1280), false),
    ('narrow desktop window', const Size(820, 1400), true),
  ]) {
    for (final mornye in [false, true]) {
      final key = '$name ${mornye ? 'Mornye' : 'Material'}';
      testWidgets('Search results on a $key paint the base layout', (
        tester,
      ) async {
        await pumpSearchFixture(
          tester,
          size: size,
          mornye: mornye,
          desktop: desktop,
        );
        expect(find.text('Found artist 0'), findsOneWidget);
        expect(find.text('Stream'), findsNothing);
        expect(find.text('Extensions'), findsNothing);
        // A Mornye computer sets collections as flat rows in columns.
        expect(
          find.byType(SliverGrid),
          desktop && mornye ? findsWidgets : findsNothing,
        );

        final fingerprint = _paintFingerprint(tester);
        final hash = sha1.convert(utf8.encode(fingerprint)).toString();
        final expected = _baseFingerprints[key];
        if (hash != expected) debugPrint('$key: $hash\n$fingerprint');
        expect(hash, expected);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

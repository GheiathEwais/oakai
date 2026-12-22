import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:oakai/chat_controls.dart';

Future<SemanticsNode> _button(WidgetTester tester, {bool? selected}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: chatButton(
            'Helpful',
            const Icon(Icons.thumb_up_outlined),
            () {},
            selected: selected,
          ),
        ),
      ),
    ),
  );
  // The tooltip names the button; Android reads it as the content description.
  return tester.getSemantics(find.byTooltip('Helpful'));
}

void main() {
  testWidgets('a selected rating announces its state on the button node', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final on = await _button(tester, selected: true);
    expect(on.tooltip, 'Helpful');
    expect(on.flagsCollection.isSelected, Tristate.isTrue);
    expect(on.flagsCollection.isButton, isTrue);

    final off = await _button(tester, selected: false);
    expect(off.flagsCollection.isSelected, Tristate.isFalse);
    handle.dispose();
  });

  testWidgets('ordinary actions carry no selection state', (tester) async {
    final handle = tester.ensureSemantics();
    final node = await _button(tester);
    expect(node.flagsCollection.isSelected, Tristate.none);
    handle.dispose();
  });
}

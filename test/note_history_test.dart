import 'package:flutter_test/flutter_test.dart';
import 'package:oakai/note_history.dart';

NoteState note(String content) => (title: 'T', content: content);

void main() {
  final t = DateTime(2026);
  DateTime at(int ms) => t.add(Duration(milliseconds: ms));

  test('typing is grouped by pauses and can be undone and redone', () {
    final h = NoteHistory(note(''));
    expect(h.canUndo, isFalse);
    h.record(note('a'), now: at(0));
    h.record(note('ab'), now: at(100));
    h.record(note('ab c'), now: at(2000));
    expect(h.undo(), note('ab'));
    expect(h.undo(), note(''));
    expect(h.undo(), isNull);
    expect(h.redo(), note('ab'));
    expect(h.redo(), note('ab c'));
    expect(h.canRedo, isFalse);
  });

  test('an accepted revision is its own step and can be redone', () {
    final h = NoteHistory(note(''));
    h.record(note('draft'), now: at(0));
    h.record(note('better'), step: true, now: at(50));
    h.record(note('better!'), now: at(100));
    expect(h.undo(), note('better'));
    expect(h.undo(), note('draft'));
    expect(h.redo(), note('better'));
  });

  test('typing after undo drops the old redo steps', () {
    final h = NoteHistory(note(''));
    h.record(note('one'), now: at(0));
    h.undo();
    h.record(note('two'), now: at(100));
    expect(h.canRedo, isFalse);
    expect(h.undo(), note(''));
  });
}

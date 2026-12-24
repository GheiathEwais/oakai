/// One state of a note.
typedef NoteState = ({String title, String content});

/// Undo and redo for a note. Quick typing is grouped into one step; a
/// [record] with `step: true`, such as an accepted revision, always stands
/// alone.
class NoteHistory {
  NoteHistory(this._current);

  static const _pause = Duration(milliseconds: 700);
  static const _limit = 100;

  NoteState _current;
  final _past = <NoteState>[], _future = <NoteState>[];
  DateTime? _lastEdit;

  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;

  void record(NoteState next, {bool step = false, DateTime? now}) {
    if (next == _current) return;
    now ??= DateTime.now();
    final last = _lastEdit;
    final grouped = !step && last != null && now.difference(last) < _pause;
    if (!grouped) {
      _past.add(_current);
      if (_past.length > _limit) _past.removeAt(0);
    }
    _future.clear();
    _current = next;
    _lastEdit = step ? null : now;
  }

  NoteState? undo() => _move(_past, _future);
  NoteState? redo() => _move(_future, _past);

  NoteState? _move(List<NoteState> from, List<NoteState> to) {
    if (from.isEmpty) return null;
    to.add(_current);
    _lastEdit = null;
    return _current = from.removeLast();
  }
}

class PlaybackHistoryEvent {
  const PlaybackHistoryEvent({
    required this.path,
    required this.startedAt,
    required this.listened,
    required this.qualified,
  });

  final String path;
  final DateTime startedAt;
  final Duration listened;
  final bool qualified;

  Map<String, Object> toJson() => toMap();

  Map<String, Object> toMap() => {
        'path': path,
        'startedAt': startedAt.toIso8601String(),
        'listenedMs': listened.inMilliseconds,
        'qualified': qualified,
      };

  factory PlaybackHistoryEvent.fromMap(Map map) => PlaybackHistoryEvent(
        path: map['path'] as String,
        startedAt: DateTime.parse(map['startedAt'] as String),
        listened: Duration(milliseconds: map['listenedMs'] as int),
        qualified: map['qualified'] as bool,
      );
}

/// Bounded selection even for out-of-order records. Feed newest first when possible.
class RecentPlays {
  final _items = <PlaybackHistoryEvent>[];
  void add(PlaybackHistoryEvent event) {
    if (_items.length == 20 &&
        !event.startedAt.isAfter(_items.last.startedAt)) {
      return;
    }
    var i = _items.length;
    while (i > 0 && event.startedAt.isAfter(_items[i - 1].startedAt)) {
      i--;
    }
    _items.insert(i, event);
    if (_items.length > 20) _items.removeLast();
  }

  List<PlaybackHistoryEvent> get items => List.unmodifiable(_items);
}

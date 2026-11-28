/// Maps overspend durations to relatable real-world equivalent activities.
///
/// Used in hard nudge cards: "In that time, you could have [activity]"
class EquivalentActivityService {
  const EquivalentActivityService();

  static const _table = [
    (minutes: 60, activity: 'Finished a book chapter 📖', icon: '📖'),
    (minutes: 45, activity: 'Done a full yoga session 🧘', icon: '🧘'),
    (minutes: 30, activity: 'Read 15 pages 📚', icon: '📚'),
    (minutes: 20, activity: 'Done a HIIT workout 💪', icon: '💪'),
    (minutes: 15, activity: 'Walked 1km 🚶', icon: '🚶'),
    (minutes: 10, activity: 'Done 30 push-ups 💪', icon: '💪'),
    (minutes: 5,  activity: 'Meditated 5 minutes 🧘', icon: '🧘'),
    (minutes: 0,  activity: 'Taken 3 deep breaths 🌬️', icon: '🌬️'),
  ];

  /// Return the most fitting activity for [overspendMinutes].
  String forMinutes(int overspendMinutes) {
    for (final row in _table) {
      if (overspendMinutes >= row.minutes) {
        return row.activity;
      }
    }
    return _table.last.activity;
  }

  /// Return just the emoji icon.
  String iconForMinutes(int overspendMinutes) {
    for (final row in _table) {
      if (overspendMinutes >= row.minutes) {
        return row.icon;
      }
    }
    return _table.last.icon;
  }
}

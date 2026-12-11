/// Represents the current time-tracking status for an entry or day.
enum StampStatus {
  notStamped(0),
  checkedIn(1),
  checkedOut(2),
  paused(3),
  unknown(4);

  final int value;
  const StampStatus(this.value);

  /// Resolves a [StampStatus] from its persisted integer [value],
  /// defaulting to [StampStatus.notStamped] if unrecognized.
  static StampStatus fromValue(int value) {
    return StampStatus.values.firstWhere((s) => s.value == value, orElse: () => StampStatus.notStamped);
  }
}

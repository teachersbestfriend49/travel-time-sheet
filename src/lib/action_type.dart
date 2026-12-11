/// Represents the specific action recorded by a time entry.
enum ActionType {
  checkIn, // 0
  checkOut, // 1
  breakStart, // 2
  breakEnd, // 3
  activityChange, // 4
  tripStart, // 5
  tripEnd, // 6
  geoIn, // 7
  geoOut; // 8

  /// Integer representation used for persistence.
  int get value => index;

  /// Resolves an [ActionType] from its persisted integer [value],
  /// clamping out-of-range inputs to valid enum bounds.
  static ActionType fromValue(int value) {
    return ActionType.values[value.clamp(0, ActionType.values.length - 1)];
  }
}

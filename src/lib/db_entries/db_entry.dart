abstract class DbEntry {
  final String id;
  final bool deleted;
  final bool writePending; // Local DB entry has not been written to remote DB yet.
  final int updatedAtMs; // The last time this entry was updated, in milliseconds since epoch (UTC)

  const DbEntry({this.id = '', this.deleted = false, this.writePending = true, this.updatedAtMs = 0});
}

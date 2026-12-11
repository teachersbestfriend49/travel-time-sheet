import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../inc/i_time_app.dart';
import '../db_entries/activity_entry.dart';

/// Page for managing user-defined notes (activities).
///
/// Supports creating entries via a [FloatingActionButton], editing and
/// deleting via row action buttons, and swipe-to-delete with confirmation.
/// Entries are sorted alphabetically by name (case-insensitive).
class NotesPage extends StatefulWidget {
  final ITimeApp iApp;

  const NotesPage({super.key, required this.iApp});

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  List<ActivityEntry> _notes = [];
  bool _loading = false;

  ITimeAppLocalDb get _iApp => widget.iApp;

  Future<void> _load() async {
    setState(() => _loading = true);
    final notes = await _iApp.dbGetEntries<ActivityEntry>();
    //talker.verbose('Loaded ${notes.length} notes from database');
    notes.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _notes = notes;
    if (mounted) setState(() => _loading = false);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  // ---------- Create / Edit Dialog ----------

  Future<void> _showNoteDialog({ActivityEntry? note}) async {
    final l10n = AppLocalizations.of(context)!;
    final nameController = TextEditingController(text: note?.name ?? '');
    final colorController = TextEditingController(text: note?.color ?? '#4CAF50');

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(note == null ? l10n.newNoteTitle : l10n.editNoteTitle),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                decoration: InputDecoration(labelText: l10n.nameLabel, border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: colorController,
                decoration: InputDecoration(labelText: l10n.colorHexLabel, border: const OutlineInputBorder()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancelButton)),
          ElevatedButton(
            onPressed: () async {
              final name = nameController.text.trim();
              if (name.isEmpty) return;
              final color = colorController.text.trim();
              if (note == null) {
                //talker.info('Creating new note: $name with color $color');
                await _iApp.dbAdd<ActivityEntry>(ActivityEntry(name: name, color: color));
              } else {
                //talker.info('Updating note ID ${note.id}: $name with color $color');
                await _iApp.dbUpdate<ActivityEntry>(id: note.id, name: name, color: color);
              }
              if (context.mounted) Navigator.of(context).pop();
              _load();
            },
            child: Text(l10n.saveButton),
          ),
        ],
      ),
    );
  }

  // ---------- Delete Confirmation ----------

  Future<void> _confirmDelete(ActivityEntry note) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteNoteTitle),
        content: Text(l10n.deleteNoteConfirm(note.name)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(l10n.cancelButton)),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.deleteButton, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      //talker.info('Deleting note: ${note.name} (ID: ${note.id})');
      await _iApp.dbUpdate<ActivityEntry>(id: note.id, deleted: true);
      _load();
    }
  }

  // ---------- GUI ----------

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.notesTitle)),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _notes.isEmpty
            ? Center(child: Text(l10n.noNotesAvailable))
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: 80),
                itemCount: _notes.length,
                itemBuilder: (context, index) {
                  final note = _notes[index];
                  return Dismissible(
                    key: Key(note.id),
                    direction: DismissDirection.endToStart,
                    onDismissed: (_) => _confirmDelete(note),
                    background: Container(
                      color: Colors.red,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: const Icon(Icons.delete, color: Colors.white),
                    ),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: _parseColor(note.color),
                        child: const Icon(Icons.flag, color: Colors.white),
                      ),
                      title: Text(note.name),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit),
                            onPressed: () => _showNoteDialog(note: note),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete, color: Colors.red),
                            onPressed: () => _confirmDelete(note),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showNoteDialog(),
        tooltip: l10n.newNoteTooltip,
        child: const Icon(Icons.add),
      ),
    );
  }

  /// Parses a 6-digit hex color string (with or without leading `#`) into a
  /// [Color], falling back to [Colors.grey] if parsing fails.
  Color _parseColor(String hex) {
    var value = hex.trim();
    if (value.startsWith('#')) value = value.substring(1);
    if (value.length == 6) {
      try {
        return Color(int.parse(value, radix: 16));
      } catch (_) {
        return Colors.grey;
      }
    }
    return Colors.grey;
  }
}

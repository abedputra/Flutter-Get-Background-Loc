import 'dart:convert';
import 'dart:io';

/// JSON-lines file queue that survives process death. Without a file path it
/// is purely in-memory (tests / platforms without storage).
///
/// Robustness:
///  * every line is decoded with `jsonDecode` on load and must be a JSON
///    object - torn writes / corrupted lines are discarded and counted in
///    [corruptLines] (reported through [onCorrupt]);
///  * the file is rewritten atomically (temp file + rename), appends are
///    flushed, and a file that lost its trailing newline is repaired on load.
class PersistentQueue {
  /// Creates a PersistentQueue.
  PersistentQueue({
    String? filePath,
    this.maxSize = 5000,
    void Function(int corruptLines)? onCorrupt,
  }) : _file = filePath == null ? null : File(filePath) {
    final f = _file;
    if (f != null && f.existsSync()) {
      var needsRewrite = false;
      String text;
      try {
        text = f.readAsStringSync();
      } catch (_) {
        // Not valid UTF-8 (torn multibyte write): decode leniently.
        text = utf8.decode(f.readAsBytesSync(), allowMalformed: true);
        needsRewrite = true;
      }
      for (final line in const LineSplitter().convert(text)) {
        if (line.trim().isEmpty) continue;
        if (isValidRecord(line)) {
          _items.add(line);
        } else {
          corruptLines++;
        }
      }
      if (text.isNotEmpty && !text.endsWith('\n')) needsRewrite = true;
      if (corruptLines > 0 || needsRewrite) _rewrite();
      if (corruptLines > 0) onCorrupt?.call(corruptLines);
    }
  }

  /// Number of unreadable lines discarded when the file was loaded.
  int corruptLines = 0;

  final File? _file;

  /// Most records kept; the oldest are dropped beyond it.
  int maxSize;
  final List<String> _items = [];

  /// Number of queued records.
  int get length => _items.length;

  /// true when nothing is queued.
  bool get isEmpty => _items.isEmpty;

  /// A record is one line holding a JSON object.
  static bool isValidRecord(String line) {
    try {
      return jsonDecode(line) is Map;
    } catch (_) {
      return false;
    }
  }

  /// Appends one JSON record.
  void add(String json) {
    // JSON-lines: a record must stay on one line.
    final line = json.contains('\n') ? json.replaceAll('\n', ' ') : json;
    _items.add(line);
    if (_items.length > maxSize) {
      final drop = (maxSize ~/ 10).clamp(1, _items.length - 1);
      _items.removeRange(0, drop); // oldest first
      _rewrite();
    } else {
      _file?.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    }
  }

  /// The first [n] records without removing them.
  List<String> peek(int n) => _items.take(n).toList();

  /// Removes the first [n] records.
  void removeFirst(int n) {
    _items.removeRange(0, n.clamp(0, _items.length));
    _rewrite();
  }

  /// Removes everything.
  void clear() {
    _items.clear();
    _rewrite();
  }

  void _rewrite() {
    final f = _file;
    if (f == null) return;
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(_items.isEmpty ? '' : '${_items.join('\n')}\n', flush: true);
    tmp.renameSync(f.path);
  }
}

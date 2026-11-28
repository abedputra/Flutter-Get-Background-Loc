import 'dart:io';

/// Monotonically increasing sequence number that survives process death.
///
/// To keep it cheap the file stores a *reserved ceiling*: numbers are handed
/// out from memory and the ceiling is only rewritten every [block] numbers.
/// After a crash the counter resumes at the stored ceiling, so it never goes
/// backwards (it may skip up to [block] numbers - gaps are harmless, reuse
/// would not be).
class SequenceCounter {
  /// Creates a SequenceCounter.
  SequenceCounter({String? filePath, this.block = 100})
    : _file = filePath == null ? null : File(filePath) {
    var start = 0;
    final f = _file;
    if (f != null) {
      try {
        if (f.existsSync()) start = int.tryParse(f.readAsStringSync().trim()) ?? 0;
      } catch (_) {
        start = 0;
      }
    }
    _next = start;
    _ceiling = start;
  }

  final File? _file;

  /// How many numbers are reserved per write to the file.
  final int block;
  late int _next;
  late int _ceiling;

  /// The last number handed out (0 = none yet).
  int get current => _next;

  /// Returns the next number (first call returns `stored + 1`).
  int next() {
    _next++;
    if (_next > _ceiling) {
      _ceiling = _next + block;
      _persist();
    }
    return _next;
  }

  void _persist() {
    final f = _file;
    if (f == null) return;
    try {
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync('$_ceiling', flush: true);
      tmp.renameSync(f.path);
    } catch (_) {
      // Never block uploading because of a storage problem.
    }
  }
}

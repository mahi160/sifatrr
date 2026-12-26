import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef Saved = ({Uint8List bytes, DateTime at});

/// Named blobs in folders: saved server answers, images and updates.
abstract class Store {
  Future<Saved?> read(String folder, String key);
  Future<void> write(String folder, String key, List<int> bytes);

  /// The size of [key], without reading it.
  Future<int?> length(String folder, String key);

  /// Like [write], a piece at a time. Keeps nothing when [chunks] fails.
  Future<void> save(String folder, String key, Stream<List<int>> chunks);
  Future<void> clear(String folder);

  /// Where [key] lives, for handing to Android.
  String path(String folder, String key);
}

class FileStore implements Store {
  FileStore(this.root);

  final Directory root;
  int _writes = 0;

  @override
  String path(String folder, String key) {
    // FNV-1a keeps long URLs within file name limits.
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(key)) {
      hash = (hash ^ byte) * 0x100000001b3;
    }
    final extension = key.endsWith('.apk') ? '.apk' : '';
    return '${root.path}/$folder/${hash.toUnsigned(63).toRadixString(16)}'
        '$extension';
  }

  @override
  Future<Saved?> read(String folder, String key) async {
    final file = File(path(folder, key));
    try {
      return (bytes: await file.readAsBytes(), at: await file.lastModified());
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(String folder, String key, List<int> bytes) async {
    final target = path(folder, key);
    await Directory('${root.path}/$folder').create(recursive: true);
    // Rename into place so a killed app never leaves half a file.
    final part = File('$target.${_writes++}.part');
    await part.writeAsBytes(bytes);
    await part.rename(target);
  }

  @override
  Future<int?> length(String folder, String key) async {
    try {
      return await File(path(folder, key)).length();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> save(String folder, String key, Stream<List<int>> chunks) async {
    final target = path(folder, key);
    await Directory('${root.path}/$folder').create(recursive: true);
    final part = File('$target.${_writes++}.part');
    try {
      final file = await part.open(mode: FileMode.write);
      try {
        await for (final chunk in chunks) {
          await file.writeFrom(chunk);
        }
      } finally {
        await file.close();
      }
      await part.rename(target);
    } catch (_) {
      try {
        await part.delete();
      } on FileSystemException {
        // Cleared with the folder before the next download.
      }
      rethrow;
    }
  }

  @override
  Future<void> clear(String folder) async {
    final directory = Directory('${root.path}/$folder');
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  /// Deletes the oldest files until [folder] is at most [maxBytes].
  Future<void> trim(String folder, int maxBytes) async {
    final directory = Directory('${root.path}/$folder');
    if (!await directory.exists()) return;
    try {
      final files = [
        await for (final entry in directory.list())
          if (entry is File) (file: entry, stat: await entry.stat()),
      ]..sort((a, b) => b.stat.modified.compareTo(a.stat.modified));
      var total = 0;
      for (final (:file, :stat) in files) {
        total += stat.size;
        if (total > maxBytes) await file.delete();
      }
    } on FileSystemException {
      // The app is writing here meanwhile; the next start trims again.
    }
  }
}

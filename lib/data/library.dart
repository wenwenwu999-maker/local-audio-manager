import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;

class Song {
    const Song({required this.id, required this.title, required this.bytes, required this.addedAt});

    final String id;
    final String title;
    final int bytes;
    final int addedAt;

    factory Song.fromRow(QueryRow row) => Song(
        id: row.read<String>('id'),
        title: row.read<String>('title'),
        bytes: row.read<int>('bytes'),
        addedAt: row.read<int>('added_at'),
    );
}

class LibraryDatabase extends GeneratedDatabase {
    LibraryDatabase(File file) : super(NativeDatabase.createInBackground(file));

    @override
    int get schemaVersion => 1;

    @override
    Iterable<TableInfo<Table, Object?>> get allTables => const [];

    @override
    List<DatabaseSchemaEntity> get allSchemaEntities => const [];

    @override
    MigrationStrategy get migration => MigrationStrategy(onCreate: (_) async {
        await customStatement('CREATE TABLE songs (id TEXT PRIMARY KEY, title TEXT NOT NULL, '
                'bytes INTEGER NOT NULL, added_at INTEGER NOT NULL)');
    });

    Future<List<Song>> songs() async {
        final rows = await customSelect('SELECT * FROM songs ORDER BY added_at, rowid').get();
        return rows.map(Song.fromRow).toList();
    }

    Future<void> insert(Song song) => customStatement(
        'INSERT INTO songs (id, title, bytes, added_at) VALUES (?, ?, ?, ?)',
        [song.id, song.title, song.bytes, song.addedAt],
    );

    Future<void> remove(String id) => customStatement('DELETE FROM songs WHERE id = ?', [id]);
}

class ImportResult {
    const ImportResult(this.song, {this.duplicate = false});
    final Song song;
    final bool duplicate;
}

/// The database indexes copied files, never paths to the user's originals.
class MusicLibrary {
    MusicLibrary(this.root) : database = LibraryDatabase(File(p.join(root.path, 'library.sqlite')));

    final Directory root;
    final LibraryDatabase database;
    Directory get musicDirectory => Directory(p.join(root.path, 'music'));
    Directory get conversionDirectory => Directory(p.join(root.path, 'conversion-tmp'));
    String pathFor(Song song) => p.join(musicDirectory.path, '${song.id}.mp3');

    Future<void> initialize() async {
        await musicDirectory.create(recursive: true);
        // Interrupted conversions are scratch files, never indexed songs or originals.
        if (await conversionDirectory.exists()) {
            await conversionDirectory.delete(recursive: true);
        }
        final known = (await database.songs()).map((song) => '${song.id}.mp3').toSet();
        // Recover files left behind by interrupted imports or deletions.
        await for (final entry in musicDirectory.list()) {
            final name = p.basename(entry.path);
            if (entry is File && (name.endsWith('.part') || name.endsWith('.rms1') ||
                    name.endsWith('.rms2') || (name.endsWith('.mp3') && !known.contains(name)))) {
                await entry.delete();
            }
        }
    }

    Future<ImportResult> importFile(File source, String originalName) async {
        if (p.extension(originalName).toLowerCase() != '.mp3') {
            throw const FormatException('请选择 MP3 文件');
        }
        final temporary = File(p.join(musicDirectory.path, '${DateTime.now().microsecondsSinceEpoch}.part'));
        File? destination;
        var committed = false;
        try {
            // Stream the copy and hash so large files do not fill memory.
            await source.openRead().pipe(temporary.openWrite());
            await validateMp3(temporary);
            final id = (await sha256.bind(temporary.openRead()).first).toString();
            final existing = (await database.songs()).where((song) => song.id == id).firstOrNull;
            if (existing != null) {
                // Re-import can repair a manually removed application copy.
                if (!await File(pathFor(existing)).exists()) {
                    await temporary.rename(pathFor(existing));
                }
                return ImportResult(existing, duplicate: true);
            }
            final song = Song(
                id: id,
                title: p.basenameWithoutExtension(originalName),
                bytes: await temporary.length(),
                addedAt: DateTime.now().millisecondsSinceEpoch,
            );
            destination = await temporary.rename(pathFor(song));
            await database.insert(song);
            committed = true;
            return ImportResult(song);
        } finally {
            if (await temporary.exists()) {
                await temporary.delete();
            }
            if (!committed && destination != null && await destination.exists()) {
                await destination.delete();
            }
        }
    }

    Future<void> delete(Song song) async {
        // Removing the index first leaves an orphan recoverable on next launch,
        // rather than a visible entry pointing at a deleted file.
        await database.remove(song.id);
        final file = File(pathFor(song));
        if (await file.exists()) {
            await file.delete();
        }
    }

    Future<void> close() => database.close();
}

/// Reject empty files and obvious renamed non-audio files before saving them.
/// Full decode validation still belongs to the playback engine.
Future<void> validateMp3(File file) async {
    final handle = await file.open();
    try {
        final length = await handle.length();
        if (length < 4) {
            throw const FormatException('文件为空或不是有效的 MP3');
        }
        final header = await handle.read(10);
        var offset = 0;
        if (header.length == 10 && header[0] == 73 && header[1] == 68 && header[2] == 51) {
            if (header.sublist(6).any((value) => value > 127)) {
                throw const FormatException('MP3 标签损坏');
            }
            offset = 10 + (header[6] << 21) + (header[7] << 14) + (header[8] << 7) + header[9];
            if (header[3] == 4 && (header[5] & 16) != 0) {
                offset += 10;
            }
        }
        if (offset >= length) {
            throw const FormatException('MP3 没有音频内容');
        }
        await handle.setPosition(offset);
        final bytes = await handle.read(65536);
        for (var i = 0; i + 3 < bytes.length; i++) {
            final version = (bytes[i + 1] >> 3) & 3;
            final layer = (bytes[i + 1] >> 1) & 3;
            final rate = bytes[i + 2] >> 4;
            final sample = (bytes[i + 2] >> 2) & 3;
            if (bytes[i] == 255 && (bytes[i + 1] & 224) == 224 && version != 1 &&
                    layer == 1 && rate != 15 && sample != 3) {
                return;
            }
        }
        throw const FormatException('未发现有效的 MP3 音频帧');
    } finally {
        await handle.close();
    }
}

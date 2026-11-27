import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shiyin/data/library.dart';

void main() {
    late Directory temporary;
    late MusicLibrary library;

    setUp(() async {
        temporary = await Directory.systemTemp.createTemp('shiyin_test_');
        library = MusicLibrary(Directory(p.join(temporary.path, 'app')));
        await library.initialize();
    });

    tearDown(() async {
        await library.close();
        await temporary.delete(recursive: true);
    });

    Future<File> fixture(String name, {int marker = 0}) async {
        final file = File(p.join(temporary.path, name));
        // An MPEG-1 Layer III header; this fixture tests import, not decoding.
        await file.writeAsBytes([255, 251, 144, 0, ...List.filled(413, marker)]);
        return file;
    }

    test('copied song survives removal of original and database reopen', () async {
        final original = await fixture('中文歌曲.MP3');
        final result = await library.importFile(original, '中文歌曲.MP3');
        final oldCache = File(p.join(library.musicDirectory.path, '${result.song.id}.rms2'));
        await oldCache.writeAsBytes([1, 2]);
        await original.delete();
        expect(await File(library.pathFor(result.song)).exists(), isTrue);
        await library.close();
        library = MusicLibrary(library.root);
        await library.initialize();
        final saved = await library.database.songs();
        expect(await oldCache.exists(), isFalse);
        expect(saved.single.title, '中文歌曲');
        expect(saved.single.bytes, 417);
        expect(await File(library.pathFor(saved.single)).length(), 417);
    });

    test('content deduplication works across renamed files', () async {
        final first = await library.importFile(await fixture('first.mp3'), 'first.mp3');
        final second = await library.importFile(await fixture('renamed.mp3'), 'renamed.mp3');
        expect(first.duplicate, isFalse);
        expect(second.duplicate, isTrue);
        expect(second.song.id, first.song.id);
        expect(await library.database.songs(), hasLength(1));
        expect(await library.musicDirectory.list().length, 1);
    });

    test('same filenames with different content remain separate', () async {
        final source = await fixture('same.mp3');
        await library.importFile(source, 'same.mp3');
        await fixture('same.mp3', marker: 1);
        await library.importFile(source, 'same.mp3');
        final songs = await library.database.songs();
        expect(songs, hasLength(2));
        expect(songs.first.id, isNot(songs.last.id));
    });

    test('bad file does not leave a row or partial copy', () async {
        final fake = File(p.join(temporary.path, 'fake.mp3'));
        await fake.writeAsString('This is a document, not music.');
        await expectLater(library.importFile(fake, 'fake.mp3'), throwsFormatException);
        expect(await library.database.songs(), isEmpty);
        expect(await library.musicDirectory.list().length, 0);
    });

    test('deletion affects only application copy', () async {
        final original = await fixture('keep.mp3');
        final imported = await library.importFile(original, 'keep.mp3');
        await library.delete(imported.song);
        expect(await original.exists(), isTrue);
        expect(await File(library.pathFor(imported.song)).exists(), isFalse);
        expect(await library.database.songs(), isEmpty);
    });

    test('startup removes interrupted imports and orphan copies', () async {
        await File(p.join(library.musicDirectory.path, 'interrupted.part')).writeAsString('incomplete');
        await File(p.join(library.musicDirectory.path, 'orphan.mp3')).writeAsString('orphan');
        await library.initialize();
        expect(await library.musicDirectory.list().length, 0);
    });

    test('reimport repairs missing application file', () async {
        final original = await fixture('repair.mp3');
        final imported = await library.importFile(original, 'repair.mp3');
        await File(library.pathFor(imported.song)).delete();
        final repaired = await library.importFile(original, 'repair.mp3');
        expect(repaired.duplicate, isTrue);
        expect(await File(library.pathFor(imported.song)).exists(), isTrue);
        expect(await library.database.songs(), hasLength(1));
    });
}

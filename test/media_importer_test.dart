import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shiyin/audio/video_converter.dart';
import 'package:shiyin/data/library.dart';
import 'package:shiyin/data/media_importer.dart';

void main() {
    late Directory temporary;
    late MusicLibrary library;
    MediaImporter? importer;
    final executable = Platform.environment['SHIYIN_FFMPEG'] ?? p.absolute('windows/tools/ffmpeg.exe');
    final hasFfmpeg = File(executable).existsSync();

    setUp(() async {
        temporary = await Directory.systemTemp.createTemp('shiyin_video_test_');
        library = MusicLibrary(Directory(p.join(temporary.path, 'library')));
        await library.initialize();
    });

    tearDown(() async {
        await importer?.dispose();
        importer = null;
        await library.close();
        await temporary.delete(recursive: true);
    });

    Future<void> expectClean() async {
        expect(await library.musicDirectory.list().toList(), isEmpty);
        expect(await library.database.songs(), isEmpty);
        if (await library.conversionDirectory.exists()) {
            expect(await library.conversionDirectory.list().toList(), isEmpty);
        }
    }

    Future<ProcessResult> ffmpeg(List<String> arguments, {bool binaryOutput = false}) async {
        final result = await Process.run(executable, ['-nostdin', '-hide_banner', '-loglevel', 'error',
            '-y', ...arguments], stdoutEncoding: binaryOutput ? null : systemEncoding);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        return result;
    }

    Future<File> video(String name, {bool audio = true, bool secondTrack = false, bool surround = false}) async {
        final file = File(p.join(temporary.path, name));
        await ffmpeg([
            '-f', 'lavfi', '-i', 'color=c=black:s=32x32:r=5:d=1',
            if (audio) ...['-f', 'lavfi', '-i', surround
                    ? 'anullsrc=r=48000:cl=5.1:d=1' : 'sine=frequency=440:sample_rate=44100:duration=1'],
            if (secondTrack) ...['-f', 'lavfi', '-i', 'sine=frequency=880:sample_rate=44100:duration=1'],
            '-map', '0:v:0', if (audio) ...['-map', '1:a:0'],
            if (secondTrack) ...['-map', '2:a:0'],
            '-c:v', 'mpeg4', '-c:a', 'aac', '-shortest', file.path,
        ]);
        return file;
    }

    void useFfmpeg() {
        importer = MediaImporter(library, converter: FfmpegVideoConverter(executable: executable));
    }

    group('real FFmpeg video imports', () {
        test('AAC video becomes decodable MP3, preserves source and survives reopen', () async {
            useFfmpeg();
            final source = await video('中文 空格 & 音轨.MP4');
            final sourceBytes = await source.readAsBytes();
            final progress = <double?>[];
            final imported = await importer!.importVideo(source, p.basename(source.path), onProgress: progress.add);
            expect(imported.song.title, '中文 空格 & 音轨');
            expect(imported.duplicate, isFalse);
            final saved = File(library.pathFor(imported.song));
            await validateMp3(saved);
            final decoded = await ffmpeg(['-i', saved.path, '-f', 's16le', '-ac', '1', '-ar', '44100', 'pipe:1'],
                    binaryOutput: true);
            expect((decoded.stdout as List<int>).length, greaterThan(80000));
            expect(await source.readAsBytes(), sourceBytes);
            expect(progress.last, 1);
            expect(await library.conversionDirectory.list().toList(), isEmpty);
            await importer!.dispose();
            importer = null;
            await library.close();
            library = MusicLibrary(library.root);
            await library.initialize();
            expect((await library.database.songs()).single.id, imported.song.id);
            expect(await saved.exists(), isTrue);
        });

        test('reimport of the same video does not add another song', () async {
            useFfmpeg();
            final source = await video('repeat.mp4');
            final first = await importer!.importVideo(source, 'repeat.mp4');
            final second = await importer!.importVideo(source, 'renamed.mp4');
            expect(second.duplicate, isTrue);
            expect(second.song.id, first.song.id);
            expect(await library.database.songs(), hasLength(1));
            expect(await library.conversionDirectory.list().toList(), isEmpty);
        });

        test('silent video and corrupt input leave no partial song, then next import succeeds', () async {
            useFfmpeg();
            final silent = await video('no_audio.mp4', audio: false);
            await expectLater(importer!.importVideo(silent, 'no_audio.mp4'), throwsA(
                    isA<VideoConversionException>().having((error) => error.message, 'message', contains('没有音轨'))));
            await expectClean();
            final corrupt = File(p.join(temporary.path, 'broken.mp4'));
            await corrupt.writeAsString('This is not a video file.');
            await expectLater(importer!.importVideo(corrupt, 'broken.mp4'), throwsA(isA<VideoConversionException>()));
            await expectClean();
            final valid = await video('next.mp4');
            await importer!.importVideo(valid, 'next.mp4');
            expect(await library.database.songs(), hasLength(1));
        });

        test('first audio track is selected and surround input can be converted', () async {
            useFfmpeg();
            final multiple = await video('two_tracks.mp4', secondTrack: true);
            final imported = await importer!.importVideo(multiple, 'two_tracks.mp4');
            final decoded = await ffmpeg(['-i', library.pathFor(imported.song), '-ss', '0.2', '-t', '0.5',
                '-f', 's16le', '-ac', '1', '-ar', '44100', 'pipe:1'], binaryOutput: true);
            final samples = ByteData.sublistView(Uint8List.fromList(decoded.stdout as List<int>));
            var signChanges = 0;
            for (var offset = 2; offset < samples.lengthInBytes; offset += 2) {
                final previous = samples.getInt16(offset - 2, Endian.little);
                final current = samples.getInt16(offset, Endian.little);
                if ((previous < 0 && current >= 0) || (previous >= 0 && current < 0)) {
                    signChanges++;
                }
            }
            // Half a second of the first 440 Hz track has about 440 zero crossings.
            expect(signChanges, inInclusiveRange(420, 460));
            final surround = await video('surround.mp4', surround: true);
            final converted = await importer!.importVideo(surround, 'surround.mp4');
            await ffmpeg(['-i', library.pathFor(converted.song), '-f', 'null', '-']);
            expect(await library.database.songs(), hasLength(2));
        });
    }, skip: hasFfmpeg ? false : 'Set SHIYIN_FFMPEG to a local FFmpeg executable to run native conversions.');

    test('cancelled conversion cleans scratch and allows another import', () async {
        final converter = _ControlledConverter();
        importer = MediaImporter(library, converter: converter);
        final source = File(p.join(temporary.path, 'source.mp4'));
        await source.writeAsString('synthetic input');
        final pending = importer!.importVideo(source, 'source.mp4');
        final cancelled = expectLater(pending, throwsA(isA<MediaImportCancelled>()));
        await converter.started.future;
        await importer!.cancel();
        await cancelled;
        await expectClean();
        await importer!.importVideo(source, 'recovered.mp4');
        expect((await library.database.songs()).single.title, 'recovered');
        expect(await source.readAsString(), 'synthetic input');
    });

    test('dispose waits for cancellation and prevents later imports', () async {
        final converter = _ControlledConverter();
        importer = MediaImporter(library, converter: converter);
        final source = File(p.join(temporary.path, 'source.mp4'));
        await source.writeAsString('synthetic input');
        final pending = importer!.importVideo(source, 'source.mp4');
        final cancelled = expectLater(pending, throwsA(isA<MediaImportCancelled>()));
        await converter.started.future;
        await importer!.dispose();
        await cancelled;
        await expectClean();
        await expectLater(importer!.importVideo(source, 'source.mp4'), throwsA(isA<VideoConversionException>()));
    });

    test('invalid converter output is rejected without committing a row', () async {
        importer = MediaImporter(library, converter: _InvalidConverter());
        final source = File(p.join(temporary.path, 'source.mp4'));
        await source.writeAsString('synthetic input');
        await expectLater(importer!.importVideo(source, 'source.mp4'), throwsFormatException);
        await expectClean();
    });
}

class _ControlledConverter extends VideoConverter {
    final started = Completer<void>();
    final _release = Completer<void>();
    var _first = true;

    @override
    Future<void> convert(File input, File output, {void Function(double? fraction)? onProgress}) async {
        if (_first) {
            _first = false;
            await output.writeAsString('incomplete output');
            started.complete();
            await _release.future;
            throw const MediaImportCancelled();
        }
        await File('test/fixtures/tone_a.mp3').copy(output.path);
    }

    @override
    Future<void> cancel() async {
        if (!_release.isCompleted) {
            _release.complete();
        }
    }
}

class _InvalidConverter extends VideoConverter {
    @override
    Future<void> convert(File input, File output, {void Function(double? fraction)? onProgress}) =>
            output.writeAsString('invalid MP3').then((_) {});

    @override
    Future<void> cancel() async {}
}

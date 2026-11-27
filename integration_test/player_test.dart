import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shiyin/ui/library_page.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:shiyin/audio/music_handler.dart';
import 'package:shiyin/data/library.dart';
import 'package:shiyin/main.dart';

Future<void> until(WidgetTester tester, bool Function() condition) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
            fail('Timed out waiting for native player state');
        }
        await tester.pump(const Duration(milliseconds: 100));
    }
}

void main() {
    IntegrationTestWidgetsFlutterBinding.ensureInitialized();

    testWidgets('native MP3 playback, seeking, queue, persistence and responsive UI', (tester) async {
        MediaKit.ensureInitialized();
        final temporary = await Directory.systemTemp.createTemp('shiyin_native_');
        final library = MusicLibrary(temporary);
        await library.initialize();
        const fixtures = String.fromEnvironment('FIXTURE_DIR', defaultValue: 'test/fixtures');
        final first = await library.importFile(File(p.join(fixtures, 'tone_a.mp3')), '午后 · 测试音轨.mp3');
        await library.importFile(File(p.join(fixtures, 'tone_b.mp3')), '慢慢听 · 测试音轨.mp3');
        final handler = MusicHandler(library);
        await handler.player.setVolume(0);
        handler.setSongs(await library.database.songs());
        final boundaryKey = GlobalKey();
        await tester.pumpWidget(RepaintBoundary(key: boundaryKey,
                child: ShiyinApp(library: library, handler: handler)));
        await tester.pumpAndSettle();
        expect(find.text('午后 · 测试音轨'), findsOneWidget);
        await tester.tap(find.text('午后 · 测试音轨'));
        await until(tester, () => handler.player.state.position > const Duration(milliseconds: 200));
        expect(handler.error.value, isNull);
        expect(handler.player.state.duration.inSeconds, greaterThanOrEqualTo(2));
        await handler.pause();
        expect(handler.player.state.playing, isFalse);
        await handler.seek(const Duration(seconds: 1));
        await until(tester, () => handler.player.state.position.inMilliseconds >= 800);
        await handler.play();
        await until(tester, () => handler.current?.id != first.song.id);
        expect(handler.current?.title, '慢慢听 · 测试音轨');
        await handler.pause();
        await tester.pumpAndSettle();

        // Exercise the visible import button with a deterministic picker result,
        // while using the actual bundled converter, SQLite library and audio engine.
        final originalPicker = FilePicker.platform;
        FilePicker.platform = _VideoPicker(p.join(fixtures, 'video_a.mp4'));
        try {
            await tester.tap(find.byKey(const ValueKey('import-video')));
            await until(tester, () => handler.songs.length == 3);
            await tester.pumpAndSettle();
            expect(find.text('视频里的声音'), findsOneWidget);
            await tester.tap(find.text('视频里的声音'));
            await until(tester, () => handler.player.state.position > const Duration(milliseconds: 200));
            expect(handler.error.value, isNull);
            expect(handler.player.state.duration.inSeconds, greaterThanOrEqualTo(2));
            await handler.pause();
            await tester.pump(const Duration(seconds: 5));
        } finally {
            FilePicker.platform = originalPicker;
        }

        const screenshots = String.fromEnvironment('SCREENSHOT_DIR');
        Future<void> screenshot(String name) async {
            if (screenshots.isEmpty) {
                return;
            }
            await tester.pumpAndSettle();
            final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(p.join(screenshots, name)).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
        }

        await screenshot('music-desktop.png');
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await screenshot('music-mobile.png');
        await tester.tap(find.text('视频里的声音').last);
        await tester.pumpAndSettle();
        expect(find.byTooltip('返回曲库'), findsOneWidget);
        await tester.tap(find.byTooltip('返回曲库'));
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(320, 640);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.enterText(find.byType(TextField), '不存在');
        await tester.pumpAndSettle();
        expect(find.text('没有找到这首歌'), findsOneWidget);
        // Exercise the Android presentation at phone and tablet widths with the real queue.
        await tester.pumpWidget(RepaintBoundary(key: boundaryKey, child: MaterialApp(
            theme: shiyinTheme().copyWith(platform: TargetPlatform.android),
            home: LibraryPage(library: library, handler: handler))));
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsNothing);
        tester.view.physicalSize = const Size(390, 844);
        await screenshot('music-android-layout.png');
        await tester.tap(find.text('视频里的声音').last);
        await tester.pumpAndSettle();
        expect(find.byTooltip('返回曲库'), findsOneWidget);
        expect(find.byType(Image), findsNothing);
        await tester.tap(find.byTooltip('返回曲库'));
        tester.view.physicalSize = const Size(1100, 800);
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsNothing);
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await handler.stop();
        await tester.pumpWidget(const SizedBox());
        await handler.close();
        await library.close();
        final reopened = MusicLibrary(temporary);
        await reopened.initialize();
        expect(await reopened.database.songs(), hasLength(3));
        await reopened.close();
        await temporary.delete(recursive: true);
    });
}

class _VideoPicker extends FilePicker {
    _VideoPicker(this.path);
    final String path;

    @override
    Future<FilePickerResult?> pickFiles({String? dialogTitle, String? initialDirectory,
            FileType type = FileType.any, List<String>? allowedExtensions,
            Function(FilePickerStatus)? onFileLoading, bool allowCompression = false,
            int compressionQuality = 0, bool allowMultiple = false, bool withData = false,
            bool withReadStream = false, bool lockParentWindow = false, bool readSequential = false}) async =>
            FilePickerResult([PlatformFile(name: '视频里的声音.mp4', path: path, size: await File(path).length())]);
}




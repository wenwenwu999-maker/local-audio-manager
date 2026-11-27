import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'audio/music_handler.dart';
import 'data/library.dart';
import 'ui/library_page.dart';
import 'ui/palette.dart';

Future<void> main() async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
        MediaKit.ensureInitialized();
        final support = await getApplicationSupportDirectory();
        // Keep the Windows library path stable across the display-name change.
        final libraryHome = Platform.isWindows ? p.join(support.parent.path, 'shiyin') : support.path;
        final library = MusicLibrary(Directory(p.join(libraryHome, 'ShiyinLibrary')));
        await library.initialize();
        final MusicHandler handler;
        if (Platform.isAndroid || Platform.isIOS) {
            handler = await AudioService.init<MusicHandler>(
                builder: () => MusicHandler(library),
                config: const AudioServiceConfig(
                    androidNotificationChannelId: 'app.shiyin.player.audio',
                    androidNotificationChannelName: 'music · 音乐播放',
                    androidStopForegroundOnPause: false,
                ),
            );
        } else {
            handler = MusicHandler(library);
        }
        await handler.configureSession();
        handler.setSongs(await library.database.songs());
        runApp(ShiyinApp(library: library, handler: handler));
    } catch (error) {
        runApp(MaterialApp(theme: shiyinTheme(), home: Scaffold(body: Center(child: Padding(
            padding: const EdgeInsets.all(32),
            child: SelectableText('music暂时无法启动。请检查存储空间或重新打开应用。\n\n$error'),
        )))));
    }
}

class ShiyinApp extends StatelessWidget {
    const ShiyinApp({super.key, required this.library, required this.handler});

    final MusicLibrary library;
    final MusicHandler handler;

    @override
    Widget build(BuildContext context) => MaterialApp(
        title: 'music',
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: shiyinTheme(),
        home: LibraryPage(library: library, handler: handler),
    );
}

ThemeData shiyinTheme() => ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: ShiyinColors.background,
    colorScheme: ColorScheme.fromSeed(
        seedColor: ShiyinColors.cyan,
        brightness: Brightness.dark,
        primary: ShiyinColors.cyan,
        onPrimary: ShiyinColors.onCyan,
        surface: ShiyinColors.surface,
        onSurface: ShiyinColors.text,
        onSurfaceVariant: ShiyinColors.muted,
        outline: ShiyinColors.border,
        surfaceContainerHighest: ShiyinColors.raised,
    ),
    fontFamily: Platform.isWindows ? 'Microsoft YaHei' : null,
    dividerColor: ShiyinColors.border,
    textTheme: const TextTheme(
        headlineLarge: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -1),
        titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        bodyMedium: TextStyle(fontSize: 14, height: 1.6),
    ),
    dialogTheme: const DialogThemeData(backgroundColor: ShiyinColors.surface, surfaceTintColor: Colors.transparent),
    popupMenuTheme: const PopupMenuThemeData(color: ShiyinColors.raised, surfaceTintColor: Colors.transparent),
    snackBarTheme: const SnackBarThemeData(
        backgroundColor: ShiyinColors.raised,
        contentTextStyle: TextStyle(color: ShiyinColors.text),
        actionTextColor: ShiyinColors.cyan,
        closeIconColor: ShiyinColors.muted,
    ),
    tooltipTheme: const TooltipThemeData(
        decoration: BoxDecoration(color: ShiyinColors.raised, borderRadius: BorderRadius.all(Radius.circular(8))),
        textStyle: TextStyle(color: ShiyinColors.text, fontSize: 12),
    ),
);

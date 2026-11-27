import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

class MediaImportCancelled implements Exception {
    const MediaImportCancelled();

    @override
    String toString() => '已取消视频转换';
}

class VideoConversionException implements Exception {
    const VideoConversionException(this.message);
    final String message;

    @override
    String toString() => message;
}

abstract class VideoConverter {
    Future<void> convert(File input, File output, {void Function(double? fraction)? onProgress});
    Future<void> cancel();
    Future<void> dispose() => cancel();
}

VideoConverter platformVideoConverter() {
    if (Platform.isWindows) {
        return FfmpegVideoConverter();
    }
    if (Platform.isAndroid) {
        return AndroidVideoConverter();
    }
    throw const VideoConversionException('当前版本的视频导入支持 Windows 和 Android');
}

/// FFmpeg runs as a bundled child process. Paths are arguments, never shell code.
class FfmpegVideoConverter extends VideoConverter {
    FfmpegVideoConverter({String? executable}) : executable = executable ??
            p.join(p.dirname(Platform.resolvedExecutable), 'tools', 'ffmpeg.exe');

    final String executable;
    Process? _process;
    bool _running = false;
    bool _cancelled = false;

    @override
    Future<void> convert(File input, File output, {void Function(double? fraction)? onProgress}) async {
        if (_running) {
            throw const VideoConversionException('已有视频正在转换，请稍后再试');
        }
        _running = true;
        _cancelled = false;
        try {
            if (!await File(executable).exists()) {
                throw const VideoConversionException('缺少视频转换组件，请完整解压新版music后重试');
            }
            if (_cancelled) {
                throw const MediaImportCancelled();
            }
            onProgress?.call(null);
            final process = await Process.start(executable, [
                '-nostdin', '-hide_banner', '-y', '-protocol_whitelist', 'file,pipe', '-i', input.path,
                '-map', '0:a:0', '-vn', '-sn', '-dn', '-map_metadata', '-1',
                '-c:a', 'libmp3lame', '-b:a', '320k', '-ar', '44100', '-ac', '2',
                '-progress', 'pipe:1', '-nostats', '-f', 'mp3', output.path,
            ], runInShell: false, mode: ProcessStartMode.normal);
            _process = process;
            if (_cancelled) {
                process.kill();
            }
            var diagnostics = '';
            double? durationSeconds;
            final errorsDone = process.stderr.transform(const Utf8Decoder(allowMalformed: true))
                    .transform(const LineSplitter()).forEach((line) {
                diagnostics += '$line\n';
                if (diagnostics.length > 16000) {
                    diagnostics = diagnostics.substring(diagnostics.length - 16000);
                }
                final duration = RegExp(r'Duration: (\d+):(\d+):(\d+(?:\.\d+)?)').firstMatch(line);
                if (duration != null) {
                    durationSeconds = int.parse(duration[1]!) * 3600 + int.parse(duration[2]!) * 60 +
                            double.parse(duration[3]!);
                }
            });
            final progressDone = process.stdout.transform(const Utf8Decoder(allowMalformed: true))
                    .transform(const LineSplitter()).forEach((line) {
                if (line.startsWith('out_time_us=')) {
                    final microseconds = int.tryParse(line.substring('out_time_us='.length));
                    final duration = durationSeconds;
                    if (!_cancelled && microseconds != null && duration != null && duration > 0) {
                        onProgress?.call((microseconds / 1000000 / duration).clamp(0.0, 0.99));
                    }
                }
            });
            final exitCode = await process.exitCode;
            await Future.wait([errorsDone, progressDone]);
            if (_cancelled) {
                throw const MediaImportCancelled();
            }
            if (exitCode != 0) {
                throw VideoConversionException(_failureMessage(diagnostics));
            }
            if (!await output.exists() || await output.length() == 0) {
                throw const VideoConversionException('视频没有可转换的音频内容');
            }
            onProgress?.call(1);
        } on ProcessException {
            throw const VideoConversionException('视频转换组件无法启动，请检查完整安装包是否被拦截');
        } finally {
            _process = null;
            _running = false;
        }
    }

    String _failureMessage(String diagnostics) {
        final text = diagnostics.toLowerCase();
        if (text.contains('matches no streams') || text.contains('does not contain any stream')) {
            return '这个视频没有音轨，无法转成 MP3';
        }
        if (text.contains('no space left')) {
            return '存储空间不足，请清理空间后重试';
        }
        if (text.contains('permission denied') || text.contains('access is denied')) {
            return '无法读取视频或写入 MP3，请检查文件权限';
        }
        return '视频转换失败，文件可能损坏或使用了不支持的编码';
    }

    @override
    Future<void> cancel() async {
        _cancelled = true;
        _process?.kill();
    }
}

class AndroidVideoConverter extends VideoConverter {
    static const _channel = MethodChannel('app.shiyin/video_converter');
    static const _progress = EventChannel('app.shiyin/video_converter_progress');

    @override
    Future<void> convert(File input, File output, {void Function(double? fraction)? onProgress}) async {
        final subscription = _progress.receiveBroadcastStream().listen((event) {
            if (event is num) {
                onProgress?.call(event.toDouble().clamp(0.0, 1.0));
            }
        }, onError: (Object _) {});
        try {
            onProgress?.call(null);
            await _channel.invokeMethod<void>('convert', {'inputPath': input.path, 'outputPath': output.path});
            onProgress?.call(1);
        } on PlatformException catch (error) {
            if (error.code == 'cancelled') {
                throw const MediaImportCancelled();
            }
            throw VideoConversionException(error.message ?? '视频转换失败，请检查文件和剩余空间');
        } finally {
            await subscription.cancel();
        }
    }

    @override
    Future<void> cancel() => _channel.invokeMethod<void>('cancel');
}

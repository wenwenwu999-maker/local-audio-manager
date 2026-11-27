import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../audio/video_converter.dart';
import 'library.dart';

export '../audio/video_converter.dart' show MediaImportCancelled, VideoConversionException;

/// Converts into app-owned scratch space, then uses the normal atomic MP3 import.
class MediaImporter {
    MediaImporter(this.library, {VideoConverter? converter}) : _converter = converter;

    final MusicLibrary library;
    VideoConverter? _converter;
    Completer<void>? _active;
    bool _cancelled = false;
    bool _disposed = false;
    bool _committing = false;

    Future<ImportResult> importVideo(File source, String originalName,
            {void Function(double? fraction)? onProgress}) async {
        if (_disposed || _active != null) {
            throw const VideoConversionException('视频导入暂不可用，请等待当前任务完成');
        }
        _active = Completer<void>();
        _cancelled = false;
        Directory? scratch;
        try {
            if (!await source.exists()) {
                throw const VideoConversionException('无法读取视频，请先将文件下载到设备');
            }
            await library.conversionDirectory.create(recursive: true);
            scratch = await library.conversionDirectory.createTemp('video_');
            final output = File(p.join(scratch.path, 'audio.mp3'));
            if (_cancelled) {
                throw const MediaImportCancelled();
            }
            final converter = _converter ??= platformVideoConverter();
            await converter.convert(source, output, onProgress: onProgress);
            if (_cancelled) {
                throw const MediaImportCancelled();
            }
            _committing = true;
            return await library.importFile(output, '${p.basenameWithoutExtension(originalName)}.mp3');
        } finally {
            try {
                if (scratch != null && await scratch.exists()) {
                    await scratch.delete(recursive: true);
                }
            } finally {
                _committing = false;
                _active?.complete();
                _active = null;
            }
        }
    }

    Future<void> cancel() async {
        if (_active == null || _committing) {
            return;
        }
        _cancelled = true;
        await _converter?.cancel();
    }

    Future<void> dispose() async {
        _disposed = true;
        final pending = _active?.future;
        await cancel();
        await pending;
        await _converter?.dispose();
    }
}

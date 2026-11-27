import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../data/library.dart';

class MusicHandler extends BaseAudioHandler {
    MusicHandler(this.library, {Player? engine}) : player = engine ?? Player() {
        _subscriptions.add(player.stream.position.listen((_) => _notify()));
        _subscriptions.add(player.stream.duration.listen((duration) {
            final item = mediaItem.value;
            if (item != null) {
                mediaItem.add(item.copyWith(duration: duration));
            }
            _broadcast();
        }));
        _subscriptions.add(player.stream.playing.listen((_) => _broadcast()));
        _subscriptions.add(player.stream.buffering.listen((_) => _broadcast()));
        _subscriptions.add(player.stream.error.listen((message) {
            error.value = '无法播放这首歌曲，文件可能已损坏。\n$message';
            unawaited(pause());
        }));
        _subscriptions.add(player.stream.completed.listen((completed) {
            if (!completed || _loading || current == null) {
                return;
            }
            final finishedId = current!.id;
            unawaited(_serialize(() async {
                if (current?.id != finishedId || !player.state.completed) {
                    return;
                }
                final index = songs.indexWhere((song) => song.id == finishedId);
                if (index >= 0 && index + 1 < songs.length) {
                    await _open(songs[index + 1]);
                } else {
                    await player.pause();
                    _broadcast();
                }
            }));
        }));
    }

    final MusicLibrary library;
    final Player player;
    final ValueNotifier<int> revision = ValueNotifier(0);
    final ValueNotifier<String?> error = ValueNotifier(null);
    final List<StreamSubscription<dynamic>> _subscriptions = [];
    List<Song> songs = [];
    Song? current;
    AudioSession? _session;
    bool _loading = false;
    bool _disposed = false;
    Future<void> _pending = Future.value();

    Future<void> configureSession() async {
        if (!Platform.isAndroid && !Platform.isIOS) {
            return;
        }
        _session = await AudioSession.instance;
        await _session!.configure(const AudioSessionConfiguration.music());
        // Stay paused after an interruption; never surprise the user with sound.
        _subscriptions.add(_session!.interruptionEventStream.listen((event) {
            if (event.begin) {
                unawaited(pause());
            }
        }));
        _subscriptions.add(_session!.becomingNoisyEventStream.listen((_) => unawaited(pause())));
    }

    void setSongs(List<Song> value) {
        songs = List.unmodifiable(value);
        queue.add(songs.map(_item).toList());
        _broadcast();
    }

    MediaItem _item(Song song) => MediaItem(id: song.id, title: song.title, artist: '本地音乐', album: 'music');

    Future<void> select(Song song) => _serialize(() => _open(song));

    Future<void> _open(Song song) async {
        final file = File(library.pathFor(song));
        if (!await file.exists()) {
            throw const FileSystemException('歌曲文件不存在，请重新导入');
        }
        if (_session != null && !await _session!.setActive(true)) {
            throw StateError('音频正被其他应用占用，请稍后播放');
        }
        _loading = true;
        error.value = null;
        current = song;
        mediaItem.add(_item(song));
        _broadcast();
        try {
            await player.open(Media(file.uri.toString()));
        } finally {
            _loading = false;
            _broadcast();
        }
    }

    Future<void> _serialize(Future<void> Function() action) {
        _pending = _pending.then((_) async {
            if (_disposed) {
                return;
            }
            try {
                await action();
            } catch (exception) {
                error.value = '播放操作失败：$exception';
                await player.pause();
                _broadcast();
            }
        });
        return _pending;
    }

    @override
    Future<void> play() => _serialize(() async {
        if (current == null) {
            if (songs.isNotEmpty) {
                await _open(songs.first);
            }
            return;
        }
        if (_session != null && !await _session!.setActive(true)) {
            throw StateError('暂时无法取得音频播放权限');
        }
        if (player.state.completed) {
            await player.seek(Duration.zero);
        }
        await player.play();
        _broadcast();
    });

    @override
    Future<void> pause() => _serialize(() async {
        await player.pause();
        _broadcast();
    });

    Future<void> toggle() => player.state.playing ? pause() : play();

    @override
    Future<void> seek(Duration position) => _serialize(() async {
        final maximum = player.state.duration.inMilliseconds;
        await player.seek(Duration(milliseconds: position.inMilliseconds.clamp(0, maximum)));
        _broadcast();
    });

    @override
    Future<void> skipToNext() => _skip(1);

    @override
    Future<void> skipToPrevious() => _skip(-1);

    Future<void> _skip(int delta) => _serialize(() async {
        if (songs.isEmpty) {
            return;
        }
        final index = songs.indexWhere((song) => song.id == current?.id);
        final next = index < 0 ? 0 : (index + delta + songs.length) % songs.length;
        await _open(songs[next]);
    });

    @override
    Future<void> skipToQueueItem(int index) async {
        if (index >= 0 && index < songs.length) {
            await select(songs[index]);
        }
    }

    @override
    Future<void> stop() => _serialize(() async {
        await player.stop();
        current = null;
        mediaItem.add(null);
        if (_session != null) {
            await _session!.setActive(false);
        }
        _broadcast();
    });

    @override
    Future<void> onTaskRemoved() => stop();

    void _notify() {
        if (!_disposed) {
            revision.value++;
        }
    }

    void _broadcast() {
        if (_disposed) {
            return;
        }
        playbackState.add(PlaybackState(
            controls: [
                MediaControl.skipToPrevious,
                player.state.playing ? MediaControl.pause : MediaControl.play,
                MediaControl.skipToNext,
                MediaControl.stop,
            ],
            systemActions: const {MediaAction.seek, MediaAction.skipToQueueItem},
            androidCompactActionIndices: const [0, 1, 2],
            processingState: current == null ? AudioProcessingState.idle
                    : _loading ? AudioProcessingState.loading
                    : player.state.buffering ? AudioProcessingState.buffering
                    : player.state.completed ? AudioProcessingState.completed : AudioProcessingState.ready,
            playing: player.state.playing,
            updatePosition: player.state.position,
            bufferedPosition: player.state.buffer,
            queueIndex: current == null ? null : songs.indexWhere((song) => song.id == current!.id),
        ));
        _notify();
    }

    Future<void> close() async {
        await _pending;
        _disposed = true;
        for (final subscription in _subscriptions) {
            await subscription.cancel();
        }
        await player.dispose();
        revision.dispose();
        error.dispose();
    }
}

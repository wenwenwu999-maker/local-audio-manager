import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../audio/music_handler.dart';
import '../data/library.dart';
import '../data/media_importer.dart';
import 'palette.dart';
import 'music_wordmark.dart';

const _ink = ShiyinColors.text;
const _muted = ShiyinColors.muted;
const _cyan = ShiyinColors.cyan;

class LibraryPage extends StatefulWidget {
    const LibraryPage({super.key, required this.library, required this.handler});

    final MusicLibrary library;
    final MusicHandler handler;

    @override
    State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
    final _search = TextEditingController();
    late final MediaImporter _importer;
    var _busy = false;
    var _deleting = false;
    var _videoBatch = false;
    var _picking = false;
    var _batchCancelled = false;
    var _progress = '';
    double? _fileProgress;
    String _query = '';
    MusicHandler get audio => widget.handler;
    bool get _videoSupported => Platform.isWindows || Platform.isAndroid;
    List<Song> get _visible => audio.songs.where((song) => song.title.toLowerCase().contains(_query)).toList();

    @override
    void initState() {
        super.initState();
        _importer = MediaImporter(widget.library);
        audio.error.addListener(_showPlaybackError);
    }

    @override
    void dispose() {
        audio.error.removeListener(_showPlaybackError);
        _search.dispose();
        unawaited(_importer.dispose());
        super.dispose();
    }

    void _showPlaybackError() {
        final error = audio.error.value;
        if (error != null && mounted) {
            _message(error);
        }
    }

    void _message(String text) {
        if (!mounted) {
            return;
        }
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), showCloseIcon: true));
    }

    Future<void> _reload() async {
        final songs = await widget.library.database.songs();
        if (mounted) {
            audio.setSongs(songs);
            setState(() {});
        }
    }

    Future<void> _import({bool video = false}) async {
        if (_busy) {
            return;
        }
        setState(() {
            _busy = true;
            _picking = true;
            _videoBatch = video;
            _batchCancelled = false;
            _fileProgress = null;
            _progress = video ? '选择视频文件…' : '选择 MP3 文件…';
        });
        try {
            final nativeVideoPicker = video && (Platform.isAndroid || Platform.isIOS);
            final result = await FilePicker.platform.pickFiles(
                type: nativeVideoPicker ? FileType.video : FileType.custom,
                allowedExtensions: nativeVideoPicker ? null : video
                        ? ['mp4', 'mov', 'mkv', 'webm', 'avi', 'm4v', '3gp', 'flv', 'wmv', 'ts', 'mpeg', 'mpg']
                        : ['mp3'],
                allowMultiple: true,
                withData: false,
                dialogTitle: video ? '选择视频，自动转为 MP3' : '将 MP3 导入music',
            );
            if (result == null || !mounted) {
                return;
            }
            setState(() => _picking = false);
            var imported = 0;
            var duplicates = 0;
            final failures = <String>[];
            for (var i = 0; i < result.files.length; i++) {
                if (_batchCancelled || !mounted) {
                    break;
                }
                final file = result.files[i];
                setState(() {
                    _fileProgress = null;
                    _progress = '${video ? '正在转为 MP3' : '正在保存'}  ${i + 1} / ${result.files.length}\n${file.name}';
                });
                try {
                    if (file.path == null) {
                        throw const FileSystemException('无法读取文件，请先将文件下载到设备');
                    }
                    final saved = video
                            ? await _importer.importVideo(File(file.path!), file.name, onProgress: (value) {
                                if (mounted && !_batchCancelled) {
                                    setState(() => _fileProgress = value?.clamp(0.0, 1.0));
                                }
                            })
                            : await widget.library.importFile(File(file.path!), file.name);
                    if (saved.duplicate) {
                        duplicates++;
                    } else {
                        imported++;
                    }
                    if (mounted) {
                        await _reload();
                    }
                } on MediaImportCancelled {
                    _batchCancelled = true;
                    break;
                } catch (error) {
                    failures.add('${file.name}\n${_readableError(error)}');
                }
            }
            if (!mounted) {
                return;
            }
            _message('${_batchCancelled ? '已取消剩余任务。' : ''}已导入 $imported 首'
                    '${duplicates > 0 ? '，跳过 $duplicates 首重复歌曲' : ''}'
                    '${failures.isNotEmpty ? '，${failures.length} 首未能导入' : ''}');
            if (failures.isNotEmpty && mounted) {
                await showDialog<void>(context: context, builder: (context) => AlertDialog(
                    title: const Text('部分文件未能导入'),
                    content: SizedBox(width: 440, child: SingleChildScrollView(child: Text(failures.join('\n\n')))),
                    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('知道了'))],
                ));
            }
        } catch (error) {
            _message('导入失败，请检查文件和剩余空间。\n${_readableError(error)}');
        } finally {
            if (mounted) {
                setState(() {
                    _busy = false;
                    _picking = false;
                });
            }
        }
    }

    String _readableError(Object error) {
        if (error is FormatException) {
            return error.message;
        }
        if (error is FileSystemException) {
            return error.message;
        }
        if (error is PlatformException) {
            return error.message ?? '无法转换这个视频，请尝试其他视频文件。';
        }
        return error.toString().replaceFirst(RegExp(r'^(Exception|StateError|Bad state):\s*'), '');
    }

    Future<void> _cancelImport() async {
        if (_batchCancelled || !_busy || _picking) {
            return;
        }
        setState(() {
            _batchCancelled = true;
            _progress = '正在取消，已保存的歌曲会保留…';
        });
        try {
            await _importer.cancel();
        } catch (error) {
            _message('已停止后续导入，正在等待当前任务结束。\n${_readableError(error)}');
        }
    }

    Future<void> _delete(Song song) async {
        final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
            title: const Text('从music中删除？'),
            content: Text('“${song.title}”的应用内副本将被删除，导入前的原文件不受影响。'),
            actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('保留')),
                FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
            ],
        ));
        if (confirmed != true || !mounted) {
            return;
        }
        setState(() {
            _busy = true;
            _deleting = true;
            _picking = true;
            _progress = '正在删除歌曲…';
            _fileProgress = null;
        });
        try {
            if (audio.current?.id == song.id) {
                await audio.stop();
            }
            await widget.library.delete(song);
            _message('已从music删除');
        } catch (error) {
            _message('删除未完全完成：$error');
        } finally {
            if (mounted) {
                await _reload();
            }
            if (mounted) {
                setState(() {
                    _busy = false;
                    _picking = false;
                    _deleting = false;
                });
            }
        }
    }

    @override
    Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: ShiyinColors.surface,
            systemNavigationBarIconBrightness: Brightness.light,
        ),
        child: Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context, constraints) {
            final wide = constraints.maxWidth >= 980;
            final compactHeight = constraints.maxHeight < 630;
            final tracks = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (wide) ...[
                    Row(children: [
                        const Expanded(child: Text('全部歌曲', style: TextStyle(
                                fontSize: 28, fontWeight: FontWeight.w700, color: _ink))),
                        SizedBox(width: 230, child: _searchBox()),
                    ]),
                    const SizedBox(height: 24),
                ] else ...[
                    _searchBox(),
                    const SizedBox(height: 10),
                ],
                if (_busy) _importProgress(),
                if (wide && audio.songs.isNotEmpty) _columnHeadings(),
                Expanded(child: _songList(wide)),
            ]);
            return Column(children: [
                Expanded(child: Padding(
                    padding: EdgeInsets.fromLTRB(wide ? 36 : 16, wide ? 24 : 10, wide ? 36 : 16, 0),
                    child: Column(children: [
                        Row(children: [
                            const Expanded(child: MusicWordmark()),
                            IconButton(tooltip: '关于 music', onPressed: _about, icon: const Icon(Icons.info_outline)),
                        ]),
                        const Divider(height: 18),
                        Expanded(child: wide ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            SizedBox(width: 260, child: SingleChildScrollView(child: _libraryCard(true))),
                            const SizedBox(width: 32),
                            Expanded(child: tracks),
                        ]) : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            if (!compactHeight) _libraryCard(false) else _importActions(),
                            SizedBox(height: compactHeight ? 8 : 14),
                            Expanded(child: tracks),
                        ])),
                    ]),
                )),
                PlayerBar(audio: audio, enabled: !_deleting),
            ]);
        }))),
    );

    Widget _importProgress() => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        decoration: BoxDecoration(color: ShiyinColors.surface, borderRadius: BorderRadius.circular(4)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
                Icon(Icons.downloading_rounded, size: 18, color: _videoBatch ? ShiyinColors.magenta : _cyan),
                const SizedBox(width: 10),
                Expanded(child: Text(_progress, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: _ink))),
                if (_fileProgress != null && !_batchCancelled) ...[
                    const SizedBox(width: 8),
                    Text('${(_fileProgress! * 100).floor()}%', style: const TextStyle(fontSize: 11, color: _muted)),
                ],
                if (!_picking) TextButton(
                    onPressed: _batchCancelled ? null : _cancelImport,
                    child: Text(_batchCancelled ? '取消中' : '取消'),
                ),
            ]),
            const SizedBox(height: 8),
            LinearProgressIndicator(
                value: _batchCancelled ? null : _fileProgress,
                backgroundColor: ShiyinColors.raised,
                color: _videoBatch ? ShiyinColors.magenta : _cyan,
                minHeight: 3,
                borderRadius: BorderRadius.circular(4),
                semanticsLabel: _progress,
            ),
        ]),
    );

    Widget _libraryCard(bool wide) {
        final bytes = audio.songs.fold<int>(0, (total, song) => total + song.bytes);
        return Container(
            padding: EdgeInsets.all(wide ? 22 : 14),
            decoration: BoxDecoration(
                gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                        colors: [Color(0xFF203D46), Color(0xFF162334), Color(0xFF201B32)]),
                border: Border.all(color: const Color(0xFF34515A)), borderRadius: BorderRadius.circular(14),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                    Container(width: 3, height: 15, color: _cyan),
                    const SizedBox(width: 9),
                    const Text('本地曲库', style: TextStyle(color: _ink, fontWeight: FontWeight.w700, fontSize: 16)),
                    if (!wide) ...[const Spacer(), Text('${audio.songs.length} 首 · ${_fileSize(bytes)}',
                            style: const TextStyle(color: _muted, fontSize: 12))],
                ]),
                if (wide) ...[
                    const SizedBox(height: 20),
                    Text('${audio.songs.length}', style: const TextStyle(color: _ink, fontSize: 66, height: 1.1,
                            fontWeight: FontWeight.w700, letterSpacing: -3)),
                    Text('首歌曲   /   ${_fileSize(bytes)}', style: const TextStyle(color: _muted, fontSize: 12)),
                    const Divider(height: 36, color: Color(0xFF38505D)),
                ] else const SizedBox(height: 12),
                _importActions(stacked: wide),
            ]),
        );
    }

    Widget _importActions({bool stacked = false}) {
        const shape = BeveledRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(7)));
        const padding = EdgeInsets.symmetric(horizontal: 18, vertical: 17);
        final addMusic = FilledButton.icon(
            key: const ValueKey('import-mp3'),
            onPressed: _busy ? null : () => _import(),
            style: FilledButton.styleFrom(shape: shape, padding: padding),
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('导入 MP3'),
        );
        final addVideo = Tooltip(
            message: _videoSupported ? '视频中的声音将自动保存为 MP3' : '视频导入暂支持 Windows 和 Android',
            child: OutlinedButton.icon(
                key: const ValueKey('import-video'),
                onPressed: _busy || !_videoSupported ? null : () => _import(video: true),
                style: OutlinedButton.styleFrom(shape: shape, padding: padding, foregroundColor: _ink,
                        side: const BorderSide(color: ShiyinColors.border)),
                icon: const Icon(Icons.video_file_outlined, size: 20, color: ShiyinColors.magenta),
                label: const Text('导入视频'),
            ),
        );
        return stacked ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            addMusic, const SizedBox(height: 10), addVideo,
        ]) : Wrap(spacing: 10, runSpacing: 6, children: [addMusic, addVideo]);
    }

    Widget _columnHeadings() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 12, 9),
        child: Row(children: [
            const SizedBox(width: 48, child: Text('#', style: TextStyle(color: _muted))),
            const Expanded(child: Text('曲名', style: TextStyle(color: _muted, fontSize: 12))),
            const SizedBox(width: 72, child: Text('格式', style: TextStyle(color: _muted, fontSize: 12))),
            const SizedBox(width: 72, child: Text('大小', style: TextStyle(color: _muted, fontSize: 12))),
            const SizedBox(width: 48),
        ]),
    );

    Widget _searchBox() => SizedBox(height: 42, child: TextField(
            controller: _search,
            onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
            decoration: InputDecoration(
                hintText: '搜索歌曲', hintStyle: const TextStyle(fontSize: 12),
                prefixIcon: const Icon(Icons.search, size: 19),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                filled: true, fillColor: ShiyinColors.surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide.none),
            ),
        ));

    Widget _songList(bool wide) {
        final visible = _visible;
        if (visible.isEmpty) {
            return Center(child: SingleChildScrollView(child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_query.isNotEmpty ? Icons.search_off_rounded : Icons.queue_music_rounded,
                            color: _muted, size: 48),
                    const SizedBox(height: 16),
                    Text(_query.isNotEmpty ? '没有找到这首歌' : '从第一首喜欢的歌开始',
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: _ink)),
                    const SizedBox(height: 8),
                    Text(_query.isNotEmpty ? '试试其他关键词' : '导入 MP3，或将视频中的声音存成歌曲。',
                            textAlign: TextAlign.center, style: const TextStyle(color: _muted, fontSize: 12)),
                    if (_query.isEmpty) ...[
                        const SizedBox(height: 18),
                        OutlinedButton.icon(onPressed: _busy ? null : _import,
                                icon: const Icon(Icons.add, size: 18), label: const Text('选择音乐文件')),
                    ],
                ]),
            )));
        }
        return ValueListenableBuilder<int>(valueListenable: audio.revision, builder: (context, _, child) =>
            ListView.separated(
                padding: const EdgeInsets.only(bottom: 24),
                itemCount: visible.length,
                separatorBuilder: (_, index) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                    final song = visible[index];
                    final selected = audio.current?.id == song.id;
                    final menu = PopupMenuButton<String>(
                        tooltip: '歌曲选项', enabled: !_busy, icon: const Icon(Icons.more_horiz, color: _muted),
                        onSelected: (_) => _delete(song),
                        itemBuilder: (_) => [const PopupMenuItem(value: 'delete', child: Text('从曲库删除'))],
                    );
                    return Material(
                        color: selected ? ShiyinColors.selected : ShiyinColors.surface,
                        borderRadius: BorderRadius.circular(8),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(onTap: _deleting ? null : () => audio.select(song),
                            child: Container(
                                padding: EdgeInsets.fromLTRB(wide ? 13 : 9, 7, wide ? 12 : 2, 7),
                                decoration: BoxDecoration(border: Border(left: BorderSide(
                                        width: 3, color: selected ? _cyan : Colors.transparent))),
                                child: Row(children: [
                                    SizedBox(width: wide ? 48 : 34, child: Text(
                                            (index + 1).toString().padLeft(2, '0'),
                                            style: TextStyle(color: selected ? _cyan : _muted, fontSize: 13,
                                                    fontFamily: 'monospace'))),
                                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                                style: TextStyle(color: selected ? _cyan : _ink,
                                                        fontWeight: FontWeight.w600, fontSize: 15)),
                                        if (!wide) Text('MP3  ·  ${_fileSize(song.bytes)}',
                                                style: const TextStyle(color: _muted, fontSize: 11)),
                                    ])),
                                    if (wide) ...[
                                        const SizedBox(width: 72, child: Text('MP3', style: TextStyle(
                                                fontFamily: 'monospace', color: _muted, fontSize: 12))),
                                        SizedBox(width: 72, child: Text(_fileSize(song.bytes),
                                                style: const TextStyle(color: _muted, fontSize: 12))),
                                    ],
                                    menu,
                                ]),
                            ),
                        ),
                    );
                },
            ),
        );
    }

    String _fileSize(int bytes) => bytes < 1048576 ? '${(bytes / 1024).toStringAsFixed(0)} KB'
            : '${(bytes / 1048576).toStringAsFixed(1)} MB';

    void _about() => showDialog<void>(context: context, builder: (context) => AlertDialog(
        title: const Text('music 1.6.1'),
        content: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min, children: [
                const Text('本地保存 · 离线聆听\n\n导入后会保存一份 MP3 副本。同一文件重复导入会自动跳过。'
                        '\n\n导入视频后，自动提取第一条音轨并转为 MP3，保存到歌曲列表。转换期间可继续听歌。'
                        '\n\n支持 MP4、MOV、MKV 等常见视频，具体兼容性取决于视频内的音频编码。'
                        '\n\n点击歌曲开始播放，按列表顺序自动播放下一首。列表结束后停止。'
                        '\n\n歌曲保存在当前设备，卸载或清除应用数据可能删除音乐。请保留原文件作为备份。'),
                const SizedBox(height: 16),
                const Text('资料库位置', style: TextStyle(fontWeight: FontWeight.w700)),
                SelectableText(widget.library.root.path, style: const TextStyle(fontSize: 11, color: _muted)),
            ],
        )),
        actions: [
            TextButton(onPressed: () => showLicensePage(context: context, applicationName: 'music'),
                    child: const Text('开源许可')),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('完成')),
        ],
    ));
}

class PlayerBar extends StatefulWidget {
    const PlayerBar({super.key, required this.audio, required this.enabled, this.expanded = false});
    final MusicHandler audio;
    final bool enabled;
    final bool expanded;

    @override
    State<PlayerBar> createState() => _PlayerBarState();
}

class _PlayerBarState extends State<PlayerBar> {
    double? _drag;

    @override
    Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: widget.audio.revision,
        builder: (context, _, child) => LayoutBuilder(builder: (context, constraints) {
            final audio = widget.audio;
            final state = audio.player.state;
            final wide = constraints.maxWidth >= 720;
            final available = audio.songs.isNotEmpty && widget.enabled;
            final duration = state.duration.inMilliseconds.toDouble();
            final position = (_drag ?? state.position.inMilliseconds.toDouble())
                    .clamp(0.0, math.max(1.0, duration)).toDouble();
            final controls = Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: '上一首', onPressed: available ? audio.skipToPrevious : null,
                        icon: const Icon(Icons.skip_previous_rounded, size: 25)),
                const SizedBox(width: 8),
                IconButton.filled(
                    tooltip: state.playing ? '暂停' : '播放',
                    style: IconButton.styleFrom(backgroundColor: _cyan, foregroundColor: ShiyinColors.onCyan,
                            disabledBackgroundColor: ShiyinColors.raised,
                            disabledForegroundColor: _muted,
                            shape: const BeveledRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
                            fixedSize: const Size(48, 48)),
                    onPressed: available ? audio.toggle : null,
                    icon: Icon(state.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 28),
                ),
                const SizedBox(width: 8),
                IconButton(tooltip: '下一首', onPressed: available ? audio.skipToNext : null,
                        icon: const Icon(Icons.skip_next_rounded, size: 25)),
            ]);
            final title = InkWell(
                onTap: widget.expanded || audio.current == null ? null : () => _openPlayer(context),
                child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
                    children: [
                        Text(audio.current?.title ?? '还没有正在播放的音乐', maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _ink)),
                        const SizedBox(height: 3),
                        Text(audio.current == null ? '选择一首，开始聆听' : state.playing ? '正在播放 · MP3' : '已暂停 · MP3',
                                style: const TextStyle(fontSize: 10, color: _muted)),
                    ],
                )),
            ]));
            final timeline = Row(children: [
                Text(_time(Duration(milliseconds: position.round())), style: const TextStyle(fontSize: 10, color: _muted)),
                Expanded(child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(trackHeight: 3, thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 5), overlayShape: const RoundSliderOverlayShape(overlayRadius: 12)),
                    child: Slider(
                        label: _time(Duration(milliseconds: position.round())),
                        min: 0, max: math.max(1.0, duration), value: position,
                        onChanged: duration > 0 && available ? (value) => setState(() => _drag = value) : null,
                        onChangeEnd: duration > 0 && available ? (value) async {
                            await audio.seek(Duration(milliseconds: value.round()));
                            if (mounted) {
                                setState(() => _drag = null);
                            }
                        } : null,
                    ),
                )),
                Text(_time(state.duration), style: const TextStyle(fontSize: 10, color: _muted)),
            ]);
            return Container(
                margin: EdgeInsets.fromLTRB(wide ? 24 : 8, 6, wide ? 24 : 8, wide ? 14 : 6),
                decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF122C36), Color(0xFF121E30), Color(0xFF211D32)]),
                    border: Border.all(color: ShiyinColors.border), borderRadius: BorderRadius.circular(14)),

                padding: EdgeInsets.fromLTRB(wide ? 30 : 20, 14, wide ? 30 : 20, 12),
                child: wide ? Row(children: [
                    Expanded(flex: 3, child: title),
                    const SizedBox(width: 28),
                    Expanded(flex: 5, child: Column(mainAxisSize: MainAxisSize.min, children: [controls, timeline])),
                    const SizedBox(width: 28),
                    const Expanded(flex: 2, child: Row(mainAxisAlignment: MainAxisAlignment.end,
                        children: [Icon(Icons.format_list_numbered_rounded, color: _muted, size: 17), SizedBox(width: 8),
                            Text('顺序播放', style: TextStyle(fontSize: 11, color: _muted))],
                    )),
                ]) : Column(mainAxisSize: MainAxisSize.min, children: [
                    Row(children: [Expanded(child: title), const SizedBox(width: 8), controls]),
                    timeline,
                ]),
            );
        }),
    );

    Future<void> _openPlayer(BuildContext context) => showDialog<void>(
        context: context,
        builder: (context) => Dialog.fullscreen(child: SafeArea(child: Column(children: [
            Align(alignment: Alignment.centerRight, child: IconButton(tooltip: '返回曲库',
                    onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))),
            Expanded(child: Center(child: ValueListenableBuilder<int>(valueListenable: widget.audio.revision,
                            builder: (context, _, child) => Padding(padding: const EdgeInsets.all(24),
                                    child: Text(widget.audio.current?.title ?? '选择歌曲', textAlign: TextAlign.center,
                                            style: Theme.of(context).textTheme.headlineLarge?.copyWith(color: _ink, fontSize: MediaQuery.sizeOf(context).width >= 720 ? 48 : 30)))))),
            PlayerBar(audio: widget.audio, enabled: true, expanded: true),
        ]))),
    );

    String _time(Duration duration) {
        final seconds = duration.inSeconds;
        return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    }
}



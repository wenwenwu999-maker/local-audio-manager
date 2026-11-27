These two MP3 files are synthetic sine waves generated for this project with FFmpeg.
They contain no third-party music. The native integration test mutes playback.

- tone_a.mp3: 440 Hz, 3 seconds.
- tone_b.mp3: 660 Hz, 5 seconds.

Generation parameters: lavfi sine, volume=0.05, libmp3lame, q:a=5.
# 视频测试素材

video_a.mp4 为自生成的 3 秒黑色视频与 523 Hz 正弦波音频，用于验证视频导入和 MP3 播放。
不包含第三方音乐。


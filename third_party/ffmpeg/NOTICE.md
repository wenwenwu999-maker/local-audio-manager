# FFmpeg used by the Windows video importer

The Windows package includes an unmodified, separate FFmpeg command-line executable
at `tools/ffmpeg.exe`. Shiyin starts this executable to convert local video audio to
MP3. FFmpeg is copyright (c) 2000–2024 the FFmpeg developers and other contributors.
This build is licensed under GNU GPL version 3 or later and is provided without
warranty. The full license is in `COPYING.GPLv3`; FFmpeg's own component licensing
explanation is in `FFmpeg-LICENSE.md`. These notices apply to FFmpeg and do not
replace the licenses of other components of Shiyin.

## Binary provenance and integrity

- Version: `7.1-essentials_build-www.gyan.dev` for Windows x86-64.
- Binary obtained from the `imageio-ffmpeg` 0.7.0 Windows wheel, originally named
  `imageio_ffmpeg/binaries/ffmpeg-win-x86_64-v7.1.exe`.
- The binary is copied unchanged; only the file name is shortened to `ffmpeg.exe`.
- Size: 87,638,016 bytes.
- SHA-256: `2ce797a0f88d7f067180338fb227f7b1928ea727bd9a4d7a1d022f7c52af71a3`.
- Original builder's release: https://github.com/GyanD/codexffmpeg/releases/tag/7.1
- Original builder's site: https://www.gyan.dev/ffmpeg/builds/
- Imageio's binary acquisition script:
  https://github.com/imageio/imageio-ffmpeg/blob/v0.7.0/tasks.py
- Imageio's binary mirror:
  https://github.com/imageio/imageio-binaries/blob/master/ffmpeg/ffmpeg-win-x86_64-v7.1.exe

`BUILD.txt` is the complete `ffmpeg -version` output from the bundled executable,
including its configure flags and library versions. It was built with GCC 14.2.0
(MSYS2 project), with `--enable-gpl`, `--enable-version3`, `--enable-static` and
`--enable-libmp3lame`. The imageio Python wrapper is not required at runtime.

## Source and building information

Gyan's 7.1 release identifies this FFmpeg source commit:

- https://github.com/FFmpeg/FFmpeg/commit/b08d7969c5
- Source archive: https://github.com/FFmpeg/FFmpeg/archive/b08d7969c5.tar.gz
- FFmpeg build instructions at that revision:
  https://github.com/FFmpeg/FFmpeg/blob/b08d7969c5/INSTALL.md
- Windows build notes:
  https://github.com/FFmpeg/FFmpeg/blob/b08d7969c5/doc/platform.texi

Shiyin has not patched or rebuilt this executable. The configure flags in
`BUILD.txt` describe the upstream binary, including optional external libraries.
The FFmpeg archive alone does not contain the source of all those external
libraries or the original builder's complete dependency build environment. For
redistribution, retain these licenses and obtain/offer the corresponding source
for the complete selected build, including external dependencies, in accordance
with `COPYING.GPLv3`. The source links here identify upstream provenance; they are
not a claim that this directory contains the complete corresponding source.

FFmpeg project: https://ffmpeg.org/
License information: https://ffmpeg.org/legal.html

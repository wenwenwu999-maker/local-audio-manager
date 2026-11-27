# Android MP3 encoder

LAME 3.100, https://lame.sourceforge.io/ . Source distribution:
https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz

The complete upstream source is included in ../lame-3.100 in the source package.
COPYING and LICENSE are included here and in the source tree. LAME is built as
a separate libmp3lame.so shared library, linked by libshiyin_lame.so.
The application's Android CMakeLists.txt and config.h describe the build.
Use the Android NDK and CMake versions configured by the Flutter project.
The handwritten JNI wrapper is in android/app/src/main/cpp/lame_bridge.cpp.

Video demuxing/decoding uses Android MediaExtractor and MediaCodec. No FFmpeg
executable is included in the Android application. Native libraries are linked
with 16 KB maximum page alignment.

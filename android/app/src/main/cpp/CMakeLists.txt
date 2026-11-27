cmake_minimum_required(VERSION 3.22.1)
project(shiyin_audio_conversion LANGUAGES C CXX)

set(LAME_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../third_party/lame-3.100")
set(LAME_SOURCES
    VbrTag.c bitstream.c encoder.c fft.c gain_analysis.c id3tag.c lame.c newmdct.c
    presets.c psymodel.c quantize.c quantize_pvt.c reservoir.c set_get.c tables.c
    takehiro.c util.c vbrquantize.c version.c mpglib_interface.c)
list(TRANSFORM LAME_SOURCES PREPEND "${LAME_ROOT}/libmp3lame/")

# A separate shared library allows replacement/relinking under LAME's LGPL.
add_library(mp3lame SHARED ${LAME_SOURCES})
target_include_directories(mp3lame PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}" "${LAME_ROOT}/libmp3lame")
target_include_directories(mp3lame PUBLIC "${LAME_ROOT}/include")
target_compile_definitions(mp3lame PRIVATE HAVE_CONFIG_H)
target_link_libraries(mp3lame PRIVATE m)
target_link_options(mp3lame PRIVATE "-Wl,-z,max-page-size=16384")

add_library(shiyin_lame SHARED lame_bridge.cpp)
target_compile_features(shiyin_lame PRIVATE cxx_std_17)
target_compile_options(shiyin_lame PRIVATE -Wall -Wextra -Werror)
target_link_libraries(shiyin_lame PRIVATE mp3lame)
target_link_options(shiyin_lame PRIVATE "-Wl,-z,max-page-size=16384")

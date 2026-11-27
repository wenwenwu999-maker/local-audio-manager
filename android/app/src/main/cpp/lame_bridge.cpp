#include <jni.h>
#include <lame.h>

#include <cstdint>
#include <new>
#include <vector>

namespace {
struct Encoder {
    lame_t lame;
    int input_channels;
};

void throw_error(JNIEnv* env, const char* message) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) {
        env->ThrowNew(type, message);
    }
}

jbyteArray bytes(JNIEnv* env, const std::vector<unsigned char>& buffer, int count) {
    if (count < 0) {
        throw_error(env, "MP3 encoding failed");
        return nullptr;
    }
    jbyteArray result = env->NewByteArray(count);
    if (result != nullptr && count > 0) {
        env->SetByteArrayRegion(result, 0, count, reinterpret_cast<const jbyte*>(buffer.data()));
    }
    return result;
}
}

extern "C" JNIEXPORT jlong JNICALL
Java_app_shiyin_shiyin_LameEncoder_nativeCreate(JNIEnv* env, jobject, jint sample_rate, jint channels) {
    if (sample_rate < 8000 || sample_rate > 192000 || channels < 1 || channels > 2) {
        throw_error(env, "Unsupported audio format");
        return 0;
    }
    Encoder* encoder = new (std::nothrow) Encoder{lame_init(), channels};
    if (encoder == nullptr || encoder->lame == nullptr) {
        delete encoder;
        throw_error(env, "Cannot initialize MP3 encoder");
        return 0;
    }
    lame_t lame = encoder->lame;
    lame_set_in_samplerate(lame, sample_rate);
    lame_set_out_samplerate(lame, 44100);
    lame_set_num_channels(lame, 2);
    lame_set_mode(lame, JOINT_STEREO);
    lame_set_brate(lame, 320);
    lame_set_quality(lame, 2);
    lame_set_VBR(lame, vbr_off);
    lame_set_bWriteVbrTag(lame, 0);
    lame_set_write_id3tag_automatic(lame, 0);
    if (lame_init_params(lame) < 0) {
        lame_close(lame);
        delete encoder;
        throw_error(env, "Cannot configure MP3 encoder");
        return 0;
    }
    return reinterpret_cast<jlong>(encoder);
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_app_shiyin_shiyin_LameEncoder_nativeEncode(JNIEnv* env, jobject, jlong handle, jshortArray pcm) {
    auto* encoder = reinterpret_cast<Encoder*>(handle);
    const jsize sample_count = env->GetArrayLength(pcm);
    if (encoder == nullptr || sample_count <= 0 || sample_count > 1048576 ||
            sample_count % encoder->input_channels != 0) {
        throw_error(env, "Invalid PCM buffer");
        return nullptr;
    }
    const int frames = sample_count / encoder->input_channels;
    // Resampling from 8 kHz to 44.1 kHz can increase the encoded sample count.
    std::vector<unsigned char> output(static_cast<size_t>(frames) * 8 + 7200);
    jshort* input = env->GetShortArrayElements(pcm, nullptr);
    if (input == nullptr) {
        return nullptr;
    }
    const int written = encoder->input_channels == 1
            ? lame_encode_buffer(encoder->lame, input, input, frames, output.data(), static_cast<int>(output.size()))
            : lame_encode_buffer_interleaved(encoder->lame, input, frames, output.data(), static_cast<int>(output.size()));
    env->ReleaseShortArrayElements(pcm, input, JNI_ABORT);
    return bytes(env, output, written);
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_app_shiyin_shiyin_LameEncoder_nativeFlush(JNIEnv* env, jobject, jlong handle) {
    auto* encoder = reinterpret_cast<Encoder*>(handle);
    if (encoder == nullptr) {
        throw_error(env, "MP3 encoder is closed");
        return nullptr;
    }
    std::vector<unsigned char> output(16384);
    return bytes(env, output, lame_encode_flush(encoder->lame, output.data(), static_cast<int>(output.size())));
}

extern "C" JNIEXPORT void JNICALL
Java_app_shiyin_shiyin_LameEncoder_nativeClose(JNIEnv*, jobject, jlong handle) {
    auto* encoder = reinterpret_cast<Encoder*>(handle);
    if (encoder != nullptr) {
        lame_close(encoder->lame);
        delete encoder;
    }
}

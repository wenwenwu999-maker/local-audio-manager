package app.shiyin.shiyin

import java.io.Closeable

internal class LameEncoder(sampleRate: Int, channels: Int) : Closeable {
    private var handle = nativeCreate(sampleRate, channels)

    fun encode(pcm: ShortArray): ByteArray {
        check(handle != 0L) { "MP3 编码器已关闭" }
        return nativeEncode(handle, pcm)
    }

    fun flush(): ByteArray {
        check(handle != 0L) { "MP3 编码器已关闭" }
        return nativeFlush(handle)
    }

    override fun close() {
        if (handle != 0L) {
            nativeClose(handle)
            handle = 0
        }
    }

    private external fun nativeCreate(sampleRate: Int, channels: Int): Long
    private external fun nativeEncode(handle: Long, pcm: ShortArray): ByteArray
    private external fun nativeFlush(handle: Long): ByteArray
    private external fun nativeClose(handle: Long)

    companion object {
        init {
            System.loadLibrary("shiyin_lame")
        }
    }
}

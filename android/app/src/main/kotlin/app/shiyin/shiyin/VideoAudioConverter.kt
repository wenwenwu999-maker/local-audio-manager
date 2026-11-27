package app.shiyin.shiyin

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.SystemClock

import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

internal class ConversionException(val code: String, message: String) : Exception(message)

internal class VideoAudioConverter {
    fun convert(input: File, output: File, cancelled: AtomicBoolean, progress: (Double?) -> Unit) {
        if (!input.isFile || !input.canRead()) {
            throw ConversionException("conversion_failed", "无法读取视频文件，请重新选择")
        }
        if (input.canonicalPath == output.canonicalPath || output.exists()) {
            throw ConversionException("conversion_failed", "转换目标已存在，请重新导入")
        }
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        var started = false
        var encoder: LameEncoder? = null
        var completed = false
        try {
            checkCancelled(cancelled)
            extractor.setDataSource(input.path)
            val audioTrack = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw ConversionException("no_audio", "该视频没有音轨，无法转为 MP3")
            extractor.selectTrack(audioTrack)
            val inputFormat = extractor.getTrackFormat(audioTrack)
            val mime = inputFormat.getString(MediaFormat.KEY_MIME)
                    ?: throw ConversionException("unsupported", "无法识别视频的音频编码")
            val durationUs = if (inputFormat.containsKey(MediaFormat.KEY_DURATION)) {
                inputFormat.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }
            // Request 16-bit PCM and stereo downmix where the decoder supports it.
            inputFormat.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            inputFormat.setInteger("max-output-channel-count", 2)
            val decoder = try {
                MediaCodec.createDecoderByType(mime)
            } catch (_: Exception) {
                throw ConversionException("unsupported", "此设备不支持视频的音频编码（$mime）")
            }
            codec = decoder
            decoder.configure(inputFormat, null, null, 0)
            decoder.start()
            started = true
            progress(if (durationUs > 0) 0.0 else null)

            var inputEnded = false
            var outputEnded = false
            var pcmFormat: MediaFormat? = null
            var sampleRate = 0
            var channels = 0
            var encoding = AudioFormat.ENCODING_PCM_16BIT
            var frames = 0L
            var lastActivity = SystemClock.elapsedRealtime()
            var lastProgress = 0L
            val info = MediaCodec.BufferInfo()
            output.parentFile?.mkdirs()
            FileOutputStream(output).buffered().use { stream ->
                while (!outputEnded) {
                    checkCancelled(cancelled)
                    if (!inputEnded) {
                        val inputIndex = decoder.dequeueInputBuffer(10_000)
                        if (inputIndex >= 0) {
                            val buffer = decoder.getInputBuffer(inputIndex)
                                    ?: throw ConversionException("conversion_failed", "无法读取解码缓冲区")
                            buffer.clear()
                            val size = extractor.readSampleData(buffer, 0)
                            if (size < 0) {
                                decoder.queueInputBuffer(inputIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                inputEnded = true
                            } else {
                                if ((extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_ENCRYPTED) != 0) {
                                    throw ConversionException("unsupported", "此视频的音轨受到保护，无法转换")
                                }
                                decoder.queueInputBuffer(inputIndex, 0, size, extractor.sampleTime.coerceAtLeast(0), 0)
                                extractor.advance()
                            }
                            lastActivity = SystemClock.elapsedRealtime()
                        }
                    }
                    val outputIndex = decoder.dequeueOutputBuffer(info, 10_000)
                    if (outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        pcmFormat = decoder.outputFormat
                    } else if (outputIndex >= 0) {
                        try {
                            if (info.size > 0 && (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                                val format = pcmFormat ?: decoder.outputFormat
                                val currentRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                                val currentChannels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                                val currentEncoding = if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                                    format.getInteger(MediaFormat.KEY_PCM_ENCODING)
                                } else {
                                    AudioFormat.ENCODING_PCM_16BIT
                                }
                                if (currentChannels !in 1..2 || currentRate !in 8000..192000 ||
                                        currentEncoding !in intArrayOf(AudioFormat.ENCODING_PCM_16BIT,
                                                AudioFormat.ENCODING_PCM_FLOAT)) {
                                    throw ConversionException("unsupported", "此视频的音轨格式暂不支持，请选择普通单声道或立体声视频")
                                }
                                if (encoder == null) {
                                    sampleRate = currentRate
                                    channels = currentChannels
                                    encoding = currentEncoding
                                    encoder = LameEncoder(sampleRate, channels)
                                } else if (sampleRate != currentRate || channels != currentChannels ||
                                        encoding != currentEncoding) {
                                    throw ConversionException("unsupported", "视频中途改变音频格式，暂时无法转换")
                                }
                                val pcm = decoder.getOutputBuffer(outputIndex)
                                        ?: throw ConversionException("conversion_failed", "无法获取视频音频")
                                pcm.position(info.offset)
                                pcm.limit(info.offset + info.size)
                                val samples = pcmSamples(pcm.slice().order(ByteOrder.nativeOrder()), encoding)
                                if (samples.isNotEmpty()) {
                                    if (samples.size % channels != 0) {
                                        throw ConversionException("conversion_failed", "视频音频数据不完整")
                                    }
                                    stream.write(encoder!!.encode(samples))
                                    frames += samples.size / channels
                                }
                                val now = SystemClock.elapsedRealtime()
                                if (now - lastProgress >= 100) {
                                    progress(if (durationUs > 0) {
                                        (info.presentationTimeUs.toDouble() / durationUs).coerceIn(0.0, 0.99)
                                    } else {
                                        null
                                    })
                                    lastProgress = now
                                }
                            }
                            outputEnded = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                            lastActivity = SystemClock.elapsedRealtime()
                        } finally {
                            decoder.releaseOutputBuffer(outputIndex, false)
                        }
                    }
                    if (SystemClock.elapsedRealtime() - lastActivity > 30_000) {
                        throw ConversionException("conversion_failed", "音频解码超时，文件可能已损坏")
                    }
                }
                checkCancelled(cancelled)
                if (frames == 0L || encoder == null) {
                    throw ConversionException("no_audio", "该视频没有可转换的音频内容")
                }
                stream.write(encoder!!.flush())
            }
            checkCancelled(cancelled)
            completed = true
            progress(1.0)
        } finally {
            encoder?.close()
            if (started) {
                try {
                    codec?.stop()
                } catch (_: Exception) {
                    // A failed decoder may already have stopped.
                }
            }
            codec?.release()
            extractor.release()
            if (!completed) {
                output.delete()
            }
        }
    }

    private fun pcmSamples(buffer: ByteBuffer, encoding: Int): ShortArray {
        val sampleBytes = if (encoding == AudioFormat.ENCODING_PCM_FLOAT) 4 else 2
        if (buffer.remaining() % sampleBytes != 0 || buffer.remaining() > 2_097_152) {
            throw ConversionException("conversion_failed", "视频音频缓冲区无效")
        }
        return if (encoding == AudioFormat.ENCODING_PCM_FLOAT) {
            ShortArray(buffer.remaining() / 4) {
                val sample = buffer.float
                if (sample.isFinite()) {
                    (sample.coerceIn(-1f, 1f) * 32767f).roundToInt().toShort()
                } else {
                    0
                }
            }
        } else {
            ShortArray(buffer.remaining() / 2).also { buffer.asShortBuffer().get(it) }
        }
    }

    private fun checkCancelled(cancelled: AtomicBoolean) {
        if (cancelled.get() || Thread.currentThread().isInterrupted) {
            throw ConversionException("cancelled", "已取消视频转换")
        }
    }
}

package app.shiyin.shiyin

import android.os.Handler
import android.os.Looper

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Lives with the cached audio Flutter engine, independently of Activity recreation. */
class VideoConverterPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private var cancellation: AtomicBoolean? = null
    private var attached = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = true
        methods = MethodChannel(binding.binaryMessenger, "app.shiyin/video_converter").also {
            it.setMethodCallHandler(this)
        }
        events = EventChannel(binding.binaryMessenger, "app.shiyin/video_converter_progress").also {
            it.setStreamHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        cancellation?.set(true)
        methods?.setMethodCallHandler(null)
        events?.setStreamHandler(null)
        eventSink = null
        executor.shutdown()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "cancel" -> {
                cancellation?.set(true)
                result.success(null)
            }
            "convert" -> convert(call, result)
            else -> result.notImplemented()
        }
    }

    private fun convert(call: MethodCall, result: MethodChannel.Result) {
        val input = call.argument<String>("inputPath")
        val output = call.argument<String>("outputPath")
        if (input.isNullOrBlank() || output.isNullOrBlank()) {
            result.error("conversion_failed", "请选择有效的视频文件", null)
            return
        }
        if (cancellation != null) {
            result.error("busy", "正在转换另一个视频，请稍候", null)
            return
        }
        val token = AtomicBoolean(false)
        cancellation = token
        executor.execute {
            var failure: ConversionException? = null
            try {
                VideoAudioConverter().convert(File(input), File(output), token) { fraction ->
                    main.post {
                        if (attached && cancellation === token && !token.get()) {
                            eventSink?.success(fraction)
                        }
                    }
                }
            } catch (error: ConversionException) {
                failure = error
            } catch (_: LinkageError) {
                failure = ConversionException("conversion_failed", "MP3 转换组件未能加载，请重新安装应用")
            } catch (_: Exception) {
                failure = if (token.get()) {
                    ConversionException("cancelled", "已取消视频转换")
                } else {
                    ConversionException("conversion_failed", "视频转换失败，请检查文件是否完整、格式是否受支持及剩余空间")
                }
            }
            val error = failure
            main.post {
                cancellation = null
                if (attached) {
                    if (error == null) {
                        result.success(null)
                    } else {
                        result.error(error.code, error.message, null)
                    }
                }
            }
        }
    }
}

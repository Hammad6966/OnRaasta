package com.example.onraasta

import ai.onnxruntime.OnnxJavaType
import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import ai.onnxruntime.TensorInfo
import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min
import kotlin.math.round

internal class LocalImageDiagnosis(private val activity: Activity) {
    companion object {
        const val IMPORT_REQUEST = 8124
        private const val SIZE = 640
        private const val CANDIDATES = 8400
        private const val FLAT_CLASS = 5
        private const val CONFIDENCE = 0.50f
        private const val MODEL_BYTES = 89_677_750L
        private const val SHA256 = "8cd9bd96c22491ce5f09b7f5124259e11dd53cf52f8e8665f50d53584578042a"
    }

    private val model = File(activity.noBackupFilesDir, "car_defects_model.onnx")
    private val worker = Executors.newSingleThreadExecutor()
    private val busy = AtomicBoolean()
    private var importReply: MethodChannel.Result? = null
    private var session: OrtSession? = null
    @Volatile private var closed = false

    fun handle(call: MethodCall, reply: MethodChannel.Result) {
        if (closed) {
            reply.error("unavailable", "Reopen the breakdown report and try again.", null)
            return
        }
        when (call.method) {
            "status" -> reply.success(
                Build.VERSION.SDK_INT >= 28 && model.isFile && model.length() == MODEL_BYTES
            )
            "import" -> {
                if (Build.VERSION.SDK_INT < 28) {
                    reply.error("android_version", "On-device diagnosis requires Android 9 or later.", null)
                    return
                }
                if (busy.get() || importReply != null) {
                    reply.error("busy", "Wait for the current image operation to finish.", null)
                    return
                }
                val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*" // Some Android file providers give ONNX files an unknown MIME type.
                }
                importReply = reply
                try {
                    activity.startActivityForResult(picker, IMPORT_REQUEST)
                } catch (_: RuntimeException) {
                    importReply = null
                    reply.error("picker", "Could not open the Android file picker.", null)
                }
            }
            "analyze" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrEmpty()) {
                    reply.error("photo", "Choose a photo first.", null)
                    return
                }
                if (importReply != null) {
                    reply.error("busy", "Finish selecting the model first.", null)
                    return
                }
                enqueue(reply) { analyze(File(path)) }
            }
            else -> reply.notImplemented()
        }
    }

    fun onImportResult(uri: Uri?) {
        val reply = importReply ?: return
        importReply = null
        if (uri == null) {
            reply.success(false)
        } else {
            enqueue(reply) {
                install(uri)
                true
            }
        }
    }

    private fun enqueue(reply: MethodChannel.Result, action: () -> Any) {
        if (!busy.compareAndSet(false, true)) {
            reply.error("busy", "Wait for the current image operation to finish.", null)
            return
        }
        worker.execute {
            try {
                val value = action()
                activity.runOnUiThread {
                    busy.set(false)
                    if (!closed) reply.success(value)
                }
            } catch (error: Exception) {
                fail(reply, error as? DiagnosisError)
            } catch (_: LinkageError) {
                fail(reply, DiagnosisError("runtime", "The Android ONNX runtime is unavailable on this device."))
            } catch (_: OutOfMemoryError) {
                fail(reply, DiagnosisError("memory", "This device ran out of memory for photo analysis."))
            }
        }
    }

    private fun fail(reply: MethodChannel.Result, error: DiagnosisError?) {
        activity.runOnUiThread {
            busy.set(false)
            if (!closed) reply.error(error?.code ?: "unavailable",
                error?.message ?: "Photo analysis is unavailable. Use text or manual diagnosis.", null)
        }
    }

    private fun install(uri: Uri) {
        val digest = MessageDigest.getInstance("SHA-256")
        val temporary = File.createTempFile("colcar-", ".import", model.parentFile)
        try {
            val input = activity.contentResolver.openInputStream(uri)
                ?: throw DiagnosisError("import", "Could not read the selected model.")
            var total = 0L
            input.use { stream ->
                temporary.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val count = stream.read(buffer)
                        if (count < 0) break
                        total += count
                        if (total > MODEL_BYTES) throw wrongModel()
                        digest.update(buffer, 0, count)
                        output.write(buffer, 0, count)
                    }
                }
            }
            if (total != MODEL_BYTES || digest.hex() != SHA256) throw wrongModel()
            if (!temporary.renameTo(model)) throw IOException("Could not install model")
            session?.close()
            session = null
        } catch (_: IOException) {
            throw DiagnosisError("import", "Could not install the model. Check available device storage.")
        } finally {
            temporary.delete()
        }
    }

    private fun wrongModel() =
        DiagnosisError("wrong_model", "Select the verified ColCar car_defects_model.onnx file.")

    private fun MessageDigest.hex() = digest().joinToString("") { "%02x".format(it) }

    private fun loadSession(): OrtSession {
        session?.let { return it }
        if (!model.isFile || model.length() != MODEL_BYTES) {
            throw DiagnosisError("missing_model", "Import the ColCar model to analyze photos on this device.")
        }
        val digest = MessageDigest.getInstance("SHA-256")
        model.inputStream().buffered().use { stream ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = stream.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        if (digest.hex() != SHA256) throw wrongModel()

        val loaded = OrtSession.SessionOptions().use { options ->
            options.setIntraOpNumThreads(1)
            options.setInterOpNumThreads(1)
            options.setCPUArenaAllocator(false)
            options.setMemoryPatternOptimization(false)
            OrtEnvironment.getEnvironment().createSession(model.path, options)
        }
        if (!hasShape(loaded.inputInfo["images"]?.info, longArrayOf(1, 3, 640, 640)) ||
            !hasShape(loaded.outputInfo["output0"]?.info, longArrayOf(1, 42, 8400)) ||
            !hasShape(loaded.outputInfo["output1"]?.info, longArrayOf(1, 32, 160, 160))
        ) {
            loaded.close()
            throw wrongModel()
        }
        session = loaded
        return loaded
    }

    private fun hasShape(info: Any?, shape: LongArray) =
        info is TensorInfo && info.type == OnnxJavaType.FLOAT && info.shape.contentEquals(shape)

    private fun analyze(file: File): List<Map<String, Any>> {
        if (Build.VERSION.SDK_INT < 28) {
            throw DiagnosisError("android_version", "On-device diagnosis requires Android 9 or later.")
        }
        val loaded = loadSession()
        if (!file.isFile || file.length() !in 1L..5L * 1024 * 1024) throw invalidPhoto()
        val bitmap = try {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
                val width = info.size.width
                val height = info.size.height
                if (info.mimeType !in setOf("image/jpeg", "image/png", "image/webp") ||
                    info.isAnimated || width !in 32..8192 || height !in 32..8192 ||
                    width.toLong() * height > 16_000_000
                ) throw invalidPhoto()
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                decoder.setTargetColorSpace(android.graphics.ColorSpace.get(android.graphics.ColorSpace.Named.SRGB))
                val scale = min(1.0, 2048.0 / max(width, height))
                decoder.setTargetSize(round(width * scale).toInt(), round(height * scale).toInt())
            }
        } catch (_: IOException) {
            throw invalidPhoto()
        }
        val width = bitmap.width
        val height = bitmap.height
        val gain = min(SIZE.toDouble() / width, SIZE.toDouble() / height)
        val resizedWidth = max(1, round(width * gain).toInt())
        val resizedHeight = max(1, round(height * gain).toInt())
        val left = (SIZE - resizedWidth) / 2
        val top = (SIZE - resizedHeight) / 2
        val pixels = try {
            val scaled = Bitmap.createScaledBitmap(bitmap, resizedWidth, resizedHeight, true)
            try {
                IntArray(resizedWidth * resizedHeight).also {
                    scaled.getPixels(it, 0, resizedWidth, 0, 0, resizedWidth, resizedHeight)
                }
            } finally {
                if (scaled !== bitmap) scaled.recycle()
            }
        } finally {
            bitmap.recycle()
        }
        val plane = SIZE * SIZE
        val buffer = ByteBuffer.allocateDirect(3 * plane * Float.SIZE_BYTES)
            .order(ByteOrder.nativeOrder()).asFloatBuffer()
        repeat(3 * plane) { buffer.put(114f / 255f) }
        for (y in 0 until resizedHeight) for (x in 0 until resizedWidth) {
            val pixel = pixels[y * resizedWidth + x]
            val index = (y + top) * SIZE + x + left
            buffer.put(index, ((pixel ushr 16) and 255) / 255f)
            buffer.put(index + plane, ((pixel ushr 8) and 255) / 255f)
            buffer.put(index + 2 * plane, (pixel and 255) / 255f)
        }
        buffer.rewind()
        val environment = OrtEnvironment.getEnvironment()
        return OnnxTensor.createTensor(environment, buffer, longArrayOf(1, 3, 640, 640)).use { input ->
            loaded.run(mapOf("images" to input), setOf("output0")).use { output ->
                val rows = (output[0].value as Array<*>).single() as Array<*>
                val values = Array(10) { rows[it] as FloatArray }
                decode(values, width, height, gain, left, top)
            }
        }
    }

    private fun invalidPhoto() =
        DiagnosisError("photo", "Choose a valid JPEG, PNG or WebP photo of at most 5 MiB.")

    // Matches the shared Python decoder's winning class, threshold, and class-wise IoU.
    private fun decode(values: Array<FloatArray>, width: Int, height: Int, gain: Double,
                       left: Int, top: Int): List<Map<String, Any>> {
        val candidates = mutableListOf<Box>()
        for (i in 0 until CANDIDATES) {
            var best = 0
            var score = 0f
            for (label in 0..FLAT_CLASS) {
                val value = values[4 + label][i]
                require(value.isFinite() && value in 0f..1f)
                if (value > score) {
                    score = value
                    best = label
                }
            }
            val x = values[0][i]
            val y = values[1][i]
            val dx = values[2][i] / 2
            val dy = values[3][i] / 2
            require(x.isFinite() && y.isFinite() && dx.isFinite() && dy.isFinite())
            if (best == FLAT_CLASS && score >= CONFIDENCE && dx > 0 && dy > 0) {
                candidates += Box(x - dx, y - dy, x + dx, y + dy, score)
            }
        }
        val kept = mutableListOf<Box>()
        val findings = mutableListOf<Map<String, Any>>()
        for (box in candidates.sortedByDescending { it.score }) {
            if (kept.any { box.iou(it) > 0.45f }) continue
            kept += box
            val x1 = ((box.x1 - left) / (gain * width)).coerceIn(0.0, 1.0)
            val y1 = ((box.y1 - top) / (gain * height)).coerceIn(0.0, 1.0)
            val x2 = ((box.x2 - left) / (gain * width)).coerceIn(0.0, 1.0)
            val y2 = ((box.y2 - top) / (gain * height)).coerceIn(0.0, 1.0)
            if (x2 > x1 && y2 > y1) {
                findings += mapOf(
                    "confidence" to box.score.toDouble(), "box" to listOf(x1, y1, x2, y2),
                    "aspect" to width.toDouble() / height,
                )
                if (findings.size == 12) break
            }
        }
        return findings
    }

    fun close() {
        closed = true
        importReply?.success(false)
        importReply = null
        worker.execute { session?.close() }
        worker.shutdown()
    }

    private data class Box(val x1: Float, val y1: Float, val x2: Float, val y2: Float, val score: Float) {
        private val area get() = (x2 - x1) * (y2 - y1)
        fun iou(other: Box): Float {
            val overlap = max(0f, min(x2, other.x2) - max(x1, other.x1)) *
                max(0f, min(y2, other.y2) - max(y1, other.y1))
            val union = area + other.area - overlap
            return if (union > 0) overlap / union else 0f
        }
    }

    private class DiagnosisError(val code: String, message: String) : Exception(message)
}

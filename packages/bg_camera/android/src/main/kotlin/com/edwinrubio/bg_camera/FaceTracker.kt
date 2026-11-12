package com.edwinrubio.bg_camera

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.core.Delegate
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.facelandmarker.FaceLandmarker
import com.google.mediapipe.tasks.vision.facelandmarker.FaceLandmarkerResult
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.Closeable
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * MethodChannel `beauty_studio/face_landmarker`, used by beauty_engine's
 * `NativeFaceLandmarker`:
 * - `detect(image)`: encoded image bytes (PNG/JPEG), IMAGE mode, up to 5 faces.
 * - `detectRgba(image, width, height, timestampMs)`: an upright raw RGBA
 *   camera frame, VIDEO mode (tracks between frames), up to 3 faces.
 *
 * Both reply with JSON `{width, height, faces: [{points, blendshapes, matrix}]}`:
 * points in pixels, blendshape scores by name, and the facial transformation
 * as a row-major 4x4. The landmarkers are created lazily and only touched on
 * this tracker's own thread.
 */
class FaceTracker(
    private val context: Context,
    messenger: BinaryMessenger,
) : Closeable {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var imageLandmarker: FaceLandmarker? = null

    /**
     * One VIDEO landmarker per caller stream: VIDEO mode requires strictly
     * increasing timestamps, and the live overlay and the segment retoucher
     * run with unrelated clocks.
     */
    private val videoLandmarkers = mutableMapOf<String, FaceLandmarker>()

    init {
        channel.setMethodCallHandler(::onMethodCall)
    }

    private fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val bytes =
            call.argument<ByteArray>("image")
                ?: return result.error("args", "missing image", null)
        val job: () -> String =
            when (call.method) {
                "detect" -> fun() = detect(bytes)
                "detectRgba" -> {
                    val width = call.argument<Int>("width")
                    val height = call.argument<Int>("height")
                    val timestampMs = call.argument<Number>("timestampMs")?.toLong()
                    val stream = call.argument<String>("stream") ?: ""
                    if (width == null || height == null || timestampMs == null) {
                        return result.error("args", "missing width, height or timestampMs", null)
                    }
                    fun() = detectRgba(bytes, width, height, timestampMs, stream)
                }
                else -> return result.notImplemented()
            }
        executor.execute {
            try {
                val json = job()
                mainHandler.post { result.success(json) }
            } catch (e: Exception) {
                mainHandler.post { result.error("detect", e.message, null) }
            }
        }
    }

    private fun imageLandmarker(): FaceLandmarker =
        imageLandmarker ?: create(RunningMode.IMAGE, faces = 5).also { imageLandmarker = it }

    /** VIDEO mode tracks between frames (faster and steadier than detecting every frame). */
    private fun videoLandmarker(stream: String): FaceLandmarker =
        videoLandmarkers.getOrPut(stream) { create(RunningMode.VIDEO, faces = 3) }

    private fun create(
        mode: RunningMode,
        faces: Int,
    ): FaceLandmarker =
        FaceLandmarker.createFromOptions(
            context,
            FaceLandmarker.FaceLandmarkerOptions
                .builder()
                .setBaseOptions(
                    BaseOptions
                        .builder()
                        .setModelAssetPath(MODEL_ASSET)
                        // The GPU path fails on some devices (see HandTracker).
                        .setDelegate(Delegate.CPU)
                        .build(),
                ).setRunningMode(mode)
                .setNumFaces(faces)
                .setOutputFaceBlendshapes(true)
                .setOutputFacialTransformationMatrixes(true)
                .build(),
        )

    private fun detect(bytes: ByteArray): String {
        val bitmap =
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                ?: throw IllegalArgumentException("cannot decode image")
        try {
            val result = imageLandmarker().detect(BitmapImageBuilder(bitmap).build())
            return toJson(result, bitmap.width, bitmap.height)
        } finally {
            bitmap.recycle()
        }
    }

    /** Upright RGBA camera frame (already rotated and mirrored on the Dart side). */
    private fun detectRgba(
        rgba: ByteArray,
        width: Int,
        height: Int,
        timestampMs: Long,
        stream: String,
    ): String {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            // ARGB_8888 is laid out in memory as RGBA bytes.
            bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))
            val result = videoLandmarker(stream).detectForVideo(BitmapImageBuilder(bitmap).build(), timestampMs)
            return toJson(result, width, height)
        } finally {
            bitmap.recycle()
        }
    }

    override fun close() {
        channel.setMethodCallHandler(null)
        executor.execute {
            imageLandmarker?.close()
            imageLandmarker = null
            videoLandmarkers.values.forEach { it.close() }
            videoLandmarkers.clear()
        }
        executor.shutdown()
    }

    companion object {
        const val CHANNEL = "beauty_studio/face_landmarker"
        const val MODEL_ASSET = "face_landmarker.task"

        /** Same schema as beauty_engine's fixtures: pixels, blendshapes, row-major 4x4. */
        private fun toJson(
            result: FaceLandmarkerResult,
            width: Int,
            height: Int,
        ): String {
            val w = width.toDouble()
            val h = height.toDouble()
            val faces = JSONArray()
            result.faceLandmarks().forEachIndexed { i, landmarks ->
                val points = JSONArray()
                landmarks.forEach { points.put(JSONArray().put(it.x() * w).put(it.y() * h)) }
                val face = JSONObject().put("points", points)
                result.faceBlendshapes().ifPresent { all ->
                    if (i < all.size) {
                        val shapes = JSONObject()
                        all[i].forEach { shapes.put(it.categoryName(), it.score().toDouble()) }
                        face.put("blendshapes", shapes)
                    }
                }
                result.facialTransformationMatrixes().ifPresent { all ->
                    if (i < all.size) {
                        val m = all[i] // column-major
                        val rowMajor = JSONArray()
                        for (r in 0 until 4) for (c in 0 until 4) rowMajor.put(m[c * 4 + r].toDouble())
                        face.put("matrix", rowMajor)
                    }
                }
                faces.put(face)
            }
            return JSONObject().put("width", width).put("height", height).put("faces", faces).toString()
        }
    }
}

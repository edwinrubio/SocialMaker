package com.edwinrubio.bg_camera

import android.content.Context
import android.graphics.Bitmap
import android.util.Log
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.core.Delegate
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.facelandmarker.FaceLandmarker
import java.io.Closeable
import kotlin.math.atan2
import kotlin.math.sqrt

/**
 * MediaPipe face landmarks for the live pipeline: one FaceLandmarker in
 * VIDEO mode, largest face only, detecting on every call (like the iOS
 * LiveFaceTracker): reusing a previous result would leave the makeup behind a
 * moving face. Not thread-safe: use from one thread only (CameraPipeline's
 * face thread).
 */
class LiveFaceTracker(
    private val context: Context,
) : Closeable {
    private var landmarker: FaceLandmarker? = null
    private var failed = false

    // The delegate the current landmarker was built with, and whether it has
    // run one detection yet (a GPU graph can build and still fail on first use).
    private var delegate = Delegate.CPU

    /** The delegate in use ("GPU" or "CPU"), for the timing log. */
    val delegateName: String get() = delegate.name
    private var detected = false
    private var lastTimestampMs = -1L

    /**
     * Normalized (0..1, y down) x,y pairs of the last detection's 478
     * landmarks over the frame handed to [track], or null without a face.
     */
    var points: FloatArray? = null
        private set

    /** Head yaw in degrees (+ = face pointing to image-right); the reshape warp fades with it. */
    var yaw: Float = 0f
        private set

    /**
     * Detects the landmarks of [frame] (upright) and returns them, or null
     * without a face (or a landmarker). [timestampMs] is the frame's capture
     * time; VIDEO mode needs strictly increasing timestamps, so one that does
     * not advance (camera switch, clock quirks) is nudged past the last.
     */
    fun track(
        frame: Bitmap,
        timestampMs: Long,
    ): FloatArray? {
        val landmarker = makeLandmarker() ?: return null
        val timestamp = if (timestampMs > lastTimestampMs) timestampMs else lastTimestampMs + 1
        lastTimestampMs = timestamp
        try {
            val result =
                try {
                    landmarker.detectForVideo(BitmapImageBuilder(frame).build(), timestamp)
                } catch (e: Exception) {
                    if (delegate != Delegate.GPU || detected) throw e
                    // The GPU graph built but cannot run here: fall back to the
                    // CPU for this and every later camera session.
                    Log.w(TAG, "Live face landmarker GPU detection failed, falling back to CPU", e)
                    gpuFailed = true
                    close()
                    val cpu = makeLandmarker() ?: throw e
                    cpu.detectForVideo(BitmapImageBuilder(frame).build(), timestamp)
                }
            detected = true
            val face = result.faceLandmarks().firstOrNull()
            points =
                face?.let { landmarks ->
                    val out = points?.takeIf { it.size == landmarks.size * 2 } ?: FloatArray(landmarks.size * 2)
                    landmarks.forEachIndexed { i, p ->
                        out[i * 2] = p.x()
                        out[i * 2 + 1] = p.y()
                    }
                    out
                }
            // Yaw in degrees from the transformation's forward axis (third
            // rotation column), like beauty_engine's headYaw. The MediaPipe
            // matrix is column-major.
            val matrix = result.facialTransformationMatrixes().orElse(null)?.firstOrNull()
            yaw =
                if (matrix != null) {
                    var fx = matrix[8]
                    val fy = matrix[9]
                    var fz = matrix[10]
                    val norm = sqrt(fx * fx + fy * fy + fz * fz)
                    if (norm > 0) {
                        fx /= norm
                        fz /= norm
                        if (fz < 0) {
                            fx = -fx
                            fz = -fz
                        }
                        (atan2(fx, fz) * 180f / Math.PI).toFloat()
                    } else {
                        0f
                    }
                } else {
                    0f
                }
        } catch (e: Exception) {
            points = null
            yaw = 0f
        }
        return points
    }

    /**
     * The landmarker, built on first use: on the GPU unless it already failed
     * in this process, else (or when the GPU build throws) on the CPU. A CPU
     * failure leaves the tracker unavailable.
     */
    private fun makeLandmarker(): FaceLandmarker? {
        landmarker?.let { return it }
        if (failed) return null
        if (!gpuFailed) {
            try {
                return build(Delegate.GPU)
            } catch (e: Exception) {
                Log.w(TAG, "Live face landmarker GPU delegate unavailable, falling back to CPU", e)
                gpuFailed = true
            }
        }
        return try {
            build(Delegate.CPU)
        } catch (e: Exception) {
            Log.e(TAG, "Live face landmarker unavailable", e)
            failed = true
            null
        }
    }

    private fun build(delegate: Delegate): FaceLandmarker =
        FaceLandmarker
            .createFromOptions(
                context,
                FaceLandmarker.FaceLandmarkerOptions
                    .builder()
                    .setBaseOptions(
                        BaseOptions
                            .builder()
                            .setModelAssetPath(FaceTracker.MODEL_ASSET)
                            .setDelegate(delegate)
                            .build(),
                    ).setRunningMode(RunningMode.VIDEO)
                    .setNumFaces(1)
                    .setOutputFaceBlendshapes(false)
                    // The matrix gives the head yaw, which fades the reshape warp.
                    .setOutputFacialTransformationMatrixes(true)
                    .build(),
            ).also {
                landmarker = it
                this.delegate = delegate
                detected = false
                Log.i(TAG, "Live face landmarker using the $delegate delegate")
            }

    override fun close() {
        landmarker?.close()
        landmarker = null
    }

    private companion object {
        const val TAG = "bg_camera"

        /**
         * Set once the GPU delegate failed to build or run in this process, so
         * a camera reopen goes straight to the CPU instead of retrying it.
         */
        @Volatile var gpuFailed = false
    }
}

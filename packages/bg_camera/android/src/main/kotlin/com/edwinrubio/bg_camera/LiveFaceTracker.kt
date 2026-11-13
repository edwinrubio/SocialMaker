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
            val result = landmarker.detectForVideo(BitmapImageBuilder(frame).build(), timestamp)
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

    private fun makeLandmarker(): FaceLandmarker? {
        landmarker?.let { return it }
        if (failed) return null
        return try {
            FaceLandmarker
                .createFromOptions(
                    context,
                    FaceLandmarker.FaceLandmarkerOptions
                        .builder()
                        .setBaseOptions(
                            BaseOptions
                                .builder()
                                .setModelAssetPath(FaceTracker.MODEL_ASSET)
                                // The GPU path fails on some devices (see HandTracker).
                                .setDelegate(Delegate.CPU)
                                .build(),
                        ).setRunningMode(RunningMode.VIDEO)
                        .setNumFaces(1)
                        .setOutputFaceBlendshapes(false)
                        // The matrix gives the head yaw, which fades the reshape warp.
                        .setOutputFacialTransformationMatrixes(true)
                        .build(),
                ).also { landmarker = it }
        } catch (e: Exception) {
            Log.e("bg_camera", "Live face landmarker unavailable", e)
            failed = true
            null
        }
    }

    override fun close() {
        landmarker?.close()
        landmarker = null
    }
}

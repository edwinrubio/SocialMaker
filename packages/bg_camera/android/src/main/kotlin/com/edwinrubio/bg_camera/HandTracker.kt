package com.edwinrubio.bg_camera

import android.content.Context
import android.graphics.Bitmap
import android.os.SystemClock
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.core.Delegate
import com.google.mediapipe.tasks.vision.core.ImageProcessingOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.handlandmarker.HandLandmarker
import java.io.Closeable

/**
 * Finds one hand with MediaPipe's hand landmarker on the CPU (the GPU path
 * fails on some devices, like the segmenter's did).
 *
 * Not thread-safe: use from one thread only (CameraPipeline's hand thread).
 */
class HandTracker(
    context: Context,
) : Closeable {
    private val landmarker =
        HandLandmarker.createFromOptions(
            context,
            HandLandmarker.HandLandmarkerOptions
                .builder()
                .setBaseOptions(
                    BaseOptions
                        .builder()
                        .setModelAssetPath(MODEL_ASSET)
                        .setDelegate(Delegate.CPU)
                        .build(),
                ).setRunningMode(RunningMode.VIDEO)
                .setNumHands(1)
                .build(),
        )

    /**
     * The 21 joints of the hand in [frame] (sensor orientation, turned upright
     * by [rotationDegrees]) as x, y pairs in fractions of the upright frame
     * with y down, MediaPipe order; null when there is no hand.
     */
    fun detect(
        frame: Bitmap,
        rotationDegrees: Int,
    ): List<Double>? {
        val result =
            landmarker.detectForVideo(
                BitmapImageBuilder(frame).build(),
                ImageProcessingOptions.builder().setRotationDegrees(rotationDegrees).build(),
                SystemClock.uptimeMillis(),
            )
        val hand = result.landmarks().firstOrNull()?.takeIf { it.size == 21 } ?: return null
        return hand.flatMap { listOf(it.x().toDouble(), it.y().toDouble()) }
    }

    override fun close() = landmarker.close()

    companion object {
        const val MODEL_ASSET = "hand_landmarker.task"
    }
}

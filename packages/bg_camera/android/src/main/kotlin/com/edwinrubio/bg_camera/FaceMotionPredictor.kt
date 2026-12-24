package com.edwinrubio.bg_camera

import kotlin.math.sqrt

/**
 * Moves the face landmarks ahead along the head's motion, to where the face
 * will be while they are on screen.
 *
 * A detection takes about one camera frame, and its result stays on screen
 * until the next one lands, so the landmarks the renderer draws with are some
 * 60 ms old on average: behind a moving head the makeup trails by that much.
 * The predictor measures the face's velocity (the centroid of all landmarks,
 * which averages their noise away) between detections and shifts every point
 * by velocity × lead, the lead being the detection's own delay plus half the
 * time until the next result.
 *
 * A slow face is left alone ([SLOW_PX_S]..[FAST_PX_S] ramps the shift in, in
 * pixels per second of the 512-px mask space), so a still face shows no
 * jitter from it.
 *
 * Not thread-safe: CameraPipeline's face thread only.
 */
class FaceMotionPredictor {
    private var lastX = 0f
    private var lastY = 0f
    private var lastMs = 0L
    private var velocityX = 0f
    private var velocityY = 0f
    private var shownX = 0f
    private var shownY = 0f
    private var primed = false

    // How far the drawn face was from the real one when each result landed,
    // without and with the prediction (mask-space px, moving faces only).
    private var samples = 0
    private var rawError = 0.0
    private var predictedError = 0.0

    /** Forgets the motion: the next landmarks pass through unshifted. */
    fun reset() {
        primed = false
        velocityX = 0f
        velocityY = 0f
    }

    /**
     * Shifts [points] (normalized x,y pairs, changed in place) ahead of the
     * motion and returns them. [capturedMs] is when their frame arrived and
     * [nowMs] the current time, on the same clock; [scales] maps normalized
     * x and y to mask-space pixels. A gap longer than [maxGapMs] restarts it.
     */
    fun predict(
        points: FloatArray,
        capturedMs: Long,
        nowMs: Long,
        scales: FloatArray,
        maxGapMs: Long,
    ): FloatArray {
        val count = points.size / 2
        if (count == 0) return points
        var x = 0f
        var y = 0f
        for (i in 0 until count) {
            x += points[i * 2]
            y += points[i * 2 + 1]
        }
        x /= count
        y /= count
        val elapsedMs = capturedMs - lastMs
        if (!primed || elapsedMs <= 0 || elapsedMs > maxGapMs) {
            primed = true
            velocityX = 0f
            velocityY = 0f
            lastX = x
            lastY = y
            lastMs = capturedMs
            shownX = x
            shownY = y
            return points
        }
        val seconds = elapsedMs / 1000f
        val moved = length((x - lastX) * scales[0], (y - lastY) * scales[1])
        if (moved / seconds >= SLOW_PX_S) {
            val predicted = length((x - shownX) * scales[0], (y - shownY) * scales[1])
            synchronized(this) {
                samples++
                rawError += moved
                predictedError += predicted
            }
        }
        velocityX += VELOCITY_ALPHA * ((x - lastX) / seconds - velocityX)
        velocityY += VELOCITY_ALPHA * ((y - lastY) / seconds - velocityY)
        lastX = x
        lastY = y
        lastMs = capturedMs

        val speed = length(velocityX * scales[0], velocityY * scales[1])
        val weight = ((speed - SLOW_PX_S) / (FAST_PX_S - SLOW_PX_S)).coerceIn(0f, 1f)
        val leadSeconds =
            ((nowMs - capturedMs).coerceAtLeast(0L) + elapsedMs / 2f).coerceAtMost(MAX_LEAD_MS) / 1000f
        val shiftX = velocityX * leadSeconds * weight
        val shiftY = velocityY * leadSeconds * weight
        shownX = x + shiftX
        shownY = y + shiftY
        if (weight > 0f) {
            for (i in 0 until count) {
                points[i * 2] += shiftX
                points[i * 2 + 1] += shiftY
            }
        }
        return points
    }

    /**
     * "raw A px, predicted B px (n N)" averaged over the moving samples, then
     * resets. Safe from any thread.
     */
    @Synchronized
    fun drainStats(): String {
        val text =
            if (samples == 0) {
                "still"
            } else {
                String.format(
                    java.util.Locale.US,
                    "raw %.1f px, predicted %.1f px (n %d)",
                    rawError / samples,
                    predictedError / samples,
                    samples,
                )
            }
        samples = 0
        rawError = 0.0
        predictedError = 0.0
        return text
    }

    private fun length(
        x: Float,
        y: Float,
    ) = sqrt(x * x + y * y)

    private companion object {
        // Below SLOW the face counts as still; from FAST on the shift is full.
        const val SLOW_PX_S = 30f
        const val FAST_PX_S = 90f

        // Mostly the newest measurement: the centroid is already low-noise.
        const val VELOCITY_ALPHA = 0.7f

        // Never look further ahead than this, however late a result lands.
        const val MAX_LEAD_MS = 100f
    }
}

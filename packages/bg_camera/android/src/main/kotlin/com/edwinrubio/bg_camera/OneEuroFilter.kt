package com.edwinrubio.bg_camera

import kotlin.math.PI
import kotlin.math.abs

/**
 * One Euro filter (Casiez et al., 2012) over a vector of independent
 * components, here the face landmarks' normalized x,y (and z, if present)
 * coordinates: a low-pass whose cutoff rises with the speed of the signal,
 * so a still face loses its frame-to-frame jitter while a moving one is
 * barely delayed.
 *
 * The speed that drives the cutoff is measured in pixels per second of the
 * 512-px mask space ([scales] maps each normalized component there), so the
 * tuning does not depend on the camera resolution. [beta] is high on purpose:
 * at 100 px/s the cutoff is already ~31 Hz (practically no smoothing, no
 * visible lag behind fast head motion), while a still face falls back to
 * [minCutoff] and its sub-pixel jitter is removed.
 *
 * Not thread-safe: CameraPipeline's face thread only.
 */
class OneEuroFilter(
    private val minCutoff: Double = 1.0,
    private val beta: Double = 0.3,
    private val dCutoff: Double = 1.0,
) {
    private var value: FloatArray? = null
    private var derivative: FloatArray? = null
    private var lastSeconds = 0.0

    /** Forgets the history: the next sample passes through unfiltered. */
    fun reset() {
        value = null
        derivative = null
    }

    /**
     * Filters [sample] taken at [seconds] and returns the filtered copy
     * ([sample] is left untouched). Component i is scaled by
     * `scales[i % scales.size]` to pixels for the speed estimate. A gap
     * longer than [maxGapSeconds] (the face was lost) or a change of size
     * restarts the filter.
     */
    fun filter(
        sample: FloatArray,
        seconds: Double,
        scales: FloatArray,
        maxGapSeconds: Double,
    ): FloatArray {
        val previous = value
        val previousDerivative = derivative
        if (previous == null || previousDerivative == null || previous.size != sample.size ||
            seconds - lastSeconds > maxGapSeconds
        ) {
            value = sample.copyOf()
            derivative = FloatArray(sample.size)
            lastSeconds = seconds
            return sample.copyOf()
        }
        // Timestamps that do not advance (clock quirks) count as one frame.
        val dt = (seconds - lastSeconds).takeIf { it > 0.0 } ?: DEFAULT_DT
        lastSeconds = seconds
        val derivativeAlpha = alpha(dCutoff, dt)
        for (i in sample.indices) {
            val scale = scales[i % scales.size]
            val rawSpeed = (sample[i] - previous[i]) * scale / dt
            val speed = previousDerivative[i] + derivativeAlpha * (rawSpeed - previousDerivative[i])
            previousDerivative[i] = speed.toFloat()
            val cutoff = minCutoff + beta * abs(speed)
            previous[i] = (previous[i] + alpha(cutoff, dt) * (sample[i] - previous[i])).toFloat()
        }
        return previous.copyOf()
    }

    private fun alpha(
        cutoff: Double,
        dt: Double,
    ): Double {
        val tau = 1.0 / (2.0 * PI * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    private companion object {
        const val DEFAULT_DT = 1.0 / 30.0
    }
}

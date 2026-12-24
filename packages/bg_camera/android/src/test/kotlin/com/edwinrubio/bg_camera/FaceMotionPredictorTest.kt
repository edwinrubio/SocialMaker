package com.edwinrubio.bg_camera

import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class FaceMotionPredictorTest {
    private val scales = floatArrayOf(288f, 512f)

    private fun face(
        x: Float,
        y: Float = 0.5f,
    ) = floatArrayOf(x - 0.05f, y - 0.05f, x + 0.05f, y - 0.05f, x, y + 0.1f)

    private fun centerX(points: FloatArray) = (points[0] + points[2] + points[4]) / 3f

    @Test
    fun stillFacePassesThroughUnchanged() {
        val predictor = FaceMotionPredictor()
        for (i in 0..5) {
            val out = predictor.predict(face(0.5f), i * 60L, i * 60L + 35, scales, 600)
            assertEquals(0.5f, centerX(out), 1e-6f)
        }
    }

    @Test
    fun movingFaceIsShiftedAheadByTheLead() {
        val predictor = FaceMotionPredictor()
        // 0.5 of the width per second, a detection every 60 ms landing 35 ms late.
        var out = FloatArray(0)
        for (i in 0..10) {
            out = predictor.predict(face(0.2f + 0.03f * i), i * 60L, i * 60L + 35, scales, 600)
        }
        // Lead = 35 ms delay + half the 60 ms interval = 65 ms.
        val expected = 0.2f + 0.03f * 10 + 0.5f * 0.065f
        assertTrue(abs(centerX(out) - expected) < 0.002f, "got ${centerX(out)}, expected $expected")
        // The face keeps its shape: every point moved by the same amount.
        assertEquals(0.1f, out[2] - out[0], 1e-5f)
    }

    @Test
    fun longGapRestartsWithoutAShift() {
        val predictor = FaceMotionPredictor()
        for (i in 0..5) predictor.predict(face(0.2f + 0.03f * i), i * 60L, i * 60L + 35, scales, 600)
        val out = predictor.predict(face(0.8f), 5000, 5035, scales, 600)
        assertEquals(0.8f, centerX(out), 1e-6f)
    }

    @Test
    fun statsReportTheLagWithAndWithoutPrediction() {
        val predictor = FaceMotionPredictor()
        for (i in 0..10) predictor.predict(face(0.2f + 0.03f * i), i * 60L, i * 60L + 35, scales, 600)
        val stats = predictor.drainStats()
        assertTrue(stats.startsWith("raw 8.6 px"), stats)
        assertEquals("still", predictor.drainStats())
    }
}

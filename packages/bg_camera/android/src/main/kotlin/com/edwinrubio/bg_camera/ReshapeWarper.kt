package com.edwinrubio.bg_camera

import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * The beauty_engine reshape sliders (family C) resolved on the CPU: each
 * slider is a chain of liquify ops (stretch / enlarge / narrow) in a
 * face-local frame, resolved to pixels from the live landmarks. The GPU
 * evaluates them per pixel (inverse mapping) from an ops texture; see
 * EngineEffects' WARP shader.
 *
 * Geometry is a 1:1 port of the iOS ReshapeWarper (itself a port of
 * beauty_engine's warp_ops.dart + features.dart). All math runs in y-DOWN
 * pixel coordinates, like the landmarks. GL thread only.
 */
class ReshapeWarper {
    /** The resolved plan for one frame: ops packed for the ops texture. */
    class Plan(
        /** Row a (type, w, r, chainValue) then row b (sx, sy, ex, ey), MAX_OPS RGBA texels each. */
        val data: FloatArray,
        val count: Int,
        /** Face patch (minX, minY, maxX, maxY) in pixels, y-down. */
        val area: FloatArray,
    )

    private enum class OpType { STRETCH, ENLARGE, NARROW }

    private class WarpOp(
        val type: OpType,
        val anchor: IntArray,
        val offsetX: Float = 0f,
        val offsetY: Float = 0f,
        val dX: Float = 0f,
        val dY: Float = 0f,
        val r: Float,
        val w: Float,
    ) {
        /** Mirrored to the other side of the face (x -> -x), anchored elsewhere. */
        fun mirror(otherAnchor: IntArray) =
            WarpOp(type, otherAnchor, -offsetX, offsetY, -dX, dY, r, w)
    }

    private class Feature(
        val key: String,
        val pos: List<WarpOp>,
        val neg: List<WarpOp> = emptyList(),
    )

    private class ResolvedOp(
        val type: OpType,
        val sX: Float,
        val sY: Float,
        val eX: Float,
        val eY: Float,
        val r: Float,
        val w: Float,
    ) {
        fun applyX(x: Float, y: Float): Float = apply(x, y, true)

        fun applyY(x: Float, y: Float): Float = apply(x, y, false)

        private fun apply(
            x: Float,
            y: Float,
            wantX: Boolean,
        ): Float {
            when (type) {
                OpType.STRETCH -> {
                    val f = (1f - hypot(x - sX, y - sY) / r).coerceIn(0f, 1f)
                    return if (wantX) x - (eX - sX) * f * w else y - (eY - sY) * f * w
                }
                OpType.ENLARGE -> {
                    val f = (1f - hypot(x - eX, y - eY) / (1.2f * r)).coerceIn(0f, 1f)
                    val k = 1f - w * f
                    return if (wantX) eX + (x - eX) * k else eY + (y - eY) * k
                }
                OpType.NARROW -> {
                    val d = hypot(x - eX, y - eY)
                    val k = (1f - w * (1f - (d / r) * (d / r))).coerceIn(1e-4f, 1f)
                    return if (wantX) eX + (x - eX) / k else eY + (y - eY) / k
                }
            }
        }
    }

    /**
     * A face's local frame in pixels (y-down): x towards the face's left
     * eye, y towards the forehead, unit = interocular distance.
     */
    private class FaceFrame(
        /** x,y pixel pairs, y-down. */
        val points: FloatArray,
    ) {
        val scale: Float
        val exX: Float
        val exY: Float
        val eyX: Float
        val eyY: Float
        val centerX: Float
        val centerY: Float
        val ok: Boolean

        init {
            val rightX = points[468 * 2]
            val rightY = points[468 * 2 + 1]
            val leftX = points[473 * 2]
            val leftY = points[473 * 2 + 1]
            scale = hypot(leftX - rightX, leftY - rightY)
            ok = points.size >= 478 * 2 && scale > 1f
            val d = if (scale > 0f) scale else 1f
            exX = (leftX - rightX) / d
            exY = (leftY - rightY) / d
            // Perpendicular pointing up (image y grows downwards).
            eyX = exY
            eyY = -exX
            centerX = points[168 * 2]
            centerY = points[168 * 2 + 1]
        }

        fun anchorX(idx: IntArray): Float {
            var x = 0f
            for (i in idx) x += points[i * 2]
            return x / idx.size
        }

        fun anchorY(idx: IntArray): Float {
            var y = 0f
            for (i in idx) y += points[i * 2 + 1]
            return y / idx.size
        }

        fun toImageX(
            lx: Float,
            ly: Float,
        ) = (exX * lx + eyX * ly) * scale

        fun toImageY(
            lx: Float,
            ly: Float,
        ) = (exY * lx + eyY * ly) * scale

        /** Yaw rebalance: far-side ops attenuated, near side slightly boosted. */
        fun sideWeight(
            px: Float,
            py: Float,
            yaw: Float,
        ): Float {
            val x = ((px - centerX) * exX + (py - centerY) * exY) / scale
            if (abs(x) < 0.15f || yaw == 0f) return 1f
            val t = (abs(yaw) / 30f).coerceIn(0f, 1f)
            val farSide = (x < 0f) == (yaw < 0f)
            return if (farSide) 1f - 0.5f * t else 1f + 0.15f * t
        }

        fun resolve(
            op: WarpOp,
            yaw: Float,
        ): ResolvedOp {
            val baseX = anchorX(op.anchor)
            val baseY = anchorY(op.anchor)
            val aX = baseX + toImageX(op.offsetX, op.offsetY)
            val aY = baseY + toImageY(op.offsetX, op.offsetY)
            val moveX = toImageX(op.dX, op.dY)
            val moveY = toImageY(op.dX, op.dY)
            return ResolvedOp(
                op.type, aX, aY, aX + moveX, aY + moveY,
                op.r * scale, op.w * sideWeight(aX, aY, yaw),
            )
        }
    }

    // Fold-guard cache: (params signature, frames since computed, scale).
    private var guardSignature = ""
    private var guardAge = 0
    private var guardScale = 1f

    private val pixelPoints = FloatArray(478 * 2)

    /**
     * Resolves the active reshape sliders for a frame. [points] are
     * normalized (0..1, y down); [width] x [height] is the frame in pixels.
     * Returns null when nothing is active, the face is unusable or the head
     * is turned too far.
     */
    fun plan(
        params: Map<String, Float>,
        points: FloatArray,
        width: Int,
        height: Int,
        yaw: Float,
    ): Plan? {
        if (points.size < 478 * 2) return null
        if (!active(params)) return null
        val fade = (1f - (abs(yaw) - 20f) / 25f).coerceIn(0f, 1f)
        if (fade <= 0f) return null
        for (i in 0 until 478) {
            pixelPoints[i * 2] = points[i * 2] * width
            pixelPoints[i * 2 + 1] = points[i * 2 + 1] * height
        }
        val frame = FaceFrame(pixelPoints)
        if (!frame.ok) return null

        var chains = mutableListOf<Pair<Float, List<ResolvedOp>>>()
        for (feature in FEATURES) {
            val raw = (params[feature.key] ?: 0f).coerceIn(-1f, 1f)
            val value = raw * fade * GAIN
            if (abs(value) <= 1e-3f) continue
            val ops = if (value > 0f) feature.pos else feature.neg.ifEmpty { feature.pos }
            // Without dedicated negative ops, a negative value reverses the field.
            val signed = if (value < 0f && feature.neg.isEmpty()) value else abs(value)
            chains.add(signed to ops.map { frame.resolve(it, yaw) })
        }
        if (chains.isEmpty()) return null

        val scale = foldGuard(chains, frame, params)
        if (scale < 1f) {
            chains = chains.map { (value, ops) -> value * scale to ops }.toMutableList()
        }

        val total = chains.sumOf { it.second.size }
        if (total > MAX_OPS) return null

        // Face patch: displacement fades to zero towards its border.
        var minX = Float.MAX_VALUE
        var minY = Float.MAX_VALUE
        var maxX = -Float.MAX_VALUE
        var maxY = -Float.MAX_VALUE
        for (i in 0 until 478) {
            minX = min(minX, pixelPoints[i * 2])
            minY = min(minY, pixelPoints[i * 2 + 1])
            maxX = max(maxX, pixelPoints[i * 2])
            maxY = max(maxY, pixelPoints[i * 2 + 1])
        }
        val pad = max(maxX - minX, maxY - minY) * 0.6f
        val area =
            floatArrayOf(
                max(0f, minX - pad), max(0f, minY - pad),
                min(width.toFloat(), maxX + pad), min(height.toFloat(), maxY + pad),
            )

        val data = FloatArray(MAX_OPS * 4 * 2)
        var i = 0
        for ((value, ops) in chains) {
            ops.forEachIndexed { k, op ->
                data[i * 4] = op.type.ordinal.toFloat()
                data[i * 4 + 1] = op.w
                data[i * 4 + 2] = op.r
                data[i * 4 + 3] = if (k == 0) value else 0f
                val b = MAX_OPS * 4 + i * 4
                data[b] = op.sX
                data[b + 1] = op.sY
                data[b + 2] = op.eX
                data[b + 3] = op.eY
                i++
            }
        }
        return Plan(data, i, area)
    }

    /**
     * Largest global scale (<= 1) that keeps the combined field fold-free,
     * recomputed when the sliders change and every few frames otherwise.
     */
    private fun foldGuard(
        chains: List<Pair<Float, List<ResolvedOp>>>,
        frame: FaceFrame,
        params: Map<String, Float>,
    ): Float {
        val signature =
            FEATURES.mapNotNull { feature ->
                val v = params[feature.key] ?: 0f
                if (abs(v) > 1e-3f) "${feature.key}=$v" else null
            }.joinToString(",")
        if (signature == guardSignature && guardAge < GUARD_REFRESH_FRAMES) {
            guardAge++
            return guardScale
        }
        guardSignature = signature
        guardAge = 0
        guardScale = foldGuardScale(chains, frame)
        return guardScale
    }

    companion object {
        private const val GUARD_REFRESH_FRAMES = 15

        /**
         * Displacement at slider = 1 relative to the feature table's (the
         * table alone was too timid at full strength); the fold guard still
         * caps combinations that would tear the image.
         */
        private const val GAIN = 1.4f
        private const val MIN_JACOBIAN = 0.3f
        private const val GUARD_STEPS = 24

        private fun foldGuardScale(
            chains: List<Pair<Float, List<ResolvedOp>>>,
            frame: FaceFrame,
        ): Float {
            if (chains.size < 2) return 1f
            var minX = Float.MAX_VALUE
            var minY = Float.MAX_VALUE
            var maxX = -Float.MAX_VALUE
            var maxY = -Float.MAX_VALUE
            for (i in 0 until frame.points.size / 2) {
                minX = min(minX, frame.points[i * 2])
                minY = min(minY, frame.points[i * 2 + 1])
                maxX = max(maxX, frame.points[i * 2])
                maxY = max(maxY, frame.points[i * 2 + 1])
            }
            val inflate = (maxX - minX) * 0.3f
            val left = minX - inflate
            val top = minY - inflate
            val hx = (maxX - minX + 2 * inflate) / GUARD_STEPS
            val hy = (maxY - minY + 2 * inflate) / GUARD_STEPS

            // field() returns (dx, dy) through the out array to avoid allocation.
            val out = FloatArray(2)

            fun field(
                x: Float,
                y: Float,
                scale: Float,
            ) {
                var dx = 0f
                var dy = 0f
                for ((value, ops) in chains) {
                    var yx = x
                    var yy = y
                    for (op in ops) {
                        val nx = op.applyX(yx, yy)
                        val ny = op.applyY(yx, yy)
                        yx = nx
                        yy = ny
                    }
                    dx += (yx - x) * value * scale
                    dy += (yy - y) * value * scale
                }
                out[0] = dx
                out[1] = dy
            }

            fun worst(scale: Float): Float {
                var minJ = Float.MAX_VALUE
                for (j in 0..GUARD_STEPS) {
                    for (i in 0..GUARD_STEPS) {
                        val x = left + i * hx
                        val y = top + j * hy
                        field(x, y, scale)
                        val dX = out[0]
                        val dY = out[1]
                        field(x + hx * 0.5f, y, scale)
                        val axX = (out[0] - dX) / (hx * 0.5f)
                        val axY = (out[1] - dY) / (hx * 0.5f)
                        field(x, y + hy * 0.5f, scale)
                        val ayX = (out[0] - dX) / (hy * 0.5f)
                        val ayY = (out[1] - dY) / (hy * 0.5f)
                        minJ = min(minJ, (1 + axX) * (1 + ayY) - axY * ayX)
                    }
                }
                return minJ
            }

            if (worst(1f) >= MIN_JACOBIAN) return 1f
            var lo = 0f
            var hi = 1f
            repeat(6) {
                val mid = (lo + hi) / 2
                if (worst(mid) >= MIN_JACOBIAN) lo = mid else hi = mid
            }
            return lo
        }

        const val MAX_OPS = 96

        /** Image-left contour (subject's right), top to bottom, and its mirror. */
        private val CONTOUR_L = intArrayOf(234, 93, 132, 58, 172, 136, 150, 149, 176, 148)
        private val CONTOUR_R = intArrayOf(454, 323, 361, 288, 397, 365, 379, 378, 400, 377)

        private fun st(
            a: IntArray,
            dx: Float,
            dy: Float,
            r: Float,
            w: Float,
        ) = WarpOp(OpType.STRETCH, a, dX = dx, dY = dy, r = r, w = w)

        private fun sym(pairs: List<Triple<Int, Int, (IntArray) -> WarpOp>>) =
            pairs.flatMap { (left, right, make) ->
                listOf(make(intArrayOf(left)), make(intArrayOf(left)).mirror(intArrayOf(right)))
            }

        private fun sym(
            left: Int,
            right: Int,
            make: (IntArray) -> WarpOp,
        ) = sym(listOf(Triple(left, right, make)))

        private fun contour(
            which: IntArray,
            dx: Float,
            dy: Float,
            r: Float,
            w: Float,
        ) = sym(which.map { i -> Triple(CONTOUR_L[i], CONTOUR_R[i], { a: IntArray -> st(a, dx, dy, r, w) }) })

        // Feature table (features.dart, verbatim).
        private val FEATURES =
            listOf(
                Feature("shape.slim", contour(intArrayOf(1, 2, 3, 4, 5, 6), 0.10f, 0f, 0.45f, 0.5f)),
                Feature(
                    "shape.small_face",
                    contour(intArrayOf(0, 1, 2, 3, 4, 5), 0.08f, 0.02f, 0.45f, 0.5f) +
                        listOf(st(intArrayOf(152), 0f, 0.08f, 0.5f, 0.5f)),
                ),
                Feature(
                    "shape.v_shape",
                    contour(intArrayOf(4, 5, 6, 7), 0.12f, 0.06f, 0.35f, 0.5f) +
                        contour(intArrayOf(8, 9), 0.05f, 0.03f, 0.25f, 0.5f),
                ),
                Feature("shape.width", contour(intArrayOf(0, 1), 0.10f, 0f, 0.40f, 0.5f)),
                Feature(
                    "shape.cheekbones",
                    contour(intArrayOf(0), 0.08f, 0f, 0.35f, 0.5f) +
                        sym(127, 356) { st(it, 0.06f, 0f, 0.30f, 0.5f) },
                ),
                Feature("shape.jaw", contour(intArrayOf(3, 4), 0.12f, 0.02f, 0.35f, 0.5f)),
                Feature("shape.chin", listOf(st(intArrayOf(152), 0f, -0.12f, 0.50f, 0.5f))),
                Feature(
                    "shape.shorten",
                    listOf(st(intArrayOf(152), 0f, 0.15f, 0.90f, 0.3f)) +
                        contour(intArrayOf(8, 9), 0f, 0.10f, 0.6f, 0.3f),
                ),
                Feature("shape.forehead", listOf(st(intArrayOf(10), 0f, 0.10f, 0.70f, 0.5f))),
                Feature("shape.upper_third", listOf(st(intArrayOf(151), 0f, 0.12f, 0.60f, 0.5f))),
                Feature(
                    "shape.middle_third",
                    listOf(st(intArrayOf(2), 0f, -0.08f, 0.55f, 0.5f), st(intArrayOf(13, 14), 0f, -0.05f, 0.55f, 0.5f)),
                ),
                Feature(
                    "shape.lower_third",
                    listOf(st(intArrayOf(152), 0f, -0.10f, 0.70f, 0.5f), st(intArrayOf(17), 0f, -0.04f, 0.40f, 0.5f)),
                ),
                Feature(
                    "eye.size",
                    sym(468, 473) { WarpOp(OpType.ENLARGE, it, r = 0.38f, w = 0.3f) },
                    sym(468, 473) { WarpOp(OpType.NARROW, it, r = 0.38f, w = 0.3f) },
                ),
                Feature("eye.distance", sym(468, 473) { st(it, -0.06f, 0f, 0.35f, 0.6f) }),
                Feature("eye.position", sym(468, 473) { st(it, 0f, 0.06f, 0.35f, 0.6f) }),
                Feature(
                    "eye.slant",
                    sym(33, 263) { st(it, 0f, 0.05f, 0.22f, 0.6f) } +
                        sym(133, 362) { st(it, 0f, -0.03f, 0.18f, 0.6f) },
                ),
                Feature("eye.inner_corner", sym(133, 362) { st(it, 0.04f, 0f, 0.12f, 0.6f) }),
                Feature("nose.width", sym(129, 358) { st(it, 0.06f, 0f, 0.25f, 0.6f) }),
                Feature("nose.bridge", sym(122, 351) { st(it, 0.045f, 0f, 0.18f, 0.6f) }),
                Feature("nose.length", listOf(st(intArrayOf(4, 1, 2), 0f, 0.06f, 0.30f, 0.5f))),
                Feature("nose.root", sym(193, 417) { st(it, 0.045f, 0f, 0.15f, 0.6f) }),
                Feature(
                    "nose.tip",
                    listOf(WarpOp(OpType.ENLARGE, intArrayOf(4), r = 0.20f, w = 0.4f)),
                    listOf(WarpOp(OpType.NARROW, intArrayOf(4), r = 0.20f, w = 0.4f)),
                ),
                Feature(
                    "mouth.size",
                    listOf(WarpOp(OpType.ENLARGE, intArrayOf(13, 14), r = 0.50f, w = 0.2f)),
                    listOf(WarpOp(OpType.NARROW, intArrayOf(13, 14), r = 0.50f, w = 0.2f)),
                ),
                Feature("mouth.width", sym(61, 291) { st(it, -0.08f, 0f, 0.25f, 0.5f) }),
                Feature("mouth.position", listOf(st(intArrayOf(13, 14), 0f, 0.06f, 0.45f, 0.6f))),
                Feature("mouth.smile", sym(61, 291) { st(it, -0.02f, 0.07f, 0.18f, 0.6f) }),
                Feature(
                    "mouth.plump",
                    listOf(st(intArrayOf(0), 0f, 0.03f, 0.22f, 0.6f), st(intArrayOf(17), 0f, -0.038f, 0.22f, 0.6f)),
                ),
                // Not mirrored on purpose: one corner up, the other down.
                Feature(
                    "mouth.lopsided",
                    listOf(st(intArrayOf(61), 0f, 0.05f, 0.18f, 0.6f), st(intArrayOf(291), 0f, -0.05f, 0.18f, 0.6f)),
                ),
                Feature("brow.position", sym(105, 334) { st(it, 0f, 0.06f, 0.40f, 0.6f) }),
                Feature("brow.distance", sym(55, 285) { st(it, -0.05f, 0f, 0.25f, 0.6f) }),
                Feature(
                    "brow.tilt",
                    sym(46, 276) { st(it, 0f, 0.05f, 0.22f, 0.6f) } +
                        sym(55, 285) { st(it, 0f, -0.02f, 0.18f, 0.6f) },
                ),
                Feature("brow.arch", sym(52, 282) { st(it, 0f, 0.05f, 0.15f, 0.6f) }),
            )

        val keys: Set<String> = FEATURES.map { it.key }.toSet()

        fun active(params: Map<String, Float>) = FEATURES.any { abs(params[it.key] ?: 0f) > 1e-3f }
    }
}

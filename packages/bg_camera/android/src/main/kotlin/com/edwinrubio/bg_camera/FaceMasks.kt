package com.edwinrubio.bg_camera

import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.hypot
import kotlin.math.max

/*
 * The CPU half of the engine effects' face masks: the makeup, retouch and
 * skin coverage bitmaps are drawn on the face thread (Canvas + BlurMaskFilter
 * are far too slow for the GL thread at 30 fps) and handed to the renderer
 * together with the landmarks they were drawn from; EngineEffects only
 * uploads them (texImage2D) on the GL thread when a new set arrives.
 */

/**
 * What the engine effects currently need from the face masks. Built on the
 * GL thread (GlRenderer.faceMaskSpec, volatile) and read by the face thread
 * before preparing; immutable.
 */
class FaceMaskSpec(
    /** The active engine sliders (all > 1e-3); never mutated. */
    val params: Map<String, Float>,
    /** Whether the ported skin chain runs (it needs the skin mask). */
    val skin: Boolean,
    /** The upright frame target the masks cover. */
    val frameWidth: Int,
    val frameHeight: Int,
) {
    val makeup = MakeupLayers.active(params)
    val retouch = RETOUCH_KEYS.any { on(it) }

    /** False when no mask is needed: then nothing is prepared at all. */
    val needed get() = skin || makeup || retouch

    /** Changes exactly when the drawn masks would (besides the landmarks). */
    val signature: String =
        buildString {
            append(if (skin) '1' else '0')
            MakeupLayers.LAYERS.forEach { append(if (on(it.key)) '1' else '0') }
            RETOUCH_KEYS.forEach { append(if (on(it)) '1' else '0') }
            // The details mask encodes these slider values in its channels.
            for (key in DETAIL_KEYS) append(':').append(FaceMaskPreparer.detailLevel(params, key))
            append(':').append(frameWidth).append('x').append(frameHeight)
        }

    fun on(key: String) = (params[key] ?: 0f) > 1e-3f

    companion object {
        val DETAIL_KEYS = listOf("eye.bright", "skin.smile_lines", "eye.dark_circles")
        val RETOUCH_KEYS = listOf("mouth.white_teeth") + DETAIL_KEYS + "skin.clarity"
    }
}

/**
 * One set of mask bitmaps drawn by [FaceMaskPreparer], double-buffered: the
 * face thread owns a set until it hands it to the renderer; the GL thread
 * then owns it until [release] (after uploading it, or when a newer set
 * superseded it before the upload). A `*Drawn` flag says which kinds this
 * hand-off carries; the others keep whatever the GL textures hold.
 */
class PreparedFaceMasks internal constructor() {
    /** Makeup coverage A/B/C (see [MakeupLayers]). */
    var makeup: Array<Bitmap>? = null
        internal set
    var makeupDrawn = false
        internal set
    var teeth: Bitmap? = null
        internal set
    var teethDrawn = false
        internal set
    var details: Bitmap? = null
        internal set
    var detailsDrawn = false
        internal set
    var face: Bitmap? = null
        internal set
    var faceDrawn = false
        internal set
    var skin: Bitmap? = null
        internal set
    var skinDrawn = false
        internal set

    /** True from the moment the face thread starts drawing until [release]. */
    internal val busy = AtomicBoolean(false)

    /** GL thread: hands the set back to the face thread once uploaded or superseded. */
    fun release() = busy.set(false)
}

/**
 * Draws the face masks [FaceMaskSpec] asks for into one of two
 * [PreparedFaceMasks], skipping the work when the landmarks barely moved.
 * Face thread only.
 */
class FaceMaskPreparer {
    private val sets = arrayOf(PreparedFaceMasks(), PreparedFaceMasks())
    private var lastPoints: FloatArray? = null
    private var lastSignature = ""
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val path = Path()

    /** Forces the next [prepare] to redraw (camera switched, face lost). */
    fun invalidate() {
        lastPoints = null
        lastSignature = ""
    }

    /**
     * A freshly drawn set for [points] (normalized, y down, 478 x,y pairs),
     * or null when the renderer should keep its current masks: no mask is
     * needed, the landmarks moved less than [CHANGE_THRESHOLD_PX] in the
     * 512-px mask space since the last drawn set (with the same [spec]), or
     * both sets are still held by the GL thread (retried next frame).
     */
    fun prepare(
        points: FloatArray,
        spec: FaceMaskSpec?,
    ): PreparedFaceMasks? {
        if (spec == null || !spec.needed || points.size < EngineEffects.POINT_COUNT * 2) return null
        val last = lastPoints
        if (last != null && spec.signature == lastSignature && !moved(last, points, spec)) return null
        val set = sets.firstOrNull { it.busy.compareAndSet(false, true) } ?: return null
        if (!draw(set, points, spec)) {
            set.release()
            return null
        }
        lastSignature = spec.signature
        lastPoints = (last?.takeIf { it.size == points.size } ?: FloatArray(points.size)).also {
            points.copyInto(it)
        }
        return set
    }

    /** Whether any landmark moved at least [CHANGE_THRESHOLD_PX] in the 512-px mask space. */
    private fun moved(
        last: FloatArray,
        points: FloatArray,
        spec: FaceMaskSpec,
    ): Boolean {
        if (last.size != points.size) return true
        val scale = MAKEUP_SIZE / max(spec.frameWidth, spec.frameHeight).toFloat()
        val sx = spec.frameWidth * scale
        val sy = spec.frameHeight * scale
        val limit = CHANGE_THRESHOLD_PX * CHANGE_THRESHOLD_PX
        var i = 0
        while (i + 1 < points.size) {
            val dx = (points[i] - last[i]) * sx
            val dy = (points[i + 1] - last[i + 1]) * sy
            if (dx * dx + dy * dy >= limit) return true
            i += 2
        }
        return false
    }

    /** Draws every kind [spec] needs into [set]; false without a usable face. */
    private fun draw(
        set: PreparedFaceMasks,
        points: FloatArray,
        spec: FaceMaskSpec,
    ): Boolean {
        set.makeupDrawn = false
        set.teethDrawn = false
        set.detailsDrawn = false
        set.faceDrawn = false
        set.skinDrawn = false
        var any = false
        if (spec.makeup) any = drawMakeup(set, points, spec) || any
        if (spec.retouch) any = drawRetouch(set, points, spec) || any
        if (spec.skin) any = drawSkin(set, points, spec) || any
        return any
    }

    private fun drawMakeup(
        set: PreparedFaceMasks,
        points: FloatArray,
        spec: FaceMaskSpec,
    ): Boolean {
        val (width, height) = size(MAKEUP_SIZE, spec)
        val geometry = Geometry(points, width, height)
        if (geometry.eyeDistance <= 1f) return false
        val bitmaps =
            set.makeup?.takeIf { it[0].width == width && it[0].height == height }
                ?: Array(3) { Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888) }.also { fresh ->
                    set.makeup?.forEach { it.recycle() }
                    set.makeup = fresh
                }

        paint.xfermode = ADD
        for ((index, bitmap) in bitmaps.withIndex()) {
            val canvas = Canvas(bitmap)
            canvas.drawColor(Color.BLACK, PorterDuff.Mode.SRC)
            for (layer in MakeupLayers.LAYERS) {
                if (layer.bitmap != index || !spec.on(layer.key)) continue
                paint.color = MakeupLayers.CHANNEL_COLORS[layer.channel]
                paint.style = Paint.Style.FILL
                paint.maskFilter = BlurMaskFilter(max(0.5f, layer.blur * geometry.f), BlurMaskFilter.Blur.NORMAL)
                layer.draw(canvas, paint, path, geometry)
            }
        }
        paint.xfermode = null
        paint.maskFilter = null
        set.makeupDrawn = true
        return true
    }

    /**
     * The retouch region masks (port of the iOS RetouchEffects): a gray
     * teeth mask from the inner lips, an RGB details mask (R = eyes x
     * bright, G = nasolabial folds x smile lines, B = under-eye crescents x
     * dark circles) and a gray face oval for clarity.
     */
    private fun drawRetouch(
        set: PreparedFaceMasks,
        points: FloatArray,
        spec: FaceMaskSpec,
    ): Boolean {
        val params = spec.params
        val (width, height) = size(RETOUCH_SIZE, spec)
        val g = Geometry(points, width, height)
        if (g.eyeDistance <= 1f) return false
        // Towards the chin in bitmap (y-down) coordinates.
        val downX = -g.exY
        val downY = g.exX

        fun bitmap(stored: Bitmap?): Bitmap {
            val reused = stored?.takeIf { it.width == width && it.height == height }
            if (reused != null) return reused
            stored?.recycle()
            return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        }

        if (spec.on("mouth.white_teeth")) {
            val b = bitmap(set.teeth).also { set.teeth = it }
            val canvas = Canvas(b)
            canvas.drawColor(Color.BLACK, PorterDuff.Mode.SRC)
            paint.color = Color.WHITE
            paint.style = Paint.Style.FILL
            paint.maskFilter = BlurMaskFilter(max(0.5f, g.eyeDistance * 0.01f), BlurMaskFilter.Blur.NORMAL)
            g.ring(path, MakeupLayers.LIPS_INNER)
            canvas.drawPath(path, paint)
            set.teethDrawn = true
        }

        val bright = detailLevel(params, "eye.bright")
        val smile = detailLevel(params, "skin.smile_lines")
        val circles = detailLevel(params, "eye.dark_circles")
        if (maxOf(bright, smile, circles) > 0) {
            val b = bitmap(set.details).also { set.details = it }
            val canvas = Canvas(b)
            canvas.drawColor(Color.BLACK, PorterDuff.Mode.SRC)
            paint.xfermode = ADD
            paint.maskFilter = BlurMaskFilter(max(0.5f, g.eyeDistance * 0.05f), BlurMaskFilter.Blur.NORMAL)
            if (bright > 0) {
                paint.color = Color.rgb(bright, 0, 0)
                paint.style = Paint.Style.FILL
                g.ring(path, RIGHT_EYE)
                canvas.drawPath(path, paint)
                g.ring(path, LEFT_EYE)
                canvas.drawPath(path, paint)
            }
            if (smile > 0) {
                // Nasolabial folds: nose wing to just past the mouth corner.
                paint.color = Color.rgb(0, smile, 0)
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = g.eyeDistance * 0.14f
                paint.strokeCap = Paint.Cap.ROUND
                for ((wing, corner) in listOf(129 to 61, 358 to 291)) {
                    canvas.drawLine(
                        g.x(wing), g.y(wing),
                        g.x(corner) + downX * g.eyeDistance * 0.05f,
                        g.y(corner) + downY * g.eyeDistance * 0.05f,
                        paint,
                    )
                }
                paint.style = Paint.Style.FILL
            }
            if (circles > 0) {
                // Under-eye crescents: the lower lid arc pushed towards the cheek.
                paint.color = Color.rgb(0, 0, circles)
                paint.style = Paint.Style.FILL
                for (lid in listOf(RIGHT_LOWER_LID, LEFT_LOWER_LID)) {
                    path.rewind()
                    lid.forEachIndexed { i, p ->
                        val x = g.x(p) + downX * g.eyeDistance * 0.04f
                        val y = g.y(p) + downY * g.eyeDistance * 0.04f
                        if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
                    }
                    lid.reversed().forEach { p ->
                        path.lineTo(
                            g.x(p) + downX * g.eyeDistance * 0.16f,
                            g.y(p) + downY * g.eyeDistance * 0.16f,
                        )
                    }
                    path.close()
                    canvas.drawPath(path, paint)
                }
            }
            paint.xfermode = null
            set.detailsDrawn = true
        }

        if (spec.on("skin.clarity")) {
            val b = bitmap(set.face).also { set.face = it }
            val canvas = Canvas(b)
            canvas.drawColor(Color.BLACK, PorterDuff.Mode.SRC)
            paint.color = Color.WHITE
            paint.style = Paint.Style.FILL
            paint.maskFilter = BlurMaskFilter(max(0.5f, g.eyeDistance * 0.1f), BlurMaskFilter.Blur.NORMAL)
            g.ring(path, FACE_OVAL)
            canvas.drawPath(path, paint)
            set.faceDrawn = true
        }
        paint.maskFilter = null
        return set.teethDrawn || set.detailsDrawn || set.faceDrawn
    }

    /**
     * Grayscale skin mask built from face landmarks: white over the face
     * oval, black over eyes, brows and lips, feathered. Port of the iOS
     * SkinMaskBuilder.
     */
    private fun drawSkin(
        set: PreparedFaceMasks,
        points: FloatArray,
        spec: FaceMaskSpec,
    ): Boolean {
        val (width, height) = size(SKIN_SIZE, spec)
        val bitmap =
            set.skin?.takeIf { it.width == width && it.height == height }
                ?: Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
                    set.skin?.recycle()
                    set.skin = it
                }
        val interocular =
            hypot(
                (points[EngineEffects.LEFT_IRIS * 2] - points[EngineEffects.RIGHT_IRIS * 2]) * width,
                (points[EngineEffects.LEFT_IRIS * 2 + 1] - points[EngineEffects.RIGHT_IRIS * 2 + 1]) * height,
            )
        val feather = max(2f, interocular * SKIN_FEATHER_FRACTION)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Color.BLACK)
        paint.maskFilter = BlurMaskFilter(feather, BlurMaskFilter.Blur.NORMAL)
        paint.style = Paint.Style.FILL

        fun ring(indices: IntArray) {
            path.rewind()
            indices.forEachIndexed { i, index ->
                val x = points[index * 2] * width
                val y = points[index * 2 + 1] * height
                if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            path.close()
            canvas.drawPath(path, paint)
        }

        paint.color = Color.WHITE
        ring(FACE_OVAL)
        paint.color = Color.BLACK
        SKIN_HOLES.forEach { ring(it) }
        paint.maskFilter = null
        set.skinDrawn = true
        return true
    }

    /** A mask bitmap's size: the frame's aspect, longest side [base]. */
    private fun size(
        base: Float,
        spec: FaceMaskSpec,
    ): Pair<Int, Int> {
        val scale = base / max(spec.frameWidth, spec.frameHeight).toFloat()
        return (spec.frameWidth * scale).toInt().coerceAtLeast(1) to
            (spec.frameHeight * scale).toInt().coerceAtLeast(1)
    }

    companion object {
        /**
         * Below this landmark displacement (pixels in the 512-px makeup mask
         * space, the finest of the three) the last drawn masks are reused:
         * the difference is invisible after the masks' blur.
         */
        const val CHANGE_THRESHOLD_PX = 0.75f

        const val MAKEUP_SIZE = 512f
        const val RETOUCH_SIZE = 384f
        const val SKIN_SIZE = 288f
        const val SKIN_FEATHER_FRACTION = 0.25f

        private val ADD = PorterDuffXfermode(PorterDuff.Mode.ADD)

        /** A details slider as its 0..255 channel value (the engine caps it at 80%). */
        fun detailLevel(
            params: Map<String, Float>,
            key: String,
        ) = ((params[key] ?: 0f).coerceIn(0f, 1f) * 255).toInt()

        private val RIGHT_EYE = intArrayOf(33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246)
        private val LEFT_EYE =
            intArrayOf(263, 249, 390, 373, 374, 380, 381, 382, 362, 398, 384, 385, 386, 387, 388, 466)
        private val RIGHT_LOWER_LID = intArrayOf(33, 7, 163, 144, 145, 153, 154, 155, 133)
        private val LEFT_LOWER_LID = intArrayOf(263, 249, 390, 373, 374, 380, 381, 382, 362)

        // MediaPipe FaceMesh index rings (from beauty_engine's Regions).
        private val FACE_OVAL =
            intArrayOf(
                10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377,
                152, 148, 176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109,
            )
        private val SKIN_HOLES =
            arrayOf(
                // Right eye, left eye.
                RIGHT_EYE,
                LEFT_EYE,
                // Right brow, left brow.
                MakeupLayers.RIGHT_BROW,
                MakeupLayers.LEFT_BROW,
                // Outer lips.
                MakeupLayers.LIPS_OUTER,
            )
    }
}

/**
 * The seven makeup layers, packed into three RGB coverage masks: A = lips,
 * blush, eyeshadow; B = eyeliner, brows, contour; C = highlight.
 */
object MakeupLayers {
    class Layer(
        val key: String,
        /** Screen blend instead of multiply (highlight). */
        val screen: Boolean,
        val defaultColor: Int,
        /** Opacity at slider = 1. */
        val maxOpacity: Float,
        /**
         * Share of the flat color mixed into the multiply, so the pigment
         * shows instead of only darkening the skin.
         */
        val tint: Float,
        /** Blur radius in canonical units (scaled by Geometry.f). */
        val blur: Float,
        /** Bitmap index (0..2) and RGB channel (0..2). */
        val bitmap: Int,
        val channel: Int,
        val draw: (Canvas, Paint, Path, Geometry) -> Unit,
    )

    val CHANNEL_COLORS =
        intArrayOf(
            Color.rgb(255, 0, 0),
            Color.rgb(0, 255, 0),
            Color.rgb(0, 0, 255),
        )

    val UPPER_LID_RIGHT = intArrayOf(33, 246, 161, 160, 159, 158, 157, 173, 133)
    val UPPER_LID_LEFT = intArrayOf(263, 466, 388, 387, 386, 385, 384, 398, 362)
    val LIPS_OUTER =
        intArrayOf(61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 409, 270, 269, 267, 0, 37, 39, 40, 185)
    val LIPS_INNER =
        intArrayOf(78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308, 415, 310, 311, 312, 13, 82, 81, 80, 191)
    val RIGHT_BROW = intArrayOf(46, 53, 52, 65, 55, 107, 66, 105, 63, 70)
    val LEFT_BROW = intArrayOf(276, 283, 282, 295, 285, 336, 296, 334, 293, 300)

    fun active(params: Map<String, Float>) = LAYERS.any { (params[it.key] ?: 0f) > 1e-3f }

    val LAYERS =
        listOf(
            Layer("makeup.lips", false, 0xB81E46, 0.9f, 0.35f, 1.5f, 0, 0) { canvas, paint, path, g ->
                path.rewind()
                path.fillType = Path.FillType.EVEN_ODD
                LIPS_OUTER.forEachIndexed { i, p ->
                    if (i == 0) path.moveTo(g.x(p), g.y(p)) else path.lineTo(g.x(p), g.y(p))
                }
                path.close()
                LIPS_INNER.forEachIndexed { i, p ->
                    if (i == 0) path.moveTo(g.x(p), g.y(p)) else path.lineTo(g.x(p), g.y(p))
                }
                path.close()
                canvas.drawPath(path, paint)
                path.fillType = Path.FillType.WINDING
            },
            Layer("makeup.blush", false, 0xE85C78, 0.7f, 0.3f, 16f, 0, 1) { canvas, paint, _, g ->
                for ((i, dx) in listOf(50 to -4f, 280 to 4f)) {
                    g.oval(
                        canvas, paint,
                        g.x(i) + g.offsetX(dx, -2f), g.y(i) + g.offsetY(dx, -2f),
                        60f, 40f,
                    )
                }
            },
            Layer("makeup.eyeshadow", false, 0x8A5548, 0.85f, 0.15f, 5f, 0, 2) { canvas, paint, path, g ->
                for (lid in listOf(UPPER_LID_RIGHT, UPPER_LID_LEFT)) {
                    val liftX = g.offsetX(0f, 16f)
                    val liftY = g.offsetY(0f, 16f)
                    path.rewind()
                    lid.forEachIndexed { i, p ->
                        if (i == 0) path.moveTo(g.x(p), g.y(p)) else path.lineTo(g.x(p), g.y(p))
                    }
                    lid.reversed().forEach { p -> path.lineTo(g.x(p) + liftX, g.y(p) + liftY) }
                    path.close()
                    canvas.drawPath(path, paint)
                }
            },
            Layer("makeup.eyeliner", false, 0x140C10, 1f, 0.3f, 0.8f, 1, 0) { canvas, paint, path, g ->
                for ((lid, wing) in listOf(UPPER_LID_RIGHT to -7f, UPPER_LID_LEFT to 7f)) {
                    val liftX = g.offsetX(0f, 0.8f)
                    val liftY = g.offsetY(0f, 0.8f)
                    paint.style = Paint.Style.STROKE
                    paint.strokeWidth = 2.2f * g.f
                    paint.strokeCap = Paint.Cap.ROUND
                    paint.strokeJoin = Paint.Join.ROUND
                    path.rewind()
                    val last = lid.last()
                    path.moveTo(g.x(last), g.y(last))
                    for (i in lid.dropLast(1).reversed()) {
                        path.lineTo(g.x(i) + liftX, g.y(i) + liftY)
                    }
                    val first = lid.first()
                    path.lineTo(
                        g.x(first) + liftX + g.offsetX(wing, 4f),
                        g.y(first) + liftY + g.offsetY(wing, 4f),
                    )
                    canvas.drawPath(path, paint)
                    paint.style = Paint.Style.FILL
                }
            },
            Layer("makeup.brows", false, 0x4A3428, 0.8f, 0.1f, 2f, 1, 1) { canvas, paint, path, g ->
                for (brow in listOf(RIGHT_BROW, LEFT_BROW)) {
                    g.ring(path, brow)
                    canvas.drawPath(path, paint)
                }
            },
            Layer("makeup.contour", false, 0x9A6E58, 0.7f, 0f, 12f, 1, 2) { canvas, paint, _, g ->
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = 22f * g.f
                paint.strokeCap = Paint.Cap.ROUND
                for ((a, b) in listOf(234 to 192, 454 to 416)) {
                    canvas.drawLine(g.x(a), g.y(a), g.x(b), g.y(b), paint)
                }
                paint.style = Paint.Style.FILL
            },
            Layer("makeup.highlight", true, 0x8C8070, 0.55f, 0f, 4f, 2, 0) { canvas, paint, _, g ->
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = 6f * g.f
                paint.strokeCap = Paint.Cap.ROUND
                canvas.drawLine(g.x(6), g.y(6), g.x(4), g.y(4), paint)
                paint.style = Paint.Style.FILL
                for (i in intArrayOf(117, 346)) {
                    g.oval(
                        canvas, paint,
                        g.x(i) + g.offsetX(0f, 4f), g.y(i) + g.offsetY(0f, 4f),
                        34f, 16f,
                    )
                }
                g.oval(canvas, paint, g.x(151), g.y(151), 40f, 22f)
            },
        )
}

/** Landmarks resolved into a mask bitmap's space (port of the iOS Geometry). */
class Geometry(
    val points: FloatArray,
    val width: Int,
    val height: Int,
) {
    /** Canonical unit -> bitmap pixels. */
    val f: Float

    /** Face axes in bitmap space: ex towards the face's left eye, ey towards the forehead. */
    val exX: Float
    val exY: Float
    val eyX: Float
    val eyY: Float
    val eyeDistance: Float

    init {
        val rightX = x(33)
        val rightY = y(33)
        val leftX = x(263)
        val leftY = y(263)
        eyeDistance = hypot(leftX - rightX, leftY - rightY)
        val d = if (eyeDistance > 0f) eyeDistance else 1f
        exX = (leftX - rightX) / d
        exY = (leftY - rightY) / d
        // Perpendicular towards the forehead (bitmap y grows downwards).
        eyX = exY
        eyY = -exX
        f = eyeDistance / CANONICAL_EYE_DISTANCE
    }

    fun x(index: Int) = points[index * 2] * width

    fun y(index: Int) = points[index * 2 + 1] * height

    /** A canonical-space offset in bitmap pixels (canonical y grows towards the chin). */
    fun offsetX(
        dx: Float,
        dy: Float,
    ) = (exX * dx - eyX * dy) * f

    fun offsetY(
        dx: Float,
        dy: Float,
    ) = (exY * dx - eyY * dy) * f

    fun oval(
        canvas: Canvas,
        paint: Paint,
        cx: Float,
        cy: Float,
        width: Float,
        height: Float,
    ) = canvas.drawOval(
        cx - width * f / 2, cy - height * f / 2,
        cx + width * f / 2, cy + height * f / 2, paint,
    )

    fun ring(
        path: Path,
        indices: IntArray,
    ) {
        path.rewind()
        indices.forEachIndexed { i, index ->
            if (i == 0) path.moveTo(x(index), y(index)) else path.lineTo(x(index), y(index))
        }
        path.close()
    }

    private companion object {
        // The canonical atlas distance between the outer eye corners
        // (33..263) in its 512 UV space.
        const val CANONICAL_EYE_DISTANCE = 225.18f
    }
}

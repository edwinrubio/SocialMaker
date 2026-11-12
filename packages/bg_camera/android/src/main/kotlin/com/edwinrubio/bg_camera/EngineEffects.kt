package com.edwinrubio.bg_camera

import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.opengl.GLES20
import android.opengl.GLUtils
import android.util.Log
import java.nio.FloatBuffer
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * The beauty_engine effects running natively inside the GL pipeline, a port
 * of the iOS SkinChain/RetouchEffects/MakeupPainter/ReshapeWarper stack to
 * GLSL. All passes work on the upright composited camera target produced by
 * the beauty pre-pass, in image space (y down, like the landmarks); frame
 * targets are sampled flipped because framebuffers store the bottom row
 * first, while mask bitmaps are sampled directly.
 *
 * GL thread only.
 */
class EngineEffects(
    private val quad: FloatBuffer,
) {
    /** Whether the skin chain's programs compiled; false falls back to the bilateral pre-pass. */
    var available = false
        private set

    private var edgeBlur: Pass? = null
    private var spotLift: Pass? = null
    private var ringBlur: Pass? = null
    private var smoothBlend: Pass? = null

    // Five scratch targets cover the deepest pass chain (see applySkin).
    private val scratch = arrayOfNulls<Target>(5)

    private val skinMask = SkinMaskBuilder()

    init {
        try {
            edgeBlur = Pass(EDGE_BLUR)
            spotLift = Pass(SPOT_LIFT)
            ringBlur = Pass(RING_BLUR)
            smoothBlend = Pass(SMOOTH_BLEND)
            available = true
        } catch (e: Exception) {
            Log.e(TAG, "Engine skin chain unavailable", e)
        }
    }

    /**
     * Runs the active engine effects over [sourceTexture] (a [width] x
     * [height] upright frame target) and returns the texture holding the
     * result ([sourceTexture] itself when nothing ran). [points] are
     * normalized (0..1, y down) landmarks over the frame; [chainIntensity]
     * is the merged skin smoothing.
     */
    fun apply(
        sourceTexture: Int,
        width: Int,
        height: Int,
        params: Map<String, Float>,
        colors: Map<String, Int>,
        points: FloatArray,
        yaw: Float,
        chainIntensity: Float,
    ): Int {
        if (!available || points.size < POINT_COUNT * 2) return sourceTexture
        val interocular =
            hypot(
                (points[LEFT_IRIS * 2] - points[RIGHT_IRIS * 2]) * width,
                (points[LEFT_IRIS * 2 + 1] - points[RIGHT_IRIS * 2 + 1]) * height,
            )
        if (interocular < 1f) return sourceTexture
        var result = sourceTexture
        if (chainIntensity > 1e-3f) {
            result = applySkin(result, width, height, points, interocular, chainIntensity) ?: result
        }
        // Retouch, makeup and reshape passes follow (next phases).
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        return result
    }

    /**
     * The beauty_engine skin-retouch chain (edge-preserving blur, spot lift,
     * two ring blurs, frequency-separation blend), masked to the facial skin.
     */
    private fun applySkin(
        source: Int,
        width: Int,
        height: Int,
        points: FloatArray,
        interocular: Float,
        intensity: Float,
    ): Int? {
        val edgeBlur = edgeBlur ?: return null
        val spotLift = spotLift ?: return null
        val ringBlur = ringBlur ?: return null
        val smoothBlend = smoothBlend ?: return null
        val mask = skinMask.texture(points, width, height) ?: return null

        val stepPx = min(max(interocular * 0.028f, 1f), 12f)
        val radiusPx = min(max(interocular * 0.10f, 3f), 60f)
        val step = floatArrayOf(stepPx / width, stepPx / height)
        val radius = floatArrayOf(radiusPx / width, radiusPx / height)

        val h = target(0, width, height)
        val hv = target(1, width, height)
        val pre = target(2, width, height)
        val r1 = target(3, width, height)
        val r2 = target(4, width, height)

        fun bindMask(unit: Int) {
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0 + unit)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, mask)
        }

        h.bind()
        edgeBlur.draw(quad) {
            it.texture("uSrc", 0, source)
            bindMask(1)
            it.sampler("uMask", 1)
            it.vec2("uDir", step[0], 0f)
            it.float1("uWriteVar", 0f)
        }
        hv.bind()
        edgeBlur.draw(quad) {
            it.texture("uSrc", 0, h.texture)
            bindMask(1)
            it.sampler("uMask", 1)
            it.vec2("uDir", 0f, step[1])
            it.float1("uWriteVar", 1f)
        }
        pre.bind()
        spotLift.draw(quad) {
            it.texture("uSrc", 0, source)
            it.texture("uBlur", 1, hv.texture)
            bindMask(2)
            it.sampler("uMask", 2)
        }
        r1.bind()
        ringBlur.draw(quad) {
            it.texture("uSrc", 0, pre.texture)
            bindMask(1)
            it.sampler("uMask", 1)
            it.vec2("uRadius", radius[0], radius[1])
            it.float1("uK", 50f)
        }
        r2.bind()
        ringBlur.draw(quad) {
            it.texture("uSrc", 0, r1.texture)
            bindMask(1)
            it.sampler("uMask", 1)
            it.vec2("uRadius", radius[0], radius[1])
            it.float1("uK", 25f)
        }
        // h is free again: blend into it.
        h.bind()
        smoothBlend.draw(quad) {
            it.texture("uSrc", 0, source)
            it.texture("uPre", 1, pre.texture)
            it.texture("uRing1", 2, r1.texture)
            it.texture("uRing2", 3, r2.texture)
            it.texture("uVar", 4, hv.texture)
            bindMask(5)
            it.sampler("uMask", 5)
            it.float1("uIntensity", intensity)
        }
        return h.texture
    }

    private fun target(
        index: Int,
        width: Int,
        height: Int,
    ): Target {
        val cached = scratch[index]?.takeIf { it.width == width && it.height == height }
        if (cached != null) return cached
        scratch[index]?.release()
        // Creating the target binds its texture on the active unit; unit 7 is
        // never left bound to anything the pipeline relies on.
        GLES20.glActiveTexture(GLES20.GL_TEXTURE7)
        return Target(width, height).also { scratch[index] = it }
    }

    fun release() {
        scratch.forEach { it?.release() }
        scratch.fill(null)
        skinMask.release()
    }

    /** Offscreen color texture + framebuffer (EngineEffects' own copy). */
    private class Target(
        val width: Int,
        val height: Int,
    ) {
        val texture = GlRenderer.createTexture(GLES20.GL_TEXTURE_2D)
        private val framebuffer: Int

        init {
            GLES20.glTexImage2D(
                GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, width, height, 0,
                GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, null,
            )
            val ids = IntArray(1)
            GLES20.glGenFramebuffers(1, ids, 0)
            framebuffer = ids[0]
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, framebuffer)
            GLES20.glFramebufferTexture2D(
                GLES20.GL_FRAMEBUFFER, GLES20.GL_COLOR_ATTACHMENT0, GLES20.GL_TEXTURE_2D, texture, 0,
            )
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        }

        fun bind() {
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, framebuffer)
            GLES20.glViewport(0, 0, width, height)
        }

        fun release() {
            GLES20.glDeleteFramebuffers(1, intArrayOf(framebuffer), 0)
            GLES20.glDeleteTextures(1, intArrayOf(texture), 0)
        }
    }

    /** One full-screen fragment pass with uniforms set by name. */
    private class Pass(
        fragmentSource: String,
    ) {
        private val id = Programs.link(VERTEX, fragmentSource)
        private val position = GLES20.glGetAttribLocation(id, "aPosition")
        private val texCoord = GLES20.glGetAttribLocation(id, "aTexCoord")

        fun sampler(
            name: String,
            unit: Int,
        ) = GLES20.glUniform1i(GLES20.glGetUniformLocation(id, name), unit)

        /** Binds [texture] (2D) on [unit] and points sampler [name] at it. */
        fun texture(
            name: String,
            unit: Int,
            texture: Int,
        ) {
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0 + unit)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, texture)
            sampler(name, unit)
        }

        fun float1(
            name: String,
            value: Float,
        ) = GLES20.glUniform1f(GLES20.glGetUniformLocation(id, name), value)

        fun vec2(
            name: String,
            x: Float,
            y: Float,
        ) = GLES20.glUniform2f(GLES20.glGetUniformLocation(id, name), x, y)

        fun vec4(
            name: String,
            x: Float,
            y: Float,
            z: Float,
            w: Float,
        ) = GLES20.glUniform4f(GLES20.glGetUniformLocation(id, name), x, y, z, w)

        fun draw(
            quad: FloatBuffer,
            setup: (Pass) -> Unit,
        ) {
            GLES20.glUseProgram(id)
            quad.position(0)
            GLES20.glVertexAttribPointer(position, 2, GLES20.GL_FLOAT, false, 16, quad)
            GLES20.glEnableVertexAttribArray(position)
            quad.position(2)
            GLES20.glVertexAttribPointer(texCoord, 2, GLES20.GL_FLOAT, false, 16, quad)
            GLES20.glEnableVertexAttribArray(texCoord)
            setup(this)
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        }
    }

    /**
     * Grayscale skin mask built from face landmarks: white over the face
     * oval, black over eyes, brows and lips, feathered. Port of the iOS
     * SkinMaskBuilder; redrawn (and re-uploaded) only when the landmarks
     * change.
     */
    private class SkinMaskBuilder {
        private var bitmap: Bitmap? = null
        private var textureId = 0
        private var cachedPoints: FloatArray? = null
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val path = Path()

        fun texture(
            points: FloatArray,
            frameWidth: Int,
            frameHeight: Int,
        ): Int? {
            val scale = BITMAP_SIZE / max(frameWidth, frameHeight).toFloat()
            val width = (frameWidth * scale).toInt().coerceAtLeast(1)
            val height = (frameHeight * scale).toInt().coerceAtLeast(1)
            val bitmap =
                bitmap?.takeIf { it.width == width && it.height == height }
                    ?: Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
                        bitmap = it
                        cachedPoints = null
                    }
            if (textureId != 0 && cachedPoints?.contentEquals(points) == true) return textureId

            val interocular =
                hypot(
                    (points[LEFT_IRIS * 2] - points[RIGHT_IRIS * 2]) * width,
                    (points[LEFT_IRIS * 2 + 1] - points[RIGHT_IRIS * 2 + 1]) * height,
                )
            val feather = max(2f, interocular * FEATHER_FRACTION)
            val canvas = Canvas(bitmap)
            canvas.drawColor(android.graphics.Color.BLACK)
            paint.maskFilter = BlurMaskFilter(feather, BlurMaskFilter.Blur.NORMAL)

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

            paint.color = android.graphics.Color.WHITE
            ring(FACE_OVAL)
            paint.color = android.graphics.Color.BLACK
            HOLES.forEach { ring(it) }

            if (textureId == 0) {
                GLES20.glActiveTexture(GLES20.GL_TEXTURE7)
                textureId = GlRenderer.createTexture(GLES20.GL_TEXTURE_2D)
            } else {
                GLES20.glActiveTexture(GLES20.GL_TEXTURE7)
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, textureId)
            }
            GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, bitmap, 0)
            cachedPoints = (cachedPoints?.takeIf { it.size == points.size } ?: FloatArray(points.size)).also {
                points.copyInto(it)
            }
            return textureId
        }

        fun release() {
            if (textureId != 0) {
                GLES20.glDeleteTextures(1, intArrayOf(textureId), 0)
                textureId = 0
            }
            bitmap?.recycle()
            bitmap = null
        }

        private companion object {
            const val BITMAP_SIZE = 288f
            const val FEATHER_FRACTION = 0.25f

            // MediaPipe FaceMesh index rings (from beauty_engine's Regions).
            val FACE_OVAL =
                intArrayOf(
                    10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377,
                    152, 148, 176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109,
                )
            val HOLES =
                arrayOf(
                    // Right eye, left eye.
                    intArrayOf(33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246),
                    intArrayOf(263, 249, 390, 373, 374, 380, 381, 382, 362, 398, 384, 385, 386, 387, 388, 466),
                    // Right brow, left brow.
                    intArrayOf(46, 53, 52, 65, 55, 107, 66, 105, 63, 70),
                    intArrayOf(276, 283, 282, 295, 285, 336, 296, 334, 293, 300),
                    // Outer lips.
                    intArrayOf(61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 409, 270, 269, 267, 0, 37, 39, 40, 185),
                )
        }
    }

    companion object {
        private const val TAG = "bg_camera"
        const val POINT_COUNT = 478
        const val RIGHT_IRIS = 468
        const val LEFT_IRIS = 473

        // Image-space passes: vUv has its origin at the image's top-left,
        // like the landmarks and the mask bitmaps. Frame targets store the
        // bottom row first, so frame samplers flip y (see frame() below).
        private const val VERTEX = """
            attribute vec4 aPosition;
            attribute vec2 aTexCoord;
            varying vec2 vUv;
            void main() {
                gl_Position = aPosition;
                vUv = aTexCoord;
            }
        """

        // Separable, color-weighted blur (edge preserving), port of the
        // engine's edge_blur: pass 1 (uDir = x) writes the blurred color;
        // pass 2 (uDir = y, uWriteVar = 1) also writes the local variance of
        // G into alpha. Skips pixels outside the mask.
        private const val EDGE_BLUR = """
            precision highp float;
            varying vec2 vUv;
            uniform sampler2D uSrc;
            uniform sampler2D uMask;
            uniform vec2 uDir;
            uniform float uWriteVar;
            vec3 frame(vec2 uv) { return texture2D(uSrc, vec2(uv.x, 1.0 - uv.y)).rgb; }
            float edgeWeight(int i) {
                return i == 0 ? 0.18 : (i == 1 ? 0.15 : (i == 2 ? 0.12 : (i == 3 ? 0.09 : 0.05)));
            }
            void main() {
                vec3 c = frame(vUv);
                if (texture2D(uMask, vUv).r <= 0.1) {
                    gl_FragColor = vec4(c, 0.0);
                    return;
                }
                vec3 sum = c * edgeWeight(0);
                float wsum = edgeWeight(0);
                float g2 = c.g * c.g * edgeWeight(0);
                for (int i = 1; i < 5; i++) {
                    for (int s = -1; s <= 1; s += 2) {
                        vec3 n = frame(vUv + float(s * i) * uDir);
                        float w = edgeWeight(i) * (1.0 - min(5.25 * distance(n, c), 1.0));
                        sum += n * w;
                        g2 += n.g * n.g * w;
                        wsum += w;
                    }
                }
                vec3 blur = sum / wsum;
                // Too few similar neighbours (edge, feature): keep the source.
                blur = mix(c, blur, smoothstep(0.4, 0.5, wsum));
                float variance = 0.0;
                if (uWriteVar > 0.5) {
                    float mean = blur.g;
                    variance = min(max(g2 / wsum - mean * mean, 0.0) * 50.0, 1.0);
                }
                gl_FragColor = vec4(blur, variance);
            }
        """

        // Lifts pixels darker than their edge-preserving surroundings:
        // spots, pores.
        private const val SPOT_LIFT = """
            precision highp float;
            varying vec2 vUv;
            uniform sampler2D uSrc;
            uniform sampler2D uBlur;
            uniform sampler2D uMask;
            void main() {
                vec2 f = vec2(vUv.x, 1.0 - vUv.y);
                vec3 c = texture2D(uSrc, f).rgb;
                vec3 blur = texture2D(uBlur, f).rgb;
                float m = texture2D(uMask, vUv).r;
                float d = length(max(blur - c, 0.0)) * 28.9;
                float lift = (d > 0.5 && d < 5.0) ? (0.089 * d + 0.355) : 0.0;
                gl_FragColor = vec4(mix(c, blur, clamp(lift * m, 0.0, 1.0)), 1.0);
            }
        """

        // Range-weighted blur on three rings around the pixel; neighbours
        // whose green differs too much are ignored (uK sets the tolerance).
        private const val RING_BLUR = """
            precision highp float;
            varying vec2 vUv;
            uniform sampler2D uSrc;
            uniform sampler2D uMask;
            uniform vec2 uRadius;
            uniform float uK;
            vec3 frame(vec2 uv) { return texture2D(uSrc, vec2(uv.x, 1.0 - uv.y)).rgb; }
            void main() {
                vec3 c = frame(vUv);
                if (texture2D(uMask, vUv).r <= 0.05) {
                    gl_FragColor = vec4(c, 1.0);
                    return;
                }
                vec3 sum = c;
                float wsum = 1.0;
                for (int ring = 0; ring < 3; ring++) {
                    float r = ring == 0 ? 0.15 : (ring == 1 ? 0.3 : 1.0);
                    for (int i = 0; i < 12; i++) {
                        float a = 6.2831853 * (float(i) + 0.5 * float(ring)) / 12.0;
                        vec3 n = frame(vUv + r * uRadius * vec2(cos(a), sin(a)));
                        float dg = n.g - c.g;
                        float w = 1.0 - min(dg * dg * uK, 1.0);
                        sum += n * w;
                        wsum += w;
                    }
                }
                gl_FragColor = vec4(sum / wsum, 1.0);
            }
        """

        // Frequency separation: keep fine texture, flatten mid frequencies,
        // protect edges.
        private const val SMOOTH_BLEND = """
            precision highp float;
            varying vec2 vUv;
            uniform sampler2D uSrc;
            uniform sampler2D uPre;
            uniform sampler2D uRing1;
            uniform sampler2D uRing2;
            uniform sampler2D uVar;
            uniform sampler2D uMask;
            uniform float uIntensity;
            void main() {
                vec2 f = vec2(vUv.x, 1.0 - vUv.y);
                vec3 src = texture2D(uSrc, f).rgb;
                vec3 pre = texture2D(uPre, f).rgb;
                vec3 r1 = texture2D(uRing1, f).rgb;
                vec3 r2 = texture2D(uRing2, f).rgb;
                float variance = texture2D(uVar, f).a;
                float area = texture2D(uMask, vUv).r * (1.0 - variance / (variance + 0.5));

                vec3 even = clamp(r2 + (pre - r1), 0.0, 1.0);
                float extra = uIntensity < 0.6 ? 0.3 : uIntensity - 0.3;
                even = mix(even, r2, extra * area);
                float amount = uIntensity < 0.6 ? uIntensity / 0.6 : 1.0;
                vec3 smoothed = mix(src, even, area);
                gl_FragColor = vec4(mix(src, smoothed, amount), 1.0);
            }
        """
    }
}

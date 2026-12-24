package com.edwinrubio.bg_camera

import android.graphics.Bitmap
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
    private val isEs3: Boolean,
) {
    /** Whether the skin chain's programs compiled; false falls back to the bilateral pre-pass. */
    var available = false
        private set

    private var edgeBlur: Pass? = null
    private var spotLift: Pass? = null
    private var ringBlur: Pass? = null
    private var smoothBlend: Pass? = null
    private var teeth: Pass? = null
    private var details: Pass? = null
    private var clarity: Pass? = null
    private var makeup: Pass? = null
    private var blur9: Pass? = null

    // The reshape warp needs ES3 (texelFetch on a float ops texture).
    private var warp: Pass? = null
    private val reshaper = ReshapeWarper()
    private var opsTexture = 0
    private val opsBuffer =
        java.nio.ByteBuffer
            .allocateDirect(ReshapeWarper.MAX_OPS * 4 * 2 * 4)
            .order(java.nio.ByteOrder.nativeOrder())
            .asFloatBuffer()

    // 0..4 full-size scratch targets (the deepest chain, see applySkin);
    // 5..6 quarter-size, for the shadow fill's low-pass.
    private val scratch = arrayOfNulls<Target>(7)

    // Drawn on the face thread (FaceMaskPreparer); only uploaded here.
    private val masks = MaskTextures()

    init {
        try {
            edgeBlur = Pass(EDGE_BLUR)
            spotLift = Pass(SPOT_LIFT)
            ringBlur = Pass(RING_BLUR)
            smoothBlend = Pass(SMOOTH_BLEND)
            teeth = Pass(TEETH)
            details = Pass(DETAILS)
            clarity = Pass(CLARITY)
            makeup = Pass(MAKEUP)
            blur9 = Pass(BLUR9)
            available = true
        } catch (e: Exception) {
            Log.e(TAG, "Engine effects unavailable", e)
        }
        if (available && isEs3) {
            try {
                warp = Pass(WARP, vertexSource = VERTEX_300)
            } catch (e: Exception) {
                Log.e(TAG, "Reshape warp unavailable", e)
            }
        }
    }

    /**
     * Uploads a mask set drawn on the face thread (GL thread; the caller
     * releases [prepared] afterwards).
     */
    fun upload(prepared: PreparedFaceMasks) {
        if (available) masks.upload(prepared)
    }

    /**
     * Runs the active engine effects over [sourceTexture] (a [width] x
     * [height] upright frame target) and returns the texture holding the
     * result ([sourceTexture] itself when nothing ran). [points] are
     * normalized (0..1, y down) landmarks over the frame (they drive the
     * reshape warp; the masks are the last set handed to [upload]);
     * [chainIntensity] is the merged skin smoothing.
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
            result = applySkin(result, width, height, interocular, chainIntensity) ?: result
        }
        result = applyRetouch(result, width, height, params, interocular)
        result = applyMakeup(result, width, height, params, colors)
        result = applyWarp(result, width, height, params, points, yaw)
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        return result
    }

    /** The reshape sliders as a per-pixel liquify (inverse mapping), ES3 only. */
    private fun applyWarp(
        source: Int,
        width: Int,
        height: Int,
        params: Map<String, Float>,
        points: FloatArray,
        yaw: Float,
    ): Int {
        val warp = warp ?: return source
        val plan = reshaper.plan(params, points, width, height, yaw) ?: return source

        GLES20.glActiveTexture(GLES20.GL_TEXTURE7)
        if (opsTexture == 0) {
            // Float textures are not filterable in ES 3.0: NEAREST, fetched
            // exactly with texelFetch.
            val ids = IntArray(1)
            GLES20.glGenTextures(1, ids, 0)
            opsTexture = ids[0]
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, opsTexture)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_NEAREST)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_NEAREST)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        } else {
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, opsTexture)
        }
        opsBuffer.clear()
        opsBuffer.put(plan.data)
        opsBuffer.rewind()
        android.opengl.GLES30.glTexImage2D(
            GLES20.GL_TEXTURE_2D, 0, android.opengl.GLES30.GL_RGBA32F,
            ReshapeWarper.MAX_OPS, 2, 0, GLES20.GL_RGBA, GLES20.GL_FLOAT, opsBuffer,
        )

        val out = passTarget(width, height, avoid = source)
        out.bind()
        warp.draw(quad) {
            it.texture("uSrc", 0, source)
            it.texture("uOps", 1, opsTexture)
            it.int1("uCount", plan.count)
            it.vec2("uSize", width.toFloat(), height.toFloat())
            it.vec4("uArea", plan.area[0], plan.area[1], plan.area[2], plan.area[3])
        }
        return out.texture
    }

    /** Teeth whitening, bright eyes, dark circles, smile lines and clarity. */
    private fun applyRetouch(
        source: Int,
        width: Int,
        height: Int,
        params: Map<String, Float>,
        interocular: Float,
    ): Int {
        val teeth = teeth ?: return source
        val details = details ?: return source
        val clarity = clarity ?: return source
        var result = source

        val teethValue = params["mouth.white_teeth"] ?: 0f
        if (teethValue > 1e-3f && masks.teeth != 0) {
            val out = passTarget(width, height, avoid = result)
            out.bind()
            teeth.draw(quad) {
                it.texture("uSrc", 0, result)
                it.texture("uMask", 1, masks.teeth)
                it.float1("uIntensity", teethValue.coerceIn(0f, 1f))
            }
            result = out.texture
        }

        val bright = params["eye.bright"] ?: 0f
        val smile = params["skin.smile_lines"] ?: 0f
        val circles = params["eye.dark_circles"] ?: 0f
        if (maxOf(bright, smile, circles) > 1e-3f && masks.details != 0) {
            // Low frequencies for the shadow fill, like the engine (15% of
            // the interocular distance), blurred at quarter size.
            val low = lowPass(result, width, height, interocular * 0.15f)
            val eyeStep = max(1f, interocular * 0.02f)
            val out = passTarget(width, height, avoid = result)
            out.bind()
            details.draw(quad) {
                it.texture("uSrc", 0, result)
                it.texture("uLow", 1, low)
                it.texture("uMask", 2, masks.details)
                it.vec2("uEyeStep", eyeStep / width, eyeStep / height)
                it.vec2("uTexel", 1f / width, 1f / height)
            }
            result = out.texture
        }

        val clarityValue = params["skin.clarity"] ?: 0f
        if (clarityValue > 1e-3f && masks.face != 0) {
            val step = max(1f, interocular * 0.02f)
            val out = passTarget(width, height, avoid = result)
            out.bind()
            clarity.draw(quad) {
                it.texture("uSrc", 0, result)
                it.texture("uFace", 1, masks.face)
                it.float1("uIntensity", clarityValue.coerceIn(0f, 1f))
                it.vec2("uStep", step / width, step / height)
            }
            result = out.texture
        }
        return result
    }

    /**
     * The seven makeup layers in one pass: color x multiply/screen x coverage,
     * with each layer's share of flat color mixed in.
     */
    private fun applyMakeup(
        source: Int,
        width: Int,
        height: Int,
        params: Map<String, Float>,
        colors: Map<String, Int>,
    ): Int {
        val makeup = makeup ?: return source
        if (!MakeupLayers.active(params) || masks.makeupA == 0) return source
        val out = passTarget(width, height, avoid = source)
        out.bind()
        makeup.draw(quad) {
            it.texture("uSrc", 0, source)
            it.texture("uMaskA", 1, masks.makeupA)
            it.texture("uMaskB", 2, masks.makeupB)
            it.texture("uMaskC", 3, masks.makeupC)
            MakeupLayers.LAYERS.forEachIndexed { i, layer ->
                val value = (params[layer.key] ?: 0f).coerceIn(0f, 1f)
                val rgb = colors[layer.key] ?: layer.defaultColor
                it.vec3(
                    "uColor[$i]",
                    ((rgb shr 16) and 0xFF) / 255f,
                    ((rgb shr 8) and 0xFF) / 255f,
                    (rgb and 0xFF) / 255f,
                )
                it.float1("uOpacity[$i]", value * layer.maxOpacity)
                it.float1("uTint[$i]", layer.tint)
            }
        }
        return out.texture
    }

    /** [source] blurred by [radius] pixels at quarter size; returns the texture. */
    private fun lowPass(
        source: Int,
        width: Int,
        height: Int,
        radius: Float,
    ): Int {
        val blur9 = blur9 ?: return source
        val w = (width / 4).coerceAtLeast(1)
        val h = (height / 4).coerceAtLeast(1)
        val a = target(5, w, h)
        val b = target(6, w, h)
        val spread = max(1f, radius / 4f / 2.6f)
        a.bind()
        blur9.draw(quad) {
            it.texture("uSrc", 0, source)
            it.vec2("uStep", 0f, 0f)
        }
        for ((from, to, step) in listOf(
            Triple(a, b, floatArrayOf(spread / w, 0f)),
            Triple(b, a, floatArrayOf(0f, spread / h)),
        )) {
            to.bind()
            blur9.draw(quad) {
                it.texture("uSrc", 0, from.texture)
                it.vec2("uStep", step[0], step[1])
            }
        }
        return a.texture
    }

    /** A full-size target that is not [avoid], for ping-pong passes. */
    private fun passTarget(
        width: Int,
        height: Int,
        avoid: Int,
    ): Target {
        val first = target(1, width, height)
        if (first.texture != avoid) return first
        return target(2, width, height)
    }

    /**
     * The beauty_engine skin-retouch chain (edge-preserving blur, spot lift,
     * two ring blurs, frequency-separation blend), masked to the facial skin.
     */
    private fun applySkin(
        source: Int,
        width: Int,
        height: Int,
        interocular: Float,
        intensity: Float,
    ): Int? {
        val edgeBlur = edgeBlur ?: return null
        val spotLift = spotLift ?: return null
        val ringBlur = ringBlur ?: return null
        val smoothBlend = smoothBlend ?: return null
        val mask = masks.skin.takeIf { it != 0 } ?: return null

        val stepPx = min(max(interocular * 0.028f, 1f), 12f)
        val radiusPx = min(max(interocular * 0.12f, 3f), 60f)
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
        masks.release()
        if (opsTexture != 0) {
            GLES20.glDeleteTextures(1, intArrayOf(opsTexture), 0)
            opsTexture = 0
        }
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
        vertexSource: String = VERTEX,
    ) {
        private val id = Programs.link(vertexSource, fragmentSource)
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

        fun int1(
            name: String,
            value: Int,
        ) = GLES20.glUniform1i(GLES20.glGetUniformLocation(id, name), value)

        fun vec2(
            name: String,
            x: Float,
            y: Float,
        ) = GLES20.glUniform2f(GLES20.glGetUniformLocation(id, name), x, y)

        fun vec3(
            name: String,
            x: Float,
            y: Float,
            z: Float,
        ) = GLES20.glUniform3f(GLES20.glGetUniformLocation(id, name), x, y, z)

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
     * The face mask textures, filled from the bitmaps FaceMaskPreparer drew
     * on the face thread: only the upload (texImage2D) happens here, and only
     * when GlRenderer hands over a new set. A kind that was never uploaded
     * stays 0 and its pass is skipped.
     */
    private class MaskTextures {
        var makeupA = 0
            private set
        var makeupB = 0
            private set
        var makeupC = 0
            private set
        var teeth = 0
            private set
        var details = 0
            private set
        var face = 0
            private set
        var skin = 0
            private set

        fun upload(masks: PreparedFaceMasks) {
            GLES20.glActiveTexture(GLES20.GL_TEXTURE7)
            masks.makeup?.takeIf { masks.makeupDrawn }?.let { bitmaps ->
                makeupA = upload(makeupA, bitmaps[0])
                makeupB = upload(makeupB, bitmaps[1])
                makeupC = upload(makeupC, bitmaps[2])
            }
            masks.teeth?.takeIf { masks.teethDrawn }?.let { teeth = upload(teeth, it) }
            masks.details?.takeIf { masks.detailsDrawn }?.let { details = upload(details, it) }
            masks.face?.takeIf { masks.faceDrawn }?.let { face = upload(face, it) }
            masks.skin?.takeIf { masks.skinDrawn }?.let { skin = upload(skin, it) }
        }

        private fun upload(
            texture: Int,
            bitmap: Bitmap,
        ): Int {
            val id = if (texture == 0) GlRenderer.createTexture(GLES20.GL_TEXTURE_2D) else texture
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, id)
            GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, bitmap, 0)
            return id
        }

        fun release() {
            val ids = intArrayOf(makeupA, makeupB, makeupC, teeth, details, face, skin).filter { it != 0 }
            if (ids.isNotEmpty()) GLES20.glDeleteTextures(ids.size, ids.toIntArray(), 0)
            makeupA = 0
            makeupB = 0
            makeupC = 0
            teeth = 0
            details = 0
            face = 0
            skin = 0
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
                float extra = uIntensity < 0.6 ? 0.3 : 0.3 + (uIntensity - 0.6) * 1.5;
                even = mix(even, r2, extra * area);
                float amount = uIntensity < 0.6 ? uIntensity / 0.6 : 1.0;
                vec3 smoothed = mix(src, even, area);
                gl_FragColor = vec4(mix(src, smoothed, amount), 1.0);
            }
        """

        // Teeth whitening (port of teeth.frag): inside the teeth mask,
        // remove yellow saturation and add a bit of value.
        private const val TEETH = """
            precision highp float;
            varying vec2 vUv;
            uniform sampler2D uSrc;
            uniform sampler2D uMask;
            uniform float uIntensity;
            vec3 rgb2hsv(vec3 c) {
                vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
                vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
                vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
                float d = q.x - min(q.w, q.y);
                return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x);
            }
            vec3 hsv2rgb(vec3 c) {
                vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
                return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
            }
            void main() {
                vec3 c = texture2D(uSrc, vec2(vUv.x, 1.0 - vUv.y)).rgb;
                float mask = texture2D(uMask, vUv).r * uIntensity;
                if (mask < 0.001) {
                    gl_FragColor = vec4(c, 1.0);
                    return;
                }
                vec3 hsv = rgb2hsv(c);
                float hueDeg = hsv.x * 360.0;
                float yellow = smoothstep(15.0, 30.0, hueDeg) * (1.0 - smoothstep(70.0, 90.0, hueDeg));
                float bright = smoothstep(0.25, 0.45, hsv.z);
                float w = clamp(mask * 1.4, 0.0, 1.0) * bright;
                hsv.y *= 1.0 - yellow * w;
                hsv.z = min(1.0, hsv.z * (1.0 + 0.22 * w));
                gl_FragColor = vec4(hsv2rgb(hsv), 1.0);
            }
        """

        // Bright eye + shadow lightening (port of details.frag). Mask
        // channels: R = eyes x bright, G = folds x smile lines, B =
        // under-eye x dark circles.
        private const val DETAILS = """
            precision highp float;
            varying vec2 vUv;
            uniform sampler2D uSrc;
            uniform sampler2D uLow;
            uniform sampler2D uMask;
            uniform vec2 uEyeStep;
            uniform vec2 uTexel;
            vec3 frame(vec2 uv) { return texture2D(uSrc, vec2(uv.x, 1.0 - uv.y)).rgb; }
            vec3 lift(vec3 x) { return x + 0.45 * x * (1.0 - x); }
            void main() {
                vec3 c = frame(vUv);
                vec4 m = texture2D(uMask, vUv);
                vec3 outc = c;

                if (m.r > 0.001) {
                    vec3 box = vec3(0.0);
                    for (int y = -2; y <= 2; y++) {
                        for (int x = -2; x <= 2; x++) {
                            box += frame(vUv + vec2(float(x), float(y)) * uEyeStep);
                        }
                    }
                    box /= 25.0;
                    vec3 sharp = max(c, box + 3.0 * (c - box)) * 1.12;
                    outc = mix(outc, clamp(sharp, 0.0, 1.0), m.r * 0.8);
                }

                float shadow = max(m.g, m.b);
                if (shadow > 0.001) {
                    vec3 lowc = texture2D(uLow, vec2(vUv.x, 1.0 - vUv.y)).rgb;
                    vec3 near = 0.25
                        * (frame(vUv + vec2(uTexel.x, 0.0))
                            + frame(vUv - vec2(uTexel.x, 0.0))
                            + frame(vUv + vec2(0.0, uTexel.y))
                            + frame(vUv - vec2(0.0, uTexel.y)));
                    vec3 filled = lift(max(lowc, c)) + (c - near);
                    filled = max(filled, c);
                    outc = mix(outc, clamp(filled, 0.0, 1.0), clamp(1.25 * shadow, 0.0, 1.0));
                }
                gl_FragColor = vec4(outc, 1.0);
            }
        """

        // Clarity (port of clarity.frag): luma unsharp mask with log
        // compression and a noise gate, weaker on facial skin (mask G).
        private const val CLARITY = """
            precision highp float;
            varying vec2 vUv;
            uniform sampler2D uSrc;
            uniform sampler2D uFace;
            uniform float uIntensity;
            uniform vec2 uStep;
            float g(vec2 uv) { return texture2D(uSrc, vec2(uv.x, 1.0 - uv.y)).g; }
            void main() {
                vec3 c = texture2D(uSrc, vec2(vUv.x, 1.0 - vUv.y)).rgb;
                float cg = c.g;
                float b = 0.16
                        * (g(vUv + vec2(-uStep.x, -uStep.y)) + g(vUv + vec2(uStep.x, -uStep.y))
                            + g(vUv + vec2(-uStep.x, uStep.y)) + g(vUv + vec2(uStep.x, uStep.y)))
                    + 0.08
                        * (g(vUv + vec2(-uStep.x, 0.0)) + g(vUv + vec2(uStep.x, 0.0))
                            + g(vUv + vec2(0.0, -uStep.y)) + g(vUv + vec2(0.0, uStep.y)))
                    + 0.04 * cg;
                float d = cg - b;
                float gain = 2.5 * log(1.0 + 85.0 * abs(d)) / 85.0 * sign(d);
                float detail = abs(d) < 2.5 / 255.0 ? 0.3 * gain : gain;
                vec3 sharp = clamp(c + 1.7 * detail, 0.0, 1.0);
                float faceWeight = texture2D(uFace, vUv).g;
                gl_FragColor = vec4(mix(c, sharp, uIntensity * (1.0 - 0.4 * faceWeight)), 1.0);
            }
        """

        // The seven makeup layers in one pass: each coverage channel blends
        // its color over the base (multiply, or screen for the highlight)
        // weighted by coverage x opacity. Mask A = lips, blush, eyeshadow;
        // B = eyeliner, brows, contour; C = highlight.
        private const val MAKEUP = """
            precision highp float;
            varying vec2 vUv;
            uniform sampler2D uSrc;
            uniform sampler2D uMaskA;
            uniform sampler2D uMaskB;
            uniform sampler2D uMaskC;
            uniform vec3 uColor[7];
            uniform float uOpacity[7];
            uniform float uTint[7];
            void main() {
                vec3 c = texture2D(uSrc, vec2(vUv.x, 1.0 - vUv.y)).rgb;
                vec3 a = texture2D(uMaskA, vUv).rgb;
                vec3 b = texture2D(uMaskB, vUv).rgb;
                float h = texture2D(uMaskC, vUv).r;
                c = mix(c, mix(c * uColor[0], uColor[0], uTint[0]), a.r * uOpacity[0]);
                c = mix(c, mix(c * uColor[1], uColor[1], uTint[1]), a.g * uOpacity[1]);
                c = mix(c, mix(c * uColor[2], uColor[2], uTint[2]), a.b * uOpacity[2]);
                c = mix(c, mix(c * uColor[3], uColor[3], uTint[3]), b.r * uOpacity[3]);
                c = mix(c, mix(c * uColor[4], uColor[4], uTint[4]), b.g * uOpacity[4]);
                c = mix(c, mix(c * uColor[5], uColor[5], uTint[5]), b.b * uOpacity[5]);
                c = mix(c, 1.0 - (1.0 - c) * (1.0 - uColor[6]), h * uOpacity[6]);
                gl_FragColor = vec4(c, 1.0);
            }
        """

        // ES3 variants for the warp pass, which fetches the resolved ops
        // from a float texture: row 0 = (type, w, r, chainValue), row 1 =
        // (s.x, s.y, e.x, e.y), in y-down pixels.
        private const val VERTEX_300 = """#version 300 es
            in vec4 aPosition;
            in vec2 aTexCoord;
            out vec2 vUv;
            void main() {
                gl_Position = aPosition;
                vUv = aTexCoord;
            }
        """

        // GPU liquify (port of warpFace): evaluates the resolved warp ops
        // per pixel (inverse mapping) and samples the source. Ops are
        // grouped in chains (one per slider): inside a chain ops apply in
        // sequence; chains add their displacement scaled by the slider.
        private const val WARP = """#version 300 es
            precision highp float;
            in vec2 vUv;
            out vec4 fragColor;
            uniform sampler2D uSrc;
            uniform sampler2D uOps;
            uniform int uCount;
            uniform vec2 uSize;
            uniform vec4 uArea;
            vec4 srcAt(vec2 px) {
                vec2 uv = px / uSize;
                return texture(uSrc, vec2(uv.x, 1.0 - uv.y));
            }
            vec2 applyOp(vec2 x, vec4 a, vec4 b) {
                vec2 s = b.xy, e = b.zw;
                float w = a.y, r = a.z;
                if (a.x < 0.5) {  // stretch
                    float f = clamp(1.0 - distance(x, s) / r, 0.0, 1.0);
                    return x - (e - s) * (f * w);
                } else if (a.x < 1.5) {  // enlarge
                    float f = clamp(1.0 - distance(x, e) / (1.2 * r), 0.0, 1.0);
                    return e + (x - e) * (1.0 - w * f);
                }
                float d = distance(x, e);  // narrow
                float k = clamp(1.0 - w * (1.0 - (d / r) * (d / r)), 1e-4, 1.0);
                return e + (x - e) / k;
            }
            void main() {
                vec2 x = vUv * uSize;  // y-down pixels, like the landmarks
                vec2 size = uArea.zw - uArea.xy;
                vec2 u = (x - uArea.xy) / size;
                float edge = min(min(u.x, 1.0 - u.x), min(u.y, 1.0 - u.y));
                if (edge <= 0.0) {
                    fragColor = srcAt(x);
                    return;
                }
                vec2 total = vec2(0.0);
                vec2 y = x;
                float value = 0.0;
                for (int i = 0; i < 96; i++) {
                    if (i >= uCount) break;
                    vec4 a = texelFetch(uOps, ivec2(i, 0), 0);
                    vec4 b = texelFetch(uOps, ivec2(i, 1), 0);
                    if (a.w != 0.0) {  // new chain: flush the previous one
                        total += (y - x) * value;
                        y = x;
                        value = a.w;
                    }
                    y = applyOp(y, a, b);
                }
                total += (y - x) * value;
                float pin = smoothstep(0.0, 0.12, edge);
                fragColor = srcAt(x + total * pin);
            }
        """

        // 9-tap Gaussian over a frame-convention texture; uStep (0,0) is a
        // plain downsampling copy.
        private const val BLUR9 = """
            precision mediump float;
            varying vec2 vUv;
            uniform sampler2D uSrc;
            uniform vec2 uStep;
            void main() {
                vec2 uv = vec2(vUv.x, 1.0 - vUv.y);
                vec4 sum = texture2D(uSrc, uv) * 0.2270270270;
                sum += texture2D(uSrc, uv + uStep * 1.3846153846) * 0.3162162162;
                sum += texture2D(uSrc, uv - uStep * 1.3846153846) * 0.3162162162;
                sum += texture2D(uSrc, uv + uStep * 3.2307692308) * 0.0702702703;
                sum += texture2D(uSrc, uv - uStep * 3.2307692308) * 0.0702702703;
                gl_FragColor = sum;
            }
        """
    }
}

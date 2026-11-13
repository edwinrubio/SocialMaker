package com.edwinrubio.bg_camera

import android.opengl.GLES20
import java.nio.FloatBuffer

/**
 * Shaders. Texture units: 0 = camera (external OES, or the beautified frame
 * as a 2D texture for the `*Tex` variants), 1 = mask, 2 = background,
 * 3 = blur source.
 */
class Programs {
    val passthrough = Program(passthrough(OES))
    val compositeImage = Program(composite(backgroundSampler = "sampler2D", cameraSampler = OES))
    val compositeVideo = Program(composite(backgroundSampler = OES, cameraSampler = OES))

    // The same, sampling the camera from a framebuffer texture (the beauty pre-pass).
    val passthroughTex = Program(passthrough(TEX))
    val compositeImageTex = Program(composite(backgroundSampler = "sampler2D", cameraSampler = TEX))
    val compositeVideoTex = Program(composite(backgroundSampler = OES, cameraSampler = TEX))
    val pipTex = Program(pip(TEX))

    /**
     * Edge-preserving skin smoothing and tone lift of the camera; set
     * [Program.texelStep], [Program.texelStepY], [Program.smoothing] and
     * [Program.brightness].
     */
    val beauty = Program(BEAUTY_FRAGMENT)

    /** One pass of a separable Gaussian blur; set [Program.texelStep] per direction. */
    val blur = Program(BLUR_FRAGMENT)

    /**
     * Second camera as a rounded window; set [Program.pipSize]. The composite
     * programs draw a window too when it is set, and the whole frame at 1×1.
     */
    val pip = Program(pip(OES))

    /** [program]'s variant that samples the camera from a 2D texture. */
    fun cameraFromTexture(program: Program): Program {
        val variant =
            when (program) {
                passthrough -> passthroughTex
                compositeImage -> compositeImageTex
                compositeVideo -> compositeVideoTex
                pip -> pipTex
                else -> program
            }
        variant.backgroundScale = program.backgroundScale
        variant.maskFlipX = program.maskFlipX
        return variant
    }

    class Program(
        fragmentSource: String,
    ) {
        private val id = link(VERTEX, fragmentSource)
        private val position = GLES20.glGetAttribLocation(id, "aPosition")
        private val texCoord = GLES20.glGetAttribLocation(id, "aTexCoord")
        private val cameraScaleLocation = GLES20.glGetUniformLocation(id, "uCameraScale")
        private val cameraMatrixLocation = GLES20.glGetUniformLocation(id, "uCameraMatrix")
        private val backgroundScaleLocation = GLES20.glGetUniformLocation(id, "uBackgroundScale")
        private val backgroundMatrixLocation = GLES20.glGetUniformLocation(id, "uBackgroundMatrix")
        private val texelStepLocation = GLES20.glGetUniformLocation(id, "uTexelStep")
        private val pipSizeLocation = GLES20.glGetUniformLocation(id, "uPipSize")
        private val texelStepYLocation = GLES20.glGetUniformLocation(id, "uTexelStepY")
        private val smoothingLocation = GLES20.glGetUniformLocation(id, "uSmoothing")
        private val brightnessLocation = GLES20.glGetUniformLocation(id, "uBrightness")
        private val maskFlipXLocation = GLES20.glGetUniformLocation(id, "uMaskFlipX")

        var backgroundScale = floatArrayOf(1f, 1f)
        var texelStep = floatArrayOf(0f, 0f)

        /** Second sampling axis, for shaders that sample around a point. */
        var texelStepY = floatArrayOf(0f, 0f)
        var smoothing = 0f
        var brightness = 0f

        /** 1 flips the mask horizontally (the camera is drawn mirrored), 0 doesn't. */
        var maskFlipX = 0f

        /** Window size in pixels. */
        var pipSize = floatArrayOf(1f, 1f)

        fun use(
            quad: FloatBuffer,
            cameraScale: FloatArray,
            cameraMatrix: FloatArray,
            backgroundMatrix: FloatArray,
        ) {
            GLES20.glUseProgram(id)
            quad.position(0)
            GLES20.glVertexAttribPointer(position, 2, GLES20.GL_FLOAT, false, 16, quad)
            GLES20.glEnableVertexAttribArray(position)
            quad.position(2)
            GLES20.glVertexAttribPointer(texCoord, 2, GLES20.GL_FLOAT, false, 16, quad)
            GLES20.glEnableVertexAttribArray(texCoord)

            GLES20.glUniform2fv(cameraScaleLocation, 1, cameraScale, 0)
            GLES20.glUniformMatrix4fv(cameraMatrixLocation, 1, false, cameraMatrix, 0)
            GLES20.glUniform2fv(backgroundScaleLocation, 1, backgroundScale, 0)
            GLES20.glUniformMatrix4fv(backgroundMatrixLocation, 1, false, backgroundMatrix, 0)
            GLES20.glUniform2fv(texelStepLocation, 1, texelStep, 0)
            GLES20.glUniform2fv(pipSizeLocation, 1, pipSize, 0)
            GLES20.glUniform2fv(texelStepYLocation, 1, texelStepY, 0)
            GLES20.glUniform1f(smoothingLocation, smoothing)
            GLES20.glUniform1f(brightnessLocation, brightness)
            GLES20.glUniform1f(maskFlipXLocation, maskFlipX)
            GLES20.glUniform1i(GLES20.glGetUniformLocation(id, "uCamera"), 0)
            GLES20.glUniform1i(GLES20.glGetUniformLocation(id, "uMask"), 1)
            GLES20.glUniform1i(GLES20.glGetUniformLocation(id, "uBackground"), 2)
            GLES20.glUniform1i(GLES20.glGetUniformLocation(id, "uSource"), 3)
        }
    }

    internal companion object {
        const val OES = "samplerExternalOES"
        const val TEX = "sampler2D"

        const val VERTEX = """
            attribute vec4 aPosition;
            attribute vec2 aTexCoord;
            uniform vec2 uCameraScale;
            uniform mat4 uCameraMatrix;
            uniform vec2 uBackgroundScale;
            uniform mat4 uBackgroundMatrix;
            varying vec2 vCameraUv;
            varying vec2 vMaskUv;
            varying vec2 vBackgroundUv;
            varying vec2 vQuadUv;
            void main() {
                gl_Position = aPosition;
                vQuadUv = aTexCoord;
                // Upright (portrait) coordinates of the camera frame, aspect-filled.
                vMaskUv = (aTexCoord - 0.5) * uCameraScale + 0.5;
                // The camera texture is in sensor orientation.
                vCameraUv = (uCameraMatrix * vec4(vMaskUv, 0.0, 1.0)).xy;
                vec2 backgroundUv = (aTexCoord - 0.5) * uBackgroundScale + 0.5;
                vBackgroundUv = (uBackgroundMatrix * vec4(backgroundUv, 0.0, 1.0)).xy;
            }
        """

        fun passthrough(cameraSampler: String) =
            """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 vCameraUv;
            uniform $cameraSampler uCamera;
            void main() {
                gl_FragColor = texture2D(uCamera, vCameraUv);
            }
            """

        // Soft threshold on the person confidence avoids a hard, flickering edge.
        // The mask covers exactly what the frame (or window) shows, so it is
        // sampled at the quad's coordinates, flipped horizontally when the
        // camera is drawn mirrored (the mask itself never is).
        // With a window size set (uPipSize above 1 px) it is drawn as the
        // rounded picture-in-picture window, like PIP_FRAGMENT.
        fun composite(
            backgroundSampler: String,
            cameraSampler: String,
        ) =
            """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 vCameraUv;
            varying vec2 vBackgroundUv;
            varying vec2 vQuadUv;
            uniform $cameraSampler uCamera;
            uniform sampler2D uMask;
            uniform $backgroundSampler uBackground;
            uniform vec2 uPipSize;
            uniform float uMaskFlipX;
            void main() {
                if (uPipSize.x > 1.0) {
                    float radius = uPipSize.x * 0.1;
                    vec2 q = abs(vQuadUv * uPipSize - uPipSize * 0.5) - (uPipSize * 0.5 - radius);
                    if (length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius > 0.0) discard;
                }
                vec2 maskUv = vec2(mix(vQuadUv.x, 1.0 - vQuadUv.x, uMaskFlipX), vQuadUv.y);
                float person = smoothstep(0.3, 0.7, texture2D(uMask, maskUv).r);
                vec4 camera = texture2D(uCamera, vCameraUv);
                vec4 background = texture2D(uBackground, vBackgroundUv);
                gl_FragColor = mix(background, camera, person);
            }
            """

        // Rounded-rectangle signed distance (negative inside), in pixels.
        fun pip(cameraSampler: String) =
            """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 vCameraUv;
            varying vec2 vQuadUv;
            uniform $cameraSampler uCamera;
            uniform vec2 uPipSize;
            void main() {
                float radius = uPipSize.x * 0.1;
                vec2 q = abs(vQuadUv * uPipSize - uPipSize * 0.5) - (uPipSize * 0.5 - radius);
                float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
                if (d > 0.0) discard;
                gl_FragColor = texture2D(uCamera, vCameraUv);
            }
            """

        // Approximate bilateral filter in one pass: 13 taps (a 3x3 ring
        // `spread` texels out plus four axial taps twice as far), each
        // weighted by how close its color is to the center's, so skin is
        // smoothed while edges (eyes, hair, the outline) stay sharp. Stronger
        // smoothing widens the ring (2 to 4 texels) and tolerates bigger color
        // differences. uTexelStep/uTexelStepY are one output texel along the
        // upright x/y axes, in camera texture coordinates (the camera is
        // sampled rotated). Then a gamma lift plus a small gain brightens the
        // image.
        const val BEAUTY_FRAGMENT = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 vCameraUv;
            uniform samplerExternalOES uCamera;
            uniform vec2 uTexelStep;
            uniform vec2 uTexelStepY;
            uniform float uSmoothing;
            uniform float uBrightness;
            // 1 / (2 sigma^2): a color sigma of ~0.09 at no smoothing and
            // ~0.13 at full smoothing. Set in main().
            float colorFalloff;
            vec3 sum;
            float total;
            void tap(vec3 center, vec2 offset) {
                vec3 color = texture2D(uCamera, vCameraUv + offset).rgb;
                vec3 d = color - center;
                float weight = exp(-dot(d, d) * colorFalloff);
                sum += color * weight;
                total += weight;
            }
            void main() {
                vec3 center = texture2D(uCamera, vCameraUv).rgb;
                colorFalloff = mix(60.0, 28.0, uSmoothing);
                sum = center;
                total = 1.0;
                float spread = 2.0 + 2.0 * uSmoothing;
                vec2 x = uTexelStep * spread;
                vec2 y = uTexelStepY * spread;
                tap(center, -x - y);
                tap(center, -y);
                tap(center, x - y);
                tap(center, -x);
                tap(center, x);
                tap(center, -x + y);
                tap(center, y);
                tap(center, x + y);
                tap(center, -2.0 * x);
                tap(center, 2.0 * x);
                tap(center, -2.0 * y);
                tap(center, 2.0 * y);
                vec3 color = mix(center, sum / total, uSmoothing);
                color = pow(color, vec3(1.0 - 0.20 * uBrightness));
                color = min(color * (1.0 + 0.10 * uBrightness), 1.0);
                gl_FragColor = vec4(color, 1.0);
            }
        """

        // 9-tap Gaussian; the source is a framebuffer texture (bottom-left origin).
        const val BLUR_FRAGMENT = """
            precision mediump float;
            varying vec2 vMaskUv;
            uniform sampler2D uSource;
            uniform vec2 uTexelStep;
            void main() {
                vec2 uv = vec2(vMaskUv.x, 1.0 - vMaskUv.y);
                vec4 sum = texture2D(uSource, uv) * 0.2270270270;
                sum += texture2D(uSource, uv + uTexelStep * 1.3846153846) * 0.3162162162;
                sum += texture2D(uSource, uv - uTexelStep * 1.3846153846) * 0.3162162162;
                sum += texture2D(uSource, uv + uTexelStep * 3.2307692308) * 0.0702702703;
                sum += texture2D(uSource, uv - uTexelStep * 3.2307692308) * 0.0702702703;
                gl_FragColor = sum;
            }
        """

        fun link(
            vertexSource: String,
            fragmentSource: String,
        ): Int {
            val program = GLES20.glCreateProgram()
            GLES20.glAttachShader(program, compile(GLES20.GL_VERTEX_SHADER, vertexSource))
            GLES20.glAttachShader(program, compile(GLES20.GL_FRAGMENT_SHADER, fragmentSource))
            GLES20.glLinkProgram(program)
            val status = IntArray(1)
            GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, status, 0)
            check(status[0] == GLES20.GL_TRUE) { "Program link failed: ${GLES20.glGetProgramInfoLog(program)}" }
            return program
        }

        fun compile(
            type: Int,
            source: String,
        ): Int {
            val shader = GLES20.glCreateShader(type)
            // #extension must be the first statement, so drop the raw-string indent.
            GLES20.glShaderSource(shader, source.trimIndent())
            GLES20.glCompileShader(shader)
            val status = IntArray(1)
            GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, status, 0)
            check(status[0] == GLES20.GL_TRUE) { "Shader compile failed: ${GLES20.glGetShaderInfoLog(shader)}" }
            return shader
        }
    }
}

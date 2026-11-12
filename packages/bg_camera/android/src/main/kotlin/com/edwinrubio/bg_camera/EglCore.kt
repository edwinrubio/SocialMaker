package com.edwinrubio.bg_camera

import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.view.Surface

/**
 * Minimal EGL setup for an OpenGL ES 3 (falling back to ES 2) context that can
 * render into encoder surfaces. ES 3 adds `texelFetch` and float textures,
 * which the reshape warp needs; everything else runs on both.
 */
class EglCore {
    private val display: EGLDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    private val config: EGLConfig
    private val context: EGLContext
    private val pbuffer: EGLSurface

    /** Whether the context is OpenGL ES 3. */
    val isEs3: Boolean

    init {
        val version = IntArray(2)
        check(EGL14.eglInitialize(display, version, 0, version, 1)) { "eglInitialize failed" }

        fun chooseConfig(renderableType: Int): EGLConfig? {
            val attributes =
                intArrayOf(
                    EGL14.EGL_RED_SIZE, 8,
                    EGL14.EGL_GREEN_SIZE, 8,
                    EGL14.EGL_BLUE_SIZE, 8,
                    EGL14.EGL_ALPHA_SIZE, 8,
                    EGL14.EGL_RENDERABLE_TYPE, renderableType,
                    EGLExt.EGL_RECORDABLE_ANDROID, 1,
                    EGL14.EGL_NONE,
                )
            val configs = arrayOfNulls<EGLConfig>(1)
            val count = IntArray(1)
            if (!EGL14.eglChooseConfig(display, attributes, 0, configs, 0, 1, count, 0)) return null
            return if (count[0] > 0) configs[0] else null
        }

        fun createContext(
            config: EGLConfig,
            clientVersion: Int,
        ): EGLContext =
            EGL14.eglCreateContext(
                display,
                config,
                EGL14.EGL_NO_CONTEXT,
                intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, clientVersion, EGL14.EGL_NONE),
                0,
            )

        val es3Config = chooseConfig(EGLExt.EGL_OPENGL_ES3_BIT_KHR)
        val es3Context = es3Config?.let { createContext(it, 3).takeIf { c -> c != EGL14.EGL_NO_CONTEXT } }
        if (es3Config != null && es3Context != null) {
            config = es3Config
            context = es3Context
            isEs3 = true
        } else {
            val es2Config = checkNotNull(chooseConfig(EGL14.EGL_OPENGL_ES2_BIT)) { "No recordable EGL config" }
            config = es2Config
            context = createContext(es2Config, 2)
            isEs3 = false
        }
        check(context != EGL14.EGL_NO_CONTEXT) { "eglCreateContext failed" }

        // Lets the context be current before any window surface exists.
        pbuffer =
            EGL14.eglCreatePbufferSurface(
                display,
                config,
                intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE),
                0,
            )
        makeCurrent(pbuffer)
    }

    fun createWindowSurface(surface: Surface): EGLSurface {
        val eglSurface =
            EGL14.eglCreateWindowSurface(display, config, surface, intArrayOf(EGL14.EGL_NONE), 0)
        check(eglSurface != EGL14.EGL_NO_SURFACE) { "eglCreateWindowSurface failed" }
        return eglSurface
    }

    fun makeCurrent(surface: EGLSurface) {
        check(EGL14.eglMakeCurrent(display, surface, surface, context)) { "eglMakeCurrent failed" }
    }

    fun makePbufferCurrent() = makeCurrent(pbuffer)

    fun swapBuffers(surface: EGLSurface) = EGL14.eglSwapBuffers(display, surface)

    fun setPresentationTime(
        surface: EGLSurface,
        nanos: Long,
    ) = EGLExt.eglPresentationTimeANDROID(display, surface, nanos)

    fun releaseSurface(surface: EGLSurface) {
        makePbufferCurrent()
        EGL14.eglDestroySurface(display, surface)
    }

    fun release() {
        EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        EGL14.eglDestroySurface(display, pbuffer)
        EGL14.eglDestroyContext(display, context)
        EGL14.eglTerminate(display)
    }
}

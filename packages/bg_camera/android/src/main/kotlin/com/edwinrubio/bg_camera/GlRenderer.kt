package com.edwinrubio.bg_camera

import android.content.Context
import android.graphics.Bitmap
import android.graphics.SurfaceTexture
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.GLUtils
import android.opengl.Matrix
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.util.Size
import android.view.Surface
import androidx.camera.core.SurfaceRequest
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

/**
 * Owns the GL thread. The camera streams into an external texture; each new
 * frame is composited over the background with the latest person mask and drawn
 * into the Flutter preview surface and, while recording, the encoder surface.
 *
 * In dual mode a second camera streams into another texture (slot 1 is the
 * front camera, slot 0 the back one) and is drawn as a picture-in-picture
 * window over the main camera's frame.
 */
class GlRenderer(
    private val context: Context,
    private val resolution: OutputResolution,
    private val frameRate: Int,
) {
    private val width = resolution.width
    private val height = resolution.height

    // The on-screen preview never needs more than 1080p, even when recording 4K.
    private val previewScale = minOf(1f, MAX_PREVIEW_HEIGHT.toFloat() / height)
    val previewWidth = (width * previewScale).roundToInt()
    val previewHeight = (height * previewScale).roundToInt()

    private val thread = HandlerThread("bg_camera.gl").apply { start() }
    private val handler = Handler(thread.looper)
    private val glExecutor = Executor { handler.post(it) }
    private val released = AtomicBoolean(false)

    private lateinit var egl: EglCore
    private lateinit var programs: Programs
    private val quad: FloatBuffer =
        ByteBuffer
            .allocateDirect(QUAD.size * 4)
            .order(ByteOrder.nativeOrder())
            .asFloatBuffer()
            .put(QUAD)
            .apply { position(0) }

    private lateinit var streams: Array<CameraStream>
    private var mainSlot = 0
    private var dual = false

    /** Picture-in-picture window: left, top, width, height as fractions of the frame. */
    private val pipRect = floatArrayOf(0.58f, 0.42f, 0.28f, 0.28f)

    // The main camera's texture and maps for the current frame.
    private var cameraTexture = 0
    private val uprightMatrix = FloatArray(16)
    private val scratchMatrix = FloatArray(16)
    private val cameraMatrix = FloatArray(16)
    private val pipMatrix = FloatArray(16)
    // Sampling the beautified main frame and window: both cameras are
    // beautified, each through its own map.
    private val beautyMatrix = FloatArray(16)
    private val beautyPipMatrix = FloatArray(16)
    private val uncropMatrix = FloatArray(16)

    private var maskTexture = 0
    private val maskLock = Any()
    private var pendingMask: ByteBuffer? = null
    private var pendingMaskSize = 0 to 0
    private var pendingMaskDirty = false
    private var pendingMaskAtMs = 0L
    private var hasMask = false
    // When the uploaded mask was segmented (uptime ms); GL thread.
    private var maskAtMs = 0L

    // Reaction mode: the reacted-to video fills the frame (aspect-fit) and
    // the camera moves to the picture-in-picture window.
    private var reactionVideo: ReactionVideo? = null
    private var reactionTexture = 0
    private val reactionTransform = FloatArray(16)
    private val reactionMatrix = FloatArray(16)

    /** The last finished take's reaction playback offset, read by the plugin. */
    @Volatile var lastReactionOffsetMs: Long? = null
        private set

    private var background: Background? = null
    private var backgroundTexture = 0
    private var backgroundImageSize = 0 to 0
    private var videoBackground: VideoBackground? = null
    private val videoTransform = FloatArray(16)
    private val backgroundMatrix = FloatArray(16)
    private var blurTargets: Array<RenderTarget>? = null

    /** Null when off; then the camera is sampled directly, at no extra cost. */
    private var beauty: Beauty? = null

    // The beauty_engine state (GL thread): active sliders, makeup colors and
    // the latest face landmarks over the composited frame.
    private var engineParams: Map<String, Float> = emptyMap()
    private var engineColors: Map<String, Int> = emptyMap()
    private var facePoints: FloatArray? = null
    private var faceYaw = 0f
    private var faceAtMs = 0L
    private val engineActive get() = engineParams.isNotEmpty()

    /**
     * The newest face mask set from the face thread not uploaded yet (GL
     * thread). Uploaded on the next engine draw, or released unused when a
     * newer set replaces it, so the face thread always gets it back.
     */
    private var pendingMasks: PreparedFaceMasks? = null

    // The frame target the masks cover, as last seen by the engine draw.
    private var maskFrameWidth = 0
    private var maskFrameHeight = 0

    /**
     * Which face masks the engine effects need (null: none), read by the face
     * thread before it prepares them. Written on the GL thread only.
     */
    @Volatile var faceMaskSpec: FaceMaskSpec? = null
        private set
    /**
     * The beautified main frame and window. Separate targets: their sizes
     * differ, and one shared target would be recreated twice per frame.
     */
    private var beautyTargetMain: RenderTarget? = null
    private var beautyTargetPip: RenderTarget? = null

    /**
     * Adaptive cap on the engine chain's resolution (GL thread): an index into
     * [ENGINE_SCALES]. When the beauty engine cannot hold 30 fps at the
     * preview size, the beautified main frame and the engine passes run at a
     * smaller target, which the composite samples back up with linear
     * filtering. Recording and photos always use the full size (scale 1).
     */
    private var engineScaleIndex = 0
    private val engineScale get() = ENGINE_SCALES[engineScaleIndex]
    private var fastWindows = 0
    // Per draw-time window: frames that ran the engine, and whether any of
    // them recorded (those draws are not representative of the preview).
    private var windowEngineFrames = 0
    private var windowRecorded = false
    // Set by prepareScene for the frame being drawn.
    private var frameRanEngine = false

    private var previewSurface: EGLSurface? = null
    private var recorder: SegmentRecorder? = null
    private var recorderSurface: EGLSurface? = null

    // The composited-frame tap for the Dart live overlay: a small BGRA copy
    // of what is on screen, throttled.
    @Volatile var onPreviewFrame: ((ByteArray, Int, Int, Long) -> Unit)? = null
    private var framesEnabled = false
    private var lastFrameTapMs = 0L
    private var frameTapTarget: RenderTarget? = null
    private var frameTapPixels: ByteBuffer? = null

    fun setPreviewFrames(enabled: Boolean) =
        handler.post {
            framesEnabled = enabled
            if (!enabled) {
                frameTapTarget?.release()
                frameTapTarget = null
                frameTapPixels = null
            }
        }

    // Creating encoders takes from 0.5 s to seconds, so the next recorder is
    // prepared ahead of time and pressing record only has to start it.
    private val prepareExecutor = Executors.newSingleThreadExecutor()
    private var preparedRecorder: Future<SegmentRecorder>? = null

    // While the app is in the background the video background is paused
    // (GL thread).
    private var backgroundPaused = false

    /**
     * Called on the GL thread after [STALL_FRAMES] failed frames in a row
     * (a camera or surface the system took away, e.g. HyperOS revoking the
     * camera in the background), so the owner can rebind the camera.
     */
    @Volatile var onStalled: (() -> Unit)? = null
    private var failedFrames = 0

    private var engine: EngineEffects? = null

    init {
        runOnGl {
            egl = EglCore()
            programs = Programs()
            engine = EngineEffects(quad, egl.isEs3)
            streams = Array(2) { CameraStream(createTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES)) }
            maskTexture = createTexture(GLES20.GL_TEXTURE_2D)
            prepareNextRecorder()
        }
    }

    /** Blocks until the GL thread stops using the previous surface. */
    fun setPreviewSurface(surface: Surface?) =
        runOnGl {
            previewSurface?.let { egl.releaseSurface(it) }
            previewSurface = surface?.takeIf { it.isValid }?.let { egl.createWindowSurface(it) }
        }

    /**
     * Hands CameraX a surface backed by the texture of [slot] (0 = the only
     * camera, or the back one in dual mode; 1 = front in dual mode). Called for
     * every (re)bind.
     */
    fun provideCameraSurface(
        request: SurfaceRequest,
        mirror: Boolean,
        slot: Int = 0,
    ) = handler.post {
        if (released.get()) {
            request.willNotProvideSurface()
            return@post
        }
        val stream = streams[slot]
        val surfaceTexture =
            stream.surfaceTexture ?: SurfaceTexture(stream.texture).also {
                it.setOnFrameAvailableListener({ onCameraFrame(slot) }, handler)
                stream.surfaceTexture = it
            }
        surfaceTexture.setDefaultBufferSize(request.resolution.width, request.resolution.height)
        stream.bufferSize = request.resolution
        stream.mirror = mirror
        stream.hasFrame = false
        stream.geometry = null
        stream.geometryLogged = false
        request.setTransformationInfoListener(glExecutor) { info ->
            // With a camera transform the SurfaceTexture matrix already rotates
            // the buffer upright; only rotate ourselves when it doesn't.
            // Mirroring is decided per frame from the matrix (scaleAndMatrix).
            stream.rotation = if (info.hasCameraTransform()) 0 else info.rotationDegrees
            stream.geometry =
                "preview ${request.resolution} crop=${info.cropRect.toShortString()} " +
                    "rotation=${info.rotationDegrees} cameraTransform=${info.hasCameraTransform()} " +
                    "isMirroring=${info.isMirroring} mirror=$mirror"
            stream.geometryLogged = false
        }
        val surface = Surface(surfaceTexture)
        request.provideSurface(surface, glExecutor) { surface.release() }
    }

    /** [mainSlot] fills the frame; in [dual] mode the other slot is the window. */
    fun setLayout(
        dual: Boolean,
        mainSlot: Int,
    ) = handler.post {
        this.dual = dual
        this.mainSlot = mainSlot
    }

    /** Fractions of the frame, top-left origin. */
    fun setPictureInPicture(
        left: Float,
        top: Float,
        width: Float,
        height: Float,
    ) = handler.post {
        pipRect[0] = left
        pipRect[1] = top
        pipRect[2] = width
        pipRect[3] = height
    }

    /** Called on the analysis thread; the mask is copied, so the caller may reuse it. */
    fun submitMask(mask: Mask) =
        synchronized(maskLock) {
            val size = mask.width * mask.height
            val buffer =
                pendingMask?.takeIf { it.capacity() == size }
                    ?: ByteBuffer.allocateDirect(size).also { pendingMask = it }
            buffer.clear()
            mask.bytes.rewind()
            buffer.put(mask.bytes)
            buffer.flip()
            pendingMaskSize = mask.width to mask.height
            pendingMaskDirty = true
            pendingMaskAtMs = android.os.SystemClock.uptimeMillis()
        }

    /** Drops the current and any pending mask (the segmented camera changed). */
    fun clearMask() =
        handler.post {
            synchronized(maskLock) { pendingMaskDirty = false }
            hasMask = false
        }

    /** Enters (or leaves, with null) reaction mode; the video is paused until a take. */
    fun setReaction(video: ReactionVideo?) =
        handler.post {
            reactionVideo?.release()
            if (reactionTexture != 0) {
                GLES20.glDeleteTextures(1, intArrayOf(reactionTexture), 0)
                reactionTexture = 0
            }
            reactionVideo = video
            if (video != null) {
                reactionTexture = createTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES)
                video.attach(reactionTexture)
            }
        }

    fun setBackground(background: Background?) =
        handler.post {
            // Only the blur strength changed: the current mask still applies.
            val sameMask = this.background is Background.Blur && background is Background.Blur
            releaseBackground()
            this.background = background
            if (!sameMask) hasMask = false
            when (background) {
                is Background.Image -> {
                    backgroundTexture = createTexture(GLES20.GL_TEXTURE_2D)
                    GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, background.bitmap, 0)
                    backgroundImageSize = background.bitmap.width to background.bitmap.height
                    background.bitmap.recycle()
                }
                is Background.Video -> {
                    backgroundTexture = createTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES)
                    videoBackground =
                        VideoBackground(context, background.uri, backgroundTexture).also {
                            if (backgroundPaused) it.setPlaying(false)
                        }
                }
                is Background.Blur, null -> Unit
            }
        }

    /**
     * Smooths and brightens every camera, in the main frame and the window;
     * null or the identity turns it off.
     */
    fun setBeauty(beauty: Beauty?) =
        handler.post {
            this.beauty = beauty?.takeUnless { it.isIdentity }
            if (this.beauty == null && !engineActive) releaseBeautyTargets()
            refreshMaskSpec()
        }

    /**
     * The beauty_engine sliders rendered per frame: makeup, reshape, retouch
     * and the engine's own skin smoothing. Colors are 0xRRGGBB per makeup key.
     */
    fun setEngineBeauty(
        params: Map<String, Float>,
        colors: Map<String, Int>,
    ) = handler.post {
        engineParams = params.filterValues { it > 1e-3f }
        engineColors = colors
        if (!engineActive && beauty == null) releaseBeautyTargets()
        refreshMaskSpec()
    }

    /**
     * Publishes [faceMaskSpec] for the current sliders and the [width] x
     * [height] frame target (the last known one by default). GL thread.
     */
    private fun refreshMaskSpec(
        width: Int = maskFrameWidth,
        height: Int = maskFrameHeight,
    ) {
        maskFrameWidth = width
        maskFrameHeight = height
        if (!engineActive || width <= 0 || height <= 0) {
            faceMaskSpec = null
            return
        }
        // Same condition as the draw's chainReady: the ported skin chain runs.
        val skin =
            engine?.available == true &&
                maxOf(beauty?.smoothing ?: 0f, engineParams["skin.smooth"] ?: 0f) > 1e-3f
        val current = faceMaskSpec
        if (current != null && current.params === engineParams && current.skin == skin &&
            current.frameWidth == width && current.frameHeight == height
        ) {
            return
        }
        faceMaskSpec = FaceMaskSpec(engineParams, skin, width, height)
    }

    /**
     * Latest face landmarks, normalized (0..1, y down) over the composited
     * frame, 478 x,y pairs, or null without a face; with the head yaw in
     * degrees. [masks] is a set drawn from these same [points] (see
     * [faceMaskSpec]), or null to keep the current mask textures (nothing
     * needed, or the landmarks barely moved); the renderer owns it until it
     * releases it. Called from the face thread.
     */
    fun setFace(
        points: FloatArray?,
        yaw: Float,
        atMs: Long,
        masks: PreparedFaceMasks? = null,
    ) {
        val posted =
            handler.post {
                facePoints = points
                faceYaw = yaw
                faceAtMs = atMs
                if (masks != null) {
                    pendingMasks?.takeIf { it !== masks }?.release()
                    pendingMasks = masks
                }
            }
        // The GL thread is gone: hand the set straight back.
        if (!posted) masks?.release()
    }

    /** [callback] runs on the GL thread once the encoder is ready, or with the failure. */
    fun startRecording(callback: (kotlin.Result<Unit>) -> Unit) =
        handler.post {
            callback(
                runCatching {
                    check(recorder == null) { "A segment is already being recorded" }
                    val prepared =
                        runCatching { preparedRecorder?.get() }
                            .onFailure { Log.w(TAG, "Prepared recorder failed, creating a new one", it) }
                            .getOrNull()
                    val newRecorder = prepared ?: createRecorder()
                    preparedRecorder = null
                    recorderSurface = egl.createWindowSurface(newRecorder.inputSurface)
                    newRecorder.begin()
                    recorder = newRecorder
                    prepareNextRecorder()
                    // The reacted-to video runs only while a take does.
                    reactionVideo?.let {
                        lastReactionOffsetMs = it.lastPositionMs
                        it.play()
                    }
                    Unit
                },
            )
        }

    fun stopRecording(callback: (kotlin.Result<RecordedSegment>) -> Unit) =
        handler.post {
            val current = recorder
            if (current == null) {
                callback(kotlin.Result.failure(IllegalStateException("No segment is being recorded")))
                return@post
            }
            recorderSurface?.let { egl.releaseSurface(it) }
            recorderSurface = null
            recorder = null
            reactionVideo?.pause() ?: run { lastReactionOffsetMs = null }
            // Draining the encoders takes a moment; keep the preview running meanwhile.
            Thread({ callback(runCatching { current.finish() }) }, "bg_camera.finish").start()
        }

    /**
     * Saves the current composited frame (background and picture in picture
     * included) as a JPEG at the recording resolution, plus a small
     * thumbnail, in [Photos.dir]. [callback] gets both paths, or the failure,
     * on a background thread.
     */
    fun takePhoto(callback: (kotlin.Result<PhotoResult>) -> Unit) =
        handler.post {
            if (released.get() || !streams[mainSlot].hasFrame) {
                callback(kotlin.Result.failure(IllegalStateException("No camera frame yet")))
                return@post
            }
            val pixels =
                try {
                    renderPhoto()
                } catch (e: Throwable) {
                    // Throwable: a 4K readback buffer can throw OutOfMemoryError,
                    // and the Dart future must never be left hanging.
                    Log.w(TAG, "Photo render failed", e)
                    callback(kotlin.Result.failure(e))
                    return@post
                }
            // Encoding a large JPEG takes a while; keep the preview running meanwhile.
            Thread({ callback(runCatching { writePhoto(pixels) }) }, "bg_camera.photo").start()
        }

    /**
     * Frees the recorder prepared ahead of time (two codecs and an
     * AudioRecord) while the app is in the background, so the system does not
     * see the app holding the microphone and encoders. A segment being
     * recorded is left alone.
     */
    fun releasePreparedRecorder() =
        handler.post {
            if (released.get()) return@post
            val prepared = preparedRecorder ?: return@post
            preparedRecorder = null
            // On the prepare thread: it runs after the creation finishes, so
            // the GL thread never waits for it.
            prepareExecutor.execute { runCatching { prepared.get().cancel() } }
        }

    /** Prepares the next recorder again after [releasePreparedRecorder]. */
    fun prepareRecorder() =
        handler.post {
            if (released.get() || preparedRecorder != null) return@post
            prepareNextRecorder()
        }

    /** Pauses the video background while the app is in the background. */
    fun setBackgroundPaused(paused: Boolean) =
        handler.post {
            backgroundPaused = paused
            videoBackground?.setPlaying(!paused)
        }

    fun release() {
        if (!released.compareAndSet(false, true)) return
        runOnGl {
            recorderSurface?.let { egl.releaseSurface(it) }
            recorder?.cancel()
            preparedRecorder?.let { prepared -> runCatching { prepared.get().cancel() } }
            prepareExecutor.shutdown()
            previewSurface?.let { egl.releaseSurface(it) }
            streams.forEach { it.surfaceTexture?.release() }
            reactionVideo?.release()
            reactionVideo = null
            releaseBackground()
            releaseBeautyTargets()
            frameTapTarget?.release()
            frameTapTarget = null
            engine?.release()
            egl.release()
        }
        thread.quitSafely()
    }

    private fun onCameraFrame(slot: Int) {
        if (released.get()) return
        val stream = streams[slot]
        val surfaceTexture = stream.surfaceTexture ?: return
        try {
            egl.makePbufferCurrent()
            surfaceTexture.updateTexImage()
            surfaceTexture.getTransformMatrix(stream.surfaceTextureMatrix)
            stream.hasFrame = true
            // The window's camera is drawn along with the main camera's next frame.
            if (slot != mainSlot) return
            val start = System.nanoTime()
            val shown = draw(start)
            drawNanos += System.nanoTime() - start
            if (shown) failedFrames = 0 else frameFailed(null)
        } catch (e: Exception) {
            // A surface can vanish mid-frame (app backgrounded); skip the frame.
            egl.makePbufferCurrent()
            frameFailed(e)
        }
    }

    /**
     * Counts a frame that threw or could not be presented; logs only the
     * first of a run, and reports a stall after [STALL_FRAMES] in a row.
     */
    private fun frameFailed(error: Exception?) {
        if (failedFrames == 0) Log.w(TAG, "Frames failing", error)
        failedFrames++
        if (failedFrames >= STALL_FRAMES) {
            failedFrames = 0
            onStalled?.invoke()
        }
    }

    /** Returns false when the preview buffer could not be presented. */
    private fun draw(timestampNanos: Long): Boolean {
        // A take keeps the full-size engine chain, as before the adaptive cap.
        val recording = recorder != null
        if (recording) windowRecorded = true
        val scene = prepareScene(fullRes = recording)
        if (frameRanEngine) windowEngineFrames++
        var shown = true
        previewSurface?.let { surface ->
            egl.makeCurrent(surface)
            drawScene(scene, previewWidth, previewHeight)
            // Finish on this thread so Flutter's consumer never waits on the
            // buffer's GPU fence on the platform thread (seconds on some GPUs).
            GLES20.glFinish()
            shown = egl.swapBuffers(surface)
        }
        val recorder = recorder
        val recorderSurface = recorderSurface
        if (recorder != null && recorderSurface != null) {
            egl.makeCurrent(recorderSurface)
            drawScene(scene, width, height)
            egl.setPresentationTime(recorderSurface, recorder.presentationNanos(timestampNanos))
            egl.swapBuffers(recorderSurface)
            recorder.onFrameRendered()
        }
        egl.makePbufferCurrent()
        if (framesEnabled) tapPreviewFrame(scene, timestampNanos)
        logFrameRate(timestampNanos)
        return shown
    }

    /**
     * Renders [scene] small (long side [FRAME_TAP_LONG_SIDE]), reads it back
     * and hands top-down tight-row BGRA bytes to [onPreviewFrame], at most
     * every [FRAME_TAP_INTERVAL_MS].
     */
    private fun tapPreviewFrame(
        scene: Scene,
        timestampNanos: Long,
    ) {
        val sink = onPreviewFrame ?: return
        val nowMs = timestampNanos / 1_000_000L
        if (nowMs - lastFrameTapMs < FRAME_TAP_INTERVAL_MS) return
        lastFrameTapMs = nowMs
        val scale = FRAME_TAP_LONG_SIDE / maxOf(width, height).toFloat()
        val w = ((width * scale).roundToInt() / 2) * 2
        val h = ((height * scale).roundToInt() / 2) * 2
        val target =
            frameTapTarget?.takeIf { it.width == w && it.height == h } ?: run {
                frameTapTarget?.release()
                GLES20.glActiveTexture(GLES20.GL_TEXTURE3)
                RenderTarget(w, h).also { frameTapTarget = it }
            }
        target.bind()
        drawScene(scene, w, h)
        val pixels =
            frameTapPixels?.takeIf { it.capacity() == w * h * 4 }
                ?: ByteBuffer.allocateDirect(w * h * 4).order(ByteOrder.nativeOrder()).also { frameTapPixels = it }
        pixels.clear()
        GLES20.glReadPixels(0, 0, w, h, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        // Flip bottom-up rows and swizzle RGBA -> BGRA in one walk.
        val out = ByteArray(w * h * 4)
        val rowBytes = w * 4
        for (row in 0 until h) {
            val src = (h - 1 - row) * rowBytes
            val dst = row * rowBytes
            pixels.position(src)
            pixels.get(out, dst, rowBytes)
        }
        var i = 0
        while (i < out.size) {
            val r = out[i]
            out[i] = out[i + 2]
            out[i + 2] = r
            i += 4
        }
        sink(out, w, h, nowMs)
    }

    /**
     * Computes the main camera's and the window's maps and picks their shaders
     * (uploading the mask and background) for the current frame. The result is
     * drawn into any number of targets with [drawScene]. [fullRes] runs the
     * engine chain at the preview size whatever [engineScale] is (recording,
     * photos).
     */
    private fun prepareScene(fullRes: Boolean = false): Scene {
        frameRanEngine = false
        // Reaction mode: the video is the frame, the camera is the window.
        reactionVideo?.takeIf { reactionTexture != 0 }?.let { reaction ->
            val mainStream = streams[mainSlot]
            cameraTexture = mainStream.texture
            val pipScale = scaleAndMatrix(mainStream, pipMatrix)
            var pipCamera = CameraSource(mainStream.texture, GLES11Ext.GL_TEXTURE_EXTERNAL_OES, pipMatrix)
            var windowProgram = programs.pip
            beauty?.let {
                val w = (pipRect[2] * previewWidth).roundToInt().coerceAtLeast(1)
                val h = (pipRect[3] * previewHeight).roundToInt().coerceAtLeast(1)
                pipCamera = renderBeautified(mainStream, pipScale, pipMatrix, it, w, h, isWindow = true)
                windowProgram = programs.cameraFromTexture(programs.pip)
            }
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, reactionTexture)
            reaction.updateFrame(reactionTransform)
            Matrix.multiplyMM(reactionMatrix, 0, reactionTransform, 0, FLIP_Y, 0)
            return Scene(
                programs.passthrough, ONE,
                CameraSource(reactionTexture, GLES11Ext.GL_TEXTURE_EXTERNAL_OES, reactionMatrix),
                pipCamera, pipScale, windowProgram,
                reactionRect = fitRect(reaction.width, reaction.height),
            )
        }
        val main = streams[mainSlot]
        cameraTexture = main.texture
        val cameraScale = scaleAndMatrix(main, cameraMatrix)
        val pip = streams[1 - mainSlot].takeIf { dual && it.hasFrame }
        // The window has the frame's aspect ratio, so the same fill applies.
        val pipScale = pip?.let { scaleAndMatrix(it, pipMatrix) }

        // In dual mode the background effect follows the front camera (the one
        // filming the person, and the one segmented), wherever it is drawn.
        val backgroundSlot = if (dual) FRONT_SLOT else mainSlot
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, cameraTexture)
        val program =
            if (backgroundSlot == mainSlot) selectProgram(main, cameraScale, cameraMatrix) else programs.passthrough
        val pipProgram =
            if (pip != null && pipScale != null && backgroundSlot != mainSlot) {
                selectProgram(pip, pipScale, pipMatrix).takeIf { it != programs.passthrough }
            } else {
                null
            } ?: programs.pip

        // Beauty applies to every camera, main frame and window (after the
        // blur background, which samples the raw camera). The beautified
        // frame replaces the camera texture for this frame's draws. The
        // engine effects (makeup, reshape, retouch, skin chain) follow on the
        // main frame only, like iOS.
        val beauty = beauty
        // Stale landmarks would leave makeup floating where the face was
        // (the analysis stream can drop to a few fps): expire them.
        val face = facePoints?.takeIf { android.os.SystemClock.uptimeMillis() - faceAtMs <= FACE_MAX_AGE_MS }
        val engineWork = engineActive && face != null
        var camera = CameraSource(cameraTexture, GLES11Ext.GL_TEXTURE_EXTERNAL_OES, cameraMatrix)
        var pipCamera = pip?.takeIf { pipScale != null }?.let {
            CameraSource(it.texture, GLES11Ext.GL_TEXTURE_EXTERNAL_OES, pipMatrix)
        }
        var mainProgram = program
        var windowProgram = pipProgram
        if (beauty != null || engineWork) {
            // The engine's own smoothing merges with the basic slider: the
            // ported skin chain takes both when it can run, the bilateral
            // pre-pass covers them otherwise.
            val chainIntensity = maxOf(beauty?.smoothing ?: 0f, engineParams["skin.smooth"] ?: 0f)
            val chainReady = engineWork && engine?.available == true
            // Only the engine chain is heavy enough to need the cap; the basic
            // beauty pass alone stays at the preview size.
            val scale = if (engineWork && !fullRes) engineScale else 1f
            val (beautyWidth, beautyHeight) = scaledSize(scale)
            val passA =
                Beauty(
                    smoothing = if (chainReady) 0f else chainIntensity,
                    brightness = beauty?.brightness ?: 0f,
                )
            camera =
                renderBeautified(
                    main, cameraScale, cameraMatrix, passA, beautyWidth, beautyHeight, isWindow = false,
                )
            val target = beautyTargetMain
            if (engineWork && face != null && target != null) {
                engine?.let { engine ->
                    refreshMaskSpec(target.width, target.height)
                    pendingMasks?.let {
                        engine.upload(it)
                        it.release()
                        pendingMasks = null
                    }
                    frameRanEngine = true
                    val result =
                        engine.apply(
                            target.texture, target.width, target.height,
                            engineParams, engineColors, face, faceYaw,
                            if (chainReady) chainIntensity else 0f,
                        )
                    if (result != target.texture) {
                        camera = CameraSource(result, GLES20.GL_TEXTURE_2D, beautyMatrix)
                    }
                    restoreSharedBindings()
                }
            }
            mainProgram = programs.cameraFromTexture(program)
        }
        if (beauty != null && pip != null && pipScale != null) {
            val w = (pipRect[2] * previewWidth).roundToInt().coerceAtLeast(1)
            val h = (pipRect[3] * previewHeight).roundToInt().coerceAtLeast(1)
            pipCamera = renderBeautified(pip, pipScale, pipMatrix, beauty, w, h, isWindow = true)
            windowProgram = programs.cameraFromTexture(pipProgram)
        }
        return Scene(mainProgram, cameraScale, camera, pipCamera, pipScale, windowProgram)
    }

    /**
     * Draws [stream] upright and aspect-filled ([scale], [matrix]) through the
     * beauty shader into a [targetWidth]×[targetHeight] framebuffer, once per
     * frame, and returns how to sample it in place of the camera texture.
     * Capped at the preview size: recording 4K samples it scaled up.
     * [isWindow] picks the window's own target (and matrix) so the main
     * frame's isn't overwritten or resized.
     */
    private fun renderBeautified(
        stream: CameraStream,
        scale: FloatArray,
        matrix: FloatArray,
        beauty: Beauty,
        targetWidth: Int,
        targetHeight: Int,
        isWindow: Boolean,
    ): CameraSource {
        val cached = if (isWindow) beautyTargetPip else beautyTargetMain
        val target =
            cached?.takeIf { it.width == targetWidth && it.height == targetHeight } ?: run {
                cached?.release()
                // Creating the target binds its texture on the active unit: use
                // the blur's scratch unit, which is rebound before every use.
                GLES20.glActiveTexture(GLES20.GL_TEXTURE3)
                RenderTarget(targetWidth, targetHeight).also {
                    if (isWindow) beautyTargetPip = it else beautyTargetMain = it
                }
            }

        target.bind()
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, stream.texture)
        val program = programs.beauty
        // One target texel along the upright x and y axes, mapped to camera
        // texture coordinates (the matrix rotates and mirrors).
        val dx = scale[0] / targetWidth
        val dy = scale[1] / targetHeight
        program.texelStep = floatArrayOf(matrix[0] * dx, matrix[1] * dx)
        program.texelStepY = floatArrayOf(matrix[4] * dy, matrix[5] * dy)
        program.smoothing = beauty.smoothing
        program.brightness = beauty.brightness
        program.use(quad, scale, matrix, IDENTITY)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, cameraTexture)

        // The target holds the upright frame already cropped by [scale]; undo
        // the crop on the (uncropped, upright) coordinates the shaders use for
        // the camera, then flip to the framebuffer's bottom-left origin.
        Matrix.setIdentityM(uncropMatrix, 0)
        uncropMatrix[0] = 1 / scale[0]
        uncropMatrix[5] = 1 / scale[1]
        uncropMatrix[12] = 0.5f - 0.5f / scale[0]
        uncropMatrix[13] = 0.5f - 0.5f / scale[1]
        val sourceMatrix = if (isWindow) beautyPipMatrix else beautyMatrix
        Matrix.multiplyMM(sourceMatrix, 0, FLIP_Y, 0, uncropMatrix, 0)
        return CameraSource(target.texture, GLES20.GL_TEXTURE_2D, sourceMatrix)
    }

    /**
     * Rebinds the 2D textures the scene shaders expect on their units after
     * the engine passes used them: 1 = mask, 2 = background (image or
     * blurred camera; a video background binds OES, which 2D binds don't
     * touch), 0 back to the camera.
     */
    private fun restoreSharedBindings() {
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE1)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTexture)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE2)
        when (background) {
            is Background.Image -> GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, backgroundTexture)
            is Background.Blur ->
                blurTargets?.let { GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, it[0].texture) }
            else -> Unit
        }
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, cameraTexture)
    }

    /** The preview size scaled by [scale], even and at least 2 px per side. */
    private fun scaledSize(scale: Float): Pair<Int, Int> {
        if (scale >= 1f) return previewWidth to previewHeight
        val w = ((previewWidth * scale).roundToInt() / 2 * 2).coerceAtLeast(2)
        val h = ((previewHeight * scale).roundToInt() / 2 * 2).coerceAtLeast(2)
        return w to h
    }

    /**
     * Steps [engineScale] after a draw-time window of [frames] frames
     * averaging [avgDrawUs]: down one notch when the draw cannot hold 30 fps,
     * up one after [ENGINE_FAST_WINDOWS] windows in a row well under budget.
     * Only windows that ran the engine on most frames and recorded nothing
     * count. The targets are resized by the next renderBeautified.
     */
    private fun adaptEngineScale(
        frames: Int,
        avgDrawUs: Long,
    ) {
        val representative = !windowRecorded && windowEngineFrames * 2 >= frames
        windowEngineFrames = 0
        windowRecorded = false
        if (!representative) {
            fastWindows = 0
            return
        }
        val previous = engineScaleIndex
        when {
            avgDrawUs > ENGINE_SLOW_DRAW_US && engineScaleIndex < ENGINE_SCALES.size - 1 -> {
                engineScaleIndex++
                fastWindows = 0
            }
            avgDrawUs < ENGINE_FAST_DRAW_US && engineScaleIndex > 0 -> {
                fastWindows++
                if (fastWindows >= ENGINE_FAST_WINDOWS) {
                    engineScaleIndex--
                    fastWindows = 0
                }
            }
            else -> fastWindows = 0
        }
        if (engineScaleIndex != previous) {
            Log.i(TAG, "beauty engine scale → $engineScale (draw ${avgDrawUs / 1000} ms)")
        }
    }

    private fun releaseBeautyTargets() {
        beautyTargetMain?.release()
        beautyTargetMain = null
        beautyTargetPip?.release()
        beautyTargetPip = null
    }

    /** Draws [scene] into the bound surface or framebuffer, sized [viewportWidth]×[viewportHeight]. */
    private fun drawScene(
        scene: Scene,
        viewportWidth: Int,
        viewportHeight: Int,
    ) {
        val fit = scene.reactionRect
        if (fit != null) {
            GLES20.glViewport(0, 0, viewportWidth, viewportHeight)
            GLES20.glClearColor(0f, 0f, 0f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            GLES20.glViewport(
                (fit[0] * viewportWidth).roundToInt(),
                ((1 - fit[1] - fit[3]) * viewportHeight).roundToInt(),
                (fit[2] * viewportWidth).roundToInt().coerceAtLeast(1),
                (fit[3] * viewportHeight).roundToInt().coerceAtLeast(1),
            )
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(scene.camera.target, scene.camera.texture)
            scene.program.pipSize = ONE
            scene.program.use(quad, scene.cameraScale, scene.camera.matrix, backgroundMatrix)
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, cameraTexture)
        } else {
            drawQuad(scene.program, scene.camera, scene.cameraScale, viewportWidth, viewportHeight)
        }
        if (scene.pip != null && scene.pipScale != null) {
            drawPip(scene.pipProgram, scene.pip, scene.pipScale, viewportWidth, viewportHeight)
        }
    }

    /**
     * Renders the current frame offscreen at the full output size (the preview
     * is capped at 1080p) and reads it back as RGBA rows, bottom row first.
     */
    private fun renderPhoto(): ByteBuffer {
        egl.makePbufferCurrent()
        // Creating the target binds its texture on the active unit: use the
        // blur's scratch unit, which is rebound before every use, so no
        // background or mask binding is lost.
        GLES20.glActiveTexture(GLES20.GL_TEXTURE3)
        val target = RenderTarget(width, height)
        try {
            val scene = prepareScene(fullRes = true)
            target.bind()
            drawScene(scene, width, height)
            val pixels = ByteBuffer.allocateDirect(width * height * 4).order(ByteOrder.nativeOrder())
            GLES20.glReadPixels(0, 0, width, height, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
            return pixels
        } finally {
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
            target.release()
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, cameraTexture)
        }
    }

    /**
     * Flips GL's bottom-up [pixels] upright and saves them as a JPEG plus a
     * small thumbnail in [Photos.dir]; a failed thumbnail is left out.
     */
    private fun writePhoto(pixels: ByteBuffer): PhotoResult {
        val rowBytes = width * 4
        val top = ByteArray(rowBytes)
        val bottom = ByteArray(rowBytes)
        for (row in 0 until height / 2) {
            val topOffset = row * rowBytes
            val bottomOffset = (height - 1 - row) * rowBytes
            pixels.position(topOffset)
            pixels.get(top)
            pixels.position(bottomOffset)
            pixels.get(bottom)
            pixels.position(topOffset)
            pixels.put(bottom)
            pixels.position(bottomOffset)
            pixels.put(top)
        }
        pixels.rewind()
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val dir = Photos.dir(context)
        val base = Photos.newBaseName()
        val file = File(dir, "$base.jpg")
        val thumbnail: String?
        try {
            bitmap.copyPixelsFromBuffer(pixels)
            Photos.writeJpeg(bitmap, file, PHOTO_QUALITY)
            thumbnail = Photos.writeThumbnail(bitmap, File(dir, "${base}_thumb.jpg"))
        } catch (e: Exception) {
            file.delete()
            throw e
        } finally {
            bitmap.recycle()
        }
        return PhotoResult(file.absolutePath, thumbnail)
    }

    /**
     * Uploads the mask and background for this frame of [stream] (drawn with
     * [scale] and [matrix]) and picks the matching shader.
     */
    private fun selectProgram(
        stream: CameraStream,
        scale: FloatArray,
        matrix: FloatArray,
    ): Programs.Program {
        val background = background ?: return programs.passthrough
        uploadPendingMask()
        // A stale silhouette (analysis stalled or dropped) would cut the
        // person where they no longer are: draw the camera alone instead.
        if (!hasMask || android.os.SystemClock.uptimeMillis() - maskAtMs > MASK_MAX_AGE_MS) {
            return programs.passthrough
        }
        // The mask is unmirrored; follow the camera as drawn.
        val maskFlipX = if (stream.maskFlipX) 1f else 0f
        programs.compositeImage.maskFlipX = maskFlipX
        programs.compositeVideo.maskFlipX = maskFlipX

        when (background) {
            is Background.Video -> {
                val video = videoBackground ?: return programs.passthrough
                GLES20.glActiveTexture(GLES20.GL_TEXTURE2)
                GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, backgroundTexture)
                if (!video.updateFrame(videoTransform)) return programs.passthrough
                // Texture coordinates are top-left based; the SurfaceTexture matrix expects bottom-left.
                Matrix.multiplyMM(backgroundMatrix, 0, videoTransform, 0, FLIP_Y, 0)
                programs.compositeVideo.backgroundScale = fillScale(video.width, video.height)
                return programs.compositeVideo
            }
            is Background.Image -> {
                GLES20.glActiveTexture(GLES20.GL_TEXTURE2)
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, backgroundTexture)
                Matrix.setIdentityM(backgroundMatrix, 0)
                programs.compositeImage.backgroundScale =
                    fillScale(backgroundImageSize.first, backgroundImageSize.second)
                return programs.compositeImage
            }
            is Background.Blur -> {
                val blurred = renderBlurredCamera(stream, scale, matrix, background.strength)
                GLES20.glActiveTexture(GLES20.GL_TEXTURE2)
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, blurred)
                // The blurred frame is already upright and covers the output.
                System.arraycopy(FLIP_Y, 0, backgroundMatrix, 0, 16)
                programs.compositeImage.backgroundScale = ONE
                return programs.compositeImage
            }
        }
    }

    private fun uploadPendingMask() =
        synchronized(maskLock) {
            val mask = pendingMask
            if (!pendingMaskDirty || mask == null) return@synchronized
            GLES20.glActiveTexture(GLES20.GL_TEXTURE1)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTexture)
            GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
            GLES20.glTexImage2D(
                GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE, pendingMaskSize.first, pendingMaskSize.second, 0,
                GLES20.GL_LUMINANCE, GLES20.GL_UNSIGNED_BYTE, mask,
            )
            pendingMaskDirty = false
            hasMask = true
            maskAtMs = pendingMaskAtMs
        }

    /**
     * Draws [stream]'s upright frame small and blurs it in each direction;
     * returns the texture holding the result.
     */
    private fun renderBlurredCamera(
        stream: CameraStream,
        scale: FloatArray,
        matrix: FloatArray,
        strength: Float,
    ): Int {
        val (a, b) = blurTargets ?: arrayOf(RenderTarget(BLUR_WIDTH, BLUR_HEIGHT), RenderTarget(BLUR_WIDTH, BLUR_HEIGHT))
            .also { blurTargets = it }

        a.bind()
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, stream.texture)
        programs.passthrough.use(quad, scale, matrix, IDENTITY)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)

        val blur = programs.blur
        // A second pass only for strong blur: wide spacing alone would band.
        val spread = BLUR_MIN_SPREAD + strength * BLUR_SPREAD_RANGE
        repeat(if (strength > 0.6f) 2 else 1) {
            for ((source, target, step) in listOf(
                Triple(a, b, floatArrayOf(spread / BLUR_WIDTH, 0f)),
                Triple(b, a, floatArrayOf(0f, spread / BLUR_HEIGHT)),
            )) {
                target.bind()
                GLES20.glActiveTexture(GLES20.GL_TEXTURE3)
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, source.texture)
                blur.texelStep = step
                blur.use(quad, ONE, IDENTITY, IDENTITY)
                GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            }
        }
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, cameraTexture)
        return a.texture
    }

    /** Fills [matrix] (upright → texture coords) and returns the aspect-fill scale. */
    private fun scaleAndMatrix(
        stream: CameraStream,
        matrix: FloatArray,
    ): FloatArray {
        // Buffers are landscape; with the camera transform (rotation 0 here) the
        // matrix turns them portrait, so the aspect follows the output's.
        val size = stream.bufferSize
        val sideways = stream.rotation % 180 != 0 || size.width > size.height
        val scale = if (sideways) fillScale(size.height, size.width) else fillScale(size.width, size.height)
        // Upright coords → sensor coords → SurfaceTexture coords (bottom-left origin).
        Matrix.multiplyMM(scratchMatrix, 0, stream.surfaceTextureMatrix, 0, FLIP_Y, 0)
        // Mirroring without guessing the HAL. The buffer holds the unmirrored
        // sensor image, top row first; the SurfaceTexture matrix maps
        // bottom-left display coords to it with a vertical flip of its own
        // (det -1) times the camera transform. FLIP_Y is det -1 too, so
        // det(surfaceTextureMatrix × FLIP_Y) < 0 exactly when that transform
        // mirrors: with a camera transform some HALs bake the front camera's
        // selfie mirror into it, and mirroring again would cancel it. So we
        // mirror only when the HAL didn't, and the camera is drawn mirrored
        // exactly when [CameraStream.mirror] (the front camera).
        val halDet = det2(scratchMatrix)
        uprightToSensor(stream.rotation, stream.mirror != (halDet < 0f), uprightMatrix)
        Matrix.multiplyMM(matrix, 0, scratchMatrix, 0, uprightMatrix, 0)
        // Upright top-left coords → top-left buffer coords: a negative
        // determinant means the drawn camera is mirrored, so the unmirrored
        // mask must be flipped to stay on the person.
        val drawnDet = det2(matrix)
        stream.maskFlipX = drawnDet < 0f
        if (!stream.geometryLogged && stream.hasFrame && stream.geometry != null) {
            stream.geometryLogged = true
            Log.i(TAG, "${stream.geometry} halDet=$halDet drawnDet=$drawnDet maskFlipX=${stream.maskFlipX}")
        }
        return scale
    }

    /** Determinant of the 2×2 linear part of column-major 4×4 [m] (its x/y map). */
    private fun det2(m: FloatArray) = m[0] * m[5] - m[4] * m[1]

    /** Draws the window's camera at [pipRect] (GL's origin is bottom-left). */
    private fun drawPip(
        program: Programs.Program,
        camera: CameraSource,
        scale: FloatArray,
        viewportWidth: Int,
        viewportHeight: Int,
    ) {
        val w = (pipRect[2] * viewportWidth).roundToInt()
        val h = (pipRect[3] * viewportHeight).roundToInt()
        val x = (pipRect[0] * viewportWidth).roundToInt()
        val y = ((1 - pipRect[1] - pipRect[3]) * viewportHeight).roundToInt()
        GLES20.glViewport(x, y, w, h)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(camera.target, camera.texture)
        program.pipSize = floatArrayOf(w.toFloat(), h.toFloat())
        program.use(quad, scale, camera.matrix, backgroundMatrix)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        program.pipSize = ONE
        // The next surface starts with the main camera again.
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, cameraTexture)
    }

    private fun drawQuad(
        program: Programs.Program,
        camera: CameraSource,
        cameraScale: FloatArray,
        viewportWidth: Int,
        viewportHeight: Int,
    ) {
        GLES20.glViewport(0, 0, viewportWidth, viewportHeight)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(camera.target, camera.texture)
        program.pipSize = ONE
        program.use(quad, cameraScale, camera.matrix, backgroundMatrix)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
    }

    /** Viewport fractions (left, top, width, height) that fit a `w`×`h` source. */
    private fun fitRect(
        w: Int,
        h: Int,
    ): FloatArray {
        if (w <= 0 || h <= 0) return floatArrayOf(0f, 0f, 1f, 1f)
        val source = w.toFloat() / h
        val target = width.toFloat() / height
        return if (source > target) {
            val fh = target / source
            floatArrayOf(0f, (1 - fh) / 2, 1f, fh)
        } else {
            val fw = source / target
            floatArrayOf((1 - fw) / 2, 0f, fw, 1f)
        }
    }

    /** UV scale that makes a `w`×`h` source cover the output (aspect fill). */
    private fun fillScale(
        w: Int,
        h: Int,
    ): FloatArray {
        val source = w.toFloat() / h
        val target = width.toFloat() / height
        return if (source > target) floatArrayOf(target / source, 1f) else floatArrayOf(1f, source / target)
    }

    private fun createRecorder() =
        SegmentRecorder(
            width,
            height,
            // More frames need more bits for the same quality.
            if (frameRate > 30) resolution.bitRate * 3 / 2 else resolution.bitRate,
            frameRate,
            Recordings.newFile(context, "segment"),
        )

    private fun prepareNextRecorder() {
        preparedRecorder = prepareExecutor.submit<SegmentRecorder> { createRecorder() }
    }

    private fun releaseBackground() {
        videoBackground?.release()
        videoBackground = null
        if (backgroundTexture != 0) {
            GLES20.glDeleteTextures(1, intArrayOf(backgroundTexture), 0)
            backgroundTexture = 0
        }
        blurTargets?.forEach { it.release() }
        blurTargets = null
    }

    private var frameCount = 0
    private var drawNanos = 0L
    private var frameWindowStart = 0L

    private fun logFrameRate(nowNanos: Long) {
        frameCount++
        val elapsed = nowNanos - frameWindowStart
        if (elapsed >= 2_000_000_000L) {
            if (frameWindowStart != 0L) {
                val avgDrawUs = drawNanos / frameCount / 1000
                Log.d(TAG, "preview fps: ${frameCount * 1_000_000_000L / elapsed}, draw $avgDrawUs us")
                adaptEngineScale(frameCount, avgDrawUs)
            } else {
                windowEngineFrames = 0
                windowRecorded = false
            }
            frameCount = 0
            drawNanos = 0
            frameWindowStart = nowNanos
        }
    }

    private fun runOnGl(block: () -> Unit) {
        if (Thread.currentThread() == thread) {
            block()
            return
        }
        var error: Throwable? = null
        val done = CountDownLatch(1)
        handler.post {
            try {
                block()
            } catch (e: Throwable) {
                error = e
            } finally {
                done.countDown()
            }
        }
        done.await()
        error?.let { throw it }
    }

    /** One camera streaming into an external texture. GL thread only. */
    private class CameraStream(
        val texture: Int,
    ) {
        var surfaceTexture: SurfaceTexture? = null
        var bufferSize = Size(1, 1)
        var rotation = 0
        var mirror = false
        var hasFrame = false
        val surfaceTextureMatrix = FloatArray(16)

        /** Whether the camera is drawn mirrored relative to the (unmirrored) mask; see scaleAndMatrix. */
        var maskFlipX = false

        // The surface request's geometry, logged once with the first frame's matrix.
        var geometry: String? = null
        var geometryLogged = false
    }

    /** One frame's shaders and maps, drawn into each target by [drawScene]. */
    private class Scene(
        val program: Programs.Program,
        val cameraScale: FloatArray,
        val camera: CameraSource,
        val pip: CameraSource?,
        val pipScale: FloatArray?,
        val pipProgram: Programs.Program,
        /** Set in reaction mode: viewport fractions the video is fitted into. */
        val reactionRect: FloatArray? = null,
    )

    /**
     * Where a camera is sampled from: its external texture, or the beautified
     * frame ([target] GL_TEXTURE_2D), with the matrix from upright coordinates.
     */
    private class CameraSource(
        val texture: Int,
        val target: Int,
        val matrix: FloatArray,
    )

    /** Offscreen color texture + framebuffer. */
    private class RenderTarget(
        val width: Int,
        val height: Int,
    ) {
        val texture = createTexture(GLES20.GL_TEXTURE_2D)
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

    internal companion object {
        const val TAG = "bg_camera"
        const val MAX_PREVIEW_HEIGHT = 1920

        /** Engine chain resolution steps, as fractions of the preview size. */
        val ENGINE_SCALES = floatArrayOf(1f, 0.75f, 0.667f, 0.5f)

        /** Average draw above this (cannot hold 30 fps) steps the engine scale down. */
        const val ENGINE_SLOW_DRAW_US = 26_000L

        /** Average draw below this for [ENGINE_FAST_WINDOWS] windows steps it back up. */
        const val ENGINE_FAST_DRAW_US = 14_000L
        const val ENGINE_FAST_WINDOWS = 2

        /** Failed frames in a row (about a second) before [onStalled] fires. */
        const val STALL_FRAMES = 30
        const val PHOTO_QUALITY = 90

        /** Slot of the front camera in dual mode. */
        const val FRONT_SLOT = 1

        /** Landmarks older than this no longer paint (the face left the frame). */
        const val FACE_MAX_AGE_MS = 600L

        /** A mask older than this no longer cuts the person out (it would lag behind). */
        const val MASK_MAX_AGE_MS = 600L

        // The composited-frame tap for the Dart live overlay.
        const val FRAME_TAP_LONG_SIDE = 768f
        const val FRAME_TAP_INTERVAL_MS = 66L

        // The blurred background is drawn tiny; its size doesn't depend on the output.
        const val BLUR_WIDTH = 180
        const val BLUR_HEIGHT = 320
        // Sample spacing in texels (wider blurs more in one pass): 0.5 at
        // strength 0, 2 at the default 0.5, 3.5 at 1.
        const val BLUR_MIN_SPREAD = 0.5f
        const val BLUR_SPREAD_RANGE = 3f

        val ONE = floatArrayOf(1f, 1f)
        val IDENTITY = FloatArray(16).also { Matrix.setIdentityM(it, 0) }

        fun createTexture(target: Int): Int {
            val ids = IntArray(1)
            GLES20.glGenTextures(1, ids, 0)
            GLES20.glBindTexture(target, ids[0])
            GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            return ids[0]
        }

        /**
         * Fills [out] with the column-major affine map from upright texture
         * coordinates (u, v) to sensor coordinates (x, y): CameraX rotates the
         * sensor image clockwise by [rotationDegrees] and the selfie view is
         * mirrored afterwards, so this undoes the mirror and then the rotation.
         */
        fun uprightToSensor(
            rotationDegrees: Int,
            mirror: Boolean,
            out: FloatArray,
        ) {
            // u' = mirror ? 1 - u : u  ==  mu * u + mc
            val mu = if (mirror) -1f else 1f
            val mc = if (mirror) 1f else 0f
            // x = a*u + b*v + c, y = d*u + e*v + f
            val (a, b, c, d, e, f) =
                when (((rotationDegrees % 360) + 360) % 360) {
                    90 -> Affine(0f, 1f, 0f, -mu, 0f, 1f - mc)
                    180 -> Affine(-mu, 0f, 1f - mc, 0f, -1f, 1f)
                    270 -> Affine(0f, -1f, 1f, mu, 0f, mc)
                    else -> Affine(mu, 0f, mc, 0f, 1f, 0f)
                }
            out.fill(0f)
            out[0] = a
            out[1] = d
            out[4] = b
            out[5] = e
            out[10] = 1f
            out[12] = c
            out[13] = f
            out[15] = 1f
        }

        data class Affine(
            val a: Float,
            val b: Float,
            val c: Float,
            val d: Float,
            val e: Float,
            val f: Float,
        )

        // x, y, u, v — triangle strip covering the viewport; uv origin is the image's top-left.
        val QUAD =
            floatArrayOf(
                -1f, -1f, 0f, 1f,
                1f, -1f, 1f, 1f,
                -1f, 1f, 0f, 0f,
                1f, 1f, 1f, 0f,
            )
        val FLIP_Y =
            floatArrayOf(
                1f, 0f, 0f, 0f,
                0f, -1f, 0f, 0f,
                0f, 0f, 1f, 0f,
                0f, 1f, 0f, 1f,
            )
    }
}

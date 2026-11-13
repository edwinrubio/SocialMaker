package com.edwinrubio.bg_camera

import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.util.Range
import android.util.Size
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.ConcurrentCamera
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.UseCaseGroup
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ProcessLifecycleOwner
import io.flutter.view.TextureRegistry
import java.nio.ByteBuffer
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/**
 * Person mask, one byte per pixel (255 = person), upright and unmirrored,
 * covering the region the composited frame shows (see CameraPipeline.uprightCrop).
 */
class Mask(val bytes: ByteBuffer, val width: Int, val height: Int)

/** Recorded video size (portrait) and H.264 bit rate. Names match the Dart enum. */
enum class OutputResolution(
    val width: Int,
    val height: Int,
    val bitRate: Int,
) {
    p720(720, 1280, 8_000_000),
    p1080(1080, 1920, 16_000_000),
    p2160(2160, 3840, 50_000_000),
    ;

    companion object {
        /** Sizes both the front camera and an H.264 encoder can handle. */
        fun supported(context: Context): List<OutputResolution> {
            val encoders =
                MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { info ->
                    info.isEncoder && info.supportedTypes.any { it.equals(MediaFormat.MIMETYPE_VIDEO_AVC, true) }
                }
            val cameraSizes = frontCameraSizes(context)
            val supported =
                entries.filter { resolution ->
                    val encoderOk =
                        encoders.any {
                            it
                                .getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
                                .videoCapabilities
                                .isSizeSupported(resolution.width, resolution.height)
                        }
                    // Camera sizes are landscape.
                    val cameraOk =
                        cameraSizes.any {
                            maxOf(it.width, it.height) >= resolution.height &&
                                minOf(it.width, it.height) >= resolution.width
                        }
                    encoderOk && cameraOk
                }
            return supported.ifEmpty { listOf(p720) }
        }

        /**
         * Sizes for dual mode: concurrent camera streams are only guaranteed
         * up to 1440p, so 4K is never offered with two cameras.
         */
        fun dualSupported(context: Context): List<OutputResolution> =
            if (CameraPipeline.dualSupported(context)) supported(context).filter { it.height <= p1080.height } else emptyList()

        /** Frame rates (24, 30, 60) both the front camera and an H.264 encoder offer at [resolution]. */
        fun supportedFrameRates(
            context: Context,
            resolution: OutputResolution,
        ): List<Int> {
            val encoders =
                MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { info ->
                    info.isEncoder && info.supportedTypes.any { it.equals(MediaFormat.MIMETYPE_VIDEO_AVC, true) }
                }
            val rates =
                listOf(24, 30, 60).filter { rate ->
                    val cameraOk = cameraFpsRange(context, front = true, rate) != null
                    val encoderOk =
                        encoders.any {
                            it
                                .getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
                                .videoCapabilities
                                .areSizeAndRateSupported(resolution.width, resolution.height, rate.toDouble())
                        }
                    cameraOk && encoderOk
                }
            return rates.ifEmpty { listOf(30) }
        }

        /** The camera's auto-exposure range for [rate]: fixed if offered, else one topping out at it. */
        fun cameraFpsRange(
            context: Context,
            front: Boolean,
            rate: Int,
        ): Range<Int>? {
            val manager = context.getSystemService(CameraManager::class.java) ?: return null
            val facing = if (front) CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
            val ranges =
                manager.cameraIdList
                    .map(manager::getCameraCharacteristics)
                    .firstOrNull { it.get(CameraCharacteristics.LENS_FACING) == facing }
                    ?.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
                    .orEmpty()
            return ranges.firstOrNull { it.lower == rate && it.upper == rate }
                ?: ranges.filter { it.upper == rate }.maxByOrNull { it.lower }
        }

        private fun frontCameraSizes(context: Context): List<Size> {
            val manager = context.getSystemService(CameraManager::class.java) ?: return emptyList()
            return manager.cameraIdList
                .map(manager::getCameraCharacteristics)
                .filter { it.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT }
                .flatMap {
                    it
                        .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                        ?.getOutputSizes(SurfaceTexture::class.java)
                        ?.toList()
                        .orEmpty()
                }
        }
    }
}

/**
 * The camera streams into [GlRenderer]'s GPU texture; a small analysis stream
 * feeds the person segmentation only while a background is active.
 *
 * In dual mode both cameras run at once (CameraX concurrent cameras, only on
 * devices that support it); [front] then says which one fills the frame.
 *
 * Public methods are called on the main thread.
 */
class CameraPipeline(
    private val context: Context,
    textures: TextureRegistry,
    val resolution: OutputResolution,
    val frameRate: Int,
) : LifecycleOwner {
    private val lifecycleRegistry = LifecycleRegistry(this)
    override val lifecycle: Lifecycle get() = lifecycleRegistry

    /** More frames need more bits for the same quality. */
    val bitRate: Int get() = if (frameRate > 30) resolution.bitRate * 3 / 2 else resolution.bitRate

    private val producer = textures.createSurfaceProducer()
    val textureId: Long get() = producer.id()

    private val renderer = GlRenderer(context, resolution, frameRate)
    private val analysisExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private var cameraProvider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    private var front = true
    private var dual = false
    private var dualCameras: Map<Boolean, Camera> = emptyMap()

    @Volatile private var segmentationEnabled = false
    private var segmenter: PersonSegmenter? = null
    private var segmenterUnavailable = false
    private var analysisBitmap: Bitmap? = null
    private var maskBitmap: Bitmap? = null

    // The last analysis geometry logged (size, rotation, crop), so it is logged once per change.
    private var loggedAnalysisGeometry: String? = null

    /** Looks for a hand in the analysed camera while on (see [setHandTracking]). */
    @Volatile private var handTracking = false
    private var handTracker: HandTracker? = null
    private var handTrackerUnavailable = false
    private var lastHandMs = 0L

    /** Face landmarks feed the engine beauty effects while any is active. */
    @Volatile private var faceNeeded = false
    private var faceTracker: LiveFaceTracker? = null
    private var faceTrackerUnavailable = false
    private var faceBitmap: Bitmap? = null
    private val cropPaint = Paint(Paint.FILTER_BITMAP_FLAG)

    /** Gets each hand reading (42 numbers, x and y per joint) or null. Analysis thread. */
    @Volatile var onHand: ((List<Double>?) -> Unit)? = null

    // Our own lifecycle stays RESUMED while the app is visible, so CameraX
    // would keep the camera open in the background. HyperOS revokes it there
    // and, back in the foreground, no frames arrive (the preview freezes). So
    // the camera is closed on the process going to the background and
    // reopened when it returns. Main thread.
    private val mainHandler = Handler(Looper.getMainLooper())
    private var released = false
    private var inBackground = false
    private val processObserver =
        LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_STOP -> enterBackground()
                Lifecycle.Event.ON_START -> enterForeground()
                else -> Unit
            }
        }

    // Stall recovery (see [GlRenderer.onStalled]): rebinds at most every
    // [REBIND_BACKOFF_MS]. Main thread.
    private var lastRebindMs = 0L
    private var rebindPending = false

    fun start(
        front: Boolean,
        callback: (Exception?) -> Unit,
    ) {
        this.front = front
        producer.setSize(renderer.previewWidth, renderer.previewHeight)
        producer.setCallback(
            object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() = renderer.setPreviewSurface(producer.surface)

                override fun onSurfaceCleanup() = renderer.setPreviewSurface(null)
            },
        )
        renderer.setPreviewSurface(producer.surface)
        renderer.onStalled = { mainHandler.post(::scheduleRebind) }
        // Started from the background (rare): bind now, open on ON_START.
        val processLifecycle = ProcessLifecycleOwner.get().lifecycle
        if (processLifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
            lifecycleRegistry.currentState = Lifecycle.State.RESUMED
        } else {
            enterBackground()
        }
        // Replays the events up to the current state; ON_START is a no-op then.
        processLifecycle.addObserver(processObserver)

        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            try {
                cameraProvider = future.get()
                bindCamera()
                callback(null)
            } catch (e: Exception) {
                callback(e)
            }
        }, ContextCompat.getMainExecutor(context))
    }

    /** Works while recording; in dual mode it swaps the two cameras. */
    fun switchCamera() {
        setTorch(false)
        front = !front
        if (dual) {
            camera = dualCameras[front]
            renderer.setLayout(true, slotOf(front))
        } else {
            // The mask belongs to the previous camera. (In dual mode the front
            // camera stays the segmented one, so its mask still applies.)
            renderer.clearMask()
            bindCamera()
        }
    }

    /** Binds one or both cameras; on failure goes back to one and reports it. Not while recording. */
    fun setDual(
        enabled: Boolean,
        callback: (Exception?) -> Unit,
    ) {
        if (enabled == dual) return callback(null)
        dual = enabled
        // The segmented camera may change (dual segments the front one only).
        renderer.clearMask()
        try {
            bindCamera()
            callback(null)
        } catch (e: Exception) {
            Log.w(TAG, "Dual camera failed", e)
            dual = false
            bindCamera()
            callback(e)
        }
    }

    /** Fractions of the frame, top-left origin. */
    fun setPictureInPicture(
        left: Float,
        top: Float,
        width: Float,
        height: Float,
    ) = renderer.setPictureInPicture(left, top, width, height)

    /** [fraction] 0..1 across the camera's zoom range. */
    fun setZoom(fraction: Float) {
        camera?.cameraControl?.setLinearZoom(fraction.coerceIn(0f, 1f))
    }

    /** Whether the camera filling the frame has a torch (back cameras). */
    fun torchAvailable() = camera?.cameraInfo?.hasFlashUnit() == true

    fun setTorch(on: Boolean) {
        if (torchAvailable()) camera?.cameraControl?.enableTorch(on)
    }

    /**
     * Starts or stops hand detection. It runs on the camera that is analysed:
     * the main one, or the front one in dual mode.
     */
    fun setHandTracking(enabled: Boolean) {
        handTracking = enabled
    }

    fun setBackground(background: Background?) {
        segmentationEnabled = background != null
        renderer.setBackground(background)
    }

    /** Smoothing and tone lift of the front camera; null or the identity turns it off. */
    fun setBeauty(beauty: Beauty?) = renderer.setBeauty(beauty)

    /**
     * The beauty_engine sliders (makeup, reshape, retouch, skin) rendered
     * natively per frame; empty or all-zero turns them off. Face tracking
     * runs only while something is active.
     */
    fun setEngineBeauty(
        params: Map<String, Float>,
        colors: Map<String, Int>,
    ) {
        faceNeeded = params.values.any { it > 1e-3 }
        renderer.setEngineBeauty(params, colors)
    }

    /** Composited-frame tap for the Dart live overlay; see [GlRenderer.setPreviewFrames]. */
    fun setPreviewFrames(enabled: Boolean) = renderer.setPreviewFrames(enabled)

    /** Receives tapped frames (BGRA, top-down) on the GL thread. */
    var onPreviewFrame: ((ByteArray, Int, Int, Long) -> Unit)?
        get() = renderer.onPreviewFrame
        set(value) {
            renderer.onPreviewFrame = value
        }

    fun startSegment(callback: (kotlin.Result<Unit>) -> Unit) = renderer.startRecording(callback)

    fun stopSegment(callback: (kotlin.Result<RecordedSegment>) -> Unit) = renderer.stopRecording(callback)

    /** Current composited frame as a JPEG at the recording resolution; [callback] gets its path. */
    fun takePhoto(callback: (kotlin.Result<PhotoResult>) -> Unit) = renderer.takePhoto(callback)

    fun release() {
        released = true
        ProcessLifecycleOwner.get().lifecycle.removeObserver(processObserver)
        renderer.onStalled = null
        mainHandler.removeCallbacksAndMessages(null)
        lifecycleRegistry.currentState = Lifecycle.State.DESTROYED
        cameraProvider?.unbindAll()
        handTracking = false
        analysisExecutor.execute {
            segmenter?.close()
            segmenter = null
            handTracker?.close()
            handTracker = null
            faceTracker?.close()
            faceTracker = null
        }
        analysisExecutor.shutdown()
        renderer.release()
        producer.release()
    }

    /**
     * Closes the camera (CameraX follows our lifecycle down to CREATED) and
     * frees what holds the microphone and codecs. A segment being recorded
     * keeps its encoder; Dart stops it on leaving the foreground.
     */
    private fun enterBackground() {
        if (released || inBackground) return
        inBackground = true
        setTorch(false)
        lifecycleRegistry.currentState = Lifecycle.State.CREATED
        renderer.releasePreparedRecorder()
        renderer.setBackgroundPaused(true)
    }

    /** Reopens the camera onto the same textures; the bound use cases resume. */
    private fun enterForeground() {
        if (released || !inBackground) return
        inBackground = false
        lifecycleRegistry.currentState = Lifecycle.State.RESUMED
        renderer.prepareRecorder()
        renderer.setBackgroundPaused(false)
    }

    /** Rebinds the cameras after a stall, waiting out [REBIND_BACKOFF_MS] since the last attempt. */
    private fun scheduleRebind() {
        if (released || rebindPending) return
        rebindPending = true
        val wait = (lastRebindMs + REBIND_BACKOFF_MS - SystemClock.uptimeMillis()).coerceAtLeast(0L)
        mainHandler.postDelayed({
            rebindPending = false
            // In the background the camera is closed on purpose; ON_START reopens it.
            if (released || inBackground || cameraProvider == null) return@postDelayed
            lastRebindMs = SystemClock.uptimeMillis()
            Log.w(TAG, "camera stalled, rebinding")
            try {
                bindCamera()
            } catch (e: Exception) {
                // The next stall tries again.
                Log.w(TAG, "Rebind failed", e)
            }
        }, wait)
    }

    private fun bindCamera() {
        val provider = cameraProvider ?: return
        if (dual) return bindBothCameras(provider)
        dualCameras = emptyMap()
        renderer.setLayout(false, 0)
        val preview =
            Preview
                .Builder()
                .setResolutionSelector(
                    ResolutionSelector
                        .Builder()
                        .setAspectRatioStrategy(AspectRatioStrategy.RATIO_16_9_FALLBACK_AUTO_STRATEGY)
                        .setResolutionStrategy(
                            ResolutionStrategy(
                                Size(resolution.height, resolution.width),
                                ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER,
                            ),
                        ).build(),
                ).apply { OutputResolution.cameraFpsRange(context, front, frameRate)?.let { setTargetFrameRate(it) } }
                .build()
        val mirror = front
        preview.setSurfaceProvider(ContextCompat.getMainExecutor(context)) { request ->
            renderer.provideCameraSurface(request, mirror)
        }

        val analysis =
            ImageAnalysis
                .Builder()
                .setResolutionSelector(
                    ResolutionSelector
                        .Builder()
                        .setResolutionStrategy(
                            ResolutionStrategy(
                                ANALYSIS_SIZE,
                                ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER,
                            ),
                        ).build(),
                ).setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888)
                .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                .build()
        analysis.setAnalyzer(analysisExecutor) { analyze(it, mirror) }

        val selector = if (front) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA
        provider.unbindAll()
        camera = provider.bindToLifecycle(this, selector, preview, analysis)
    }

    /**
     * Back camera into slot 0, front into slot 1. Segmentation streams are
     * added when the device allows them with two cameras; otherwise only the
     * previews run (and backgrounds don't apply).
     */
    private fun bindBothCameras(provider: ProcessCameraProvider) {
        val pair =
            provider.availableConcurrentCameraInfos.firstOrNull { infos ->
                infos.any { it.lensFacing == CameraSelector.LENS_FACING_FRONT } &&
                    infos.any { it.lensFacing == CameraSelector.LENS_FACING_BACK }
            } ?: throw IllegalStateException(
                "No front + back concurrent cameras in " +
                    provider.availableConcurrentCameraInfos.map { infos -> infos.map { it.lensFacing } },
            )

        fun config(
            lensFront: Boolean,
            withAnalysis: Boolean,
        ): ConcurrentCamera.SingleCameraConfig {
            val facing = if (lensFront) CameraSelector.LENS_FACING_FRONT else CameraSelector.LENS_FACING_BACK
            val selector = pair.first { it.lensFacing == facing }.cameraSelector
            val preview =
                Preview
                    .Builder()
                    .setResolutionSelector(
                        ResolutionSelector
                            .Builder()
                            .setAspectRatioStrategy(AspectRatioStrategy.RATIO_16_9_FALLBACK_AUTO_STRATEGY)
                            .setResolutionStrategy(
                                ResolutionStrategy(
                                    DUAL_PREVIEW_SIZE,
                                    ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER,
                                ),
                            ).build(),
                    ).build()
            preview.setSurfaceProvider(ContextCompat.getMainExecutor(context)) { request ->
                renderer.provideCameraSurface(request, lensFront, slotOf(lensFront))
            }
            val group = UseCaseGroup.Builder().addUseCase(preview)
            if (withAnalysis) {
                val analysis =
                    ImageAnalysis
                        .Builder()
                        .setResolutionSelector(
                            ResolutionSelector
                                .Builder()
                                .setResolutionStrategy(
                                    ResolutionStrategy(
                                        ANALYSIS_SIZE,
                                        ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER,
                                    ),
                                ).build(),
                        ).setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888)
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .build()
                // Only the front camera, the one filming the person, is
                // segmented: the background effect follows it (GlRenderer).
                analysis.setAnalyzer(analysisExecutor) { image ->
                    if (lensFront) analyze(image, mirror = true) else image.close()
                }
                group.addUseCase(analysis)
            }
            return ConcurrentCamera.SingleCameraConfig(selector, group.build(), this)
        }

        renderer.setLayout(true, slotOf(front))
        val bound =
            listOf(true, false).firstNotNullOfOrNull { withAnalysis ->
                provider.unbindAll()
                try {
                    provider.bindToLifecycle(listOf(config(false, withAnalysis), config(true, withAnalysis)))
                } catch (e: Exception) {
                    Log.w(TAG, "Concurrent cameras (analysis=$withAnalysis) failed", e)
                    null
                }
            } ?: throw IllegalStateException("Cannot bind both cameras")
        // Same order as the configs: back, then front.
        dualCameras = mapOf(false to bound.cameras[0], true to bound.cameras[1])
        camera = dualCameras[front]
    }

    private fun analyze(
        image: ImageProxy,
        mirror: Boolean,
    ) = image.use {
            val now = SystemClock.uptimeMillis()
            val hands = handTracking && now - lastHandMs >= HAND_INTERVAL_MS
            val face = faceNeeded
            if (!segmentationEnabled && !hands && !face) return@use
            try {
                logAnalysisGeometry(it, mirror)
                val bitmap = copyToBitmap(it)
                if (hands) {
                    lastHandMs = now
                    trackHand(bitmap, it.imageInfo.rotationDegrees)
                }
                if (face) trackFace(bitmap, it.imageInfo.rotationDegrees, mirror, now)
                if (!segmentationEnabled) return@use
                val mask = segment(bitmap, it.imageInfo.rotationDegrees) ?: return@use
                renderer.submitMask(mask)
            } catch (e: Exception) {
                Log.w(TAG, "Analysis failed", e)
            }
        }

    /**
     * Detects face landmarks on [frame] (sensor orientation) and hands them to
     * the renderer. The frame is cropped upright like the person mask, but
     * mirrored when [mirror]: GlRenderer draws the camera mirrored exactly
     * when its stream is (the front camera), so the normalized landmarks are
     * in preview space and land directly on the composited frame.
     */
    private fun trackFace(
        frame: Bitmap,
        rotationDegrees: Int,
        mirror: Boolean,
        timestampMs: Long,
    ) {
        if (faceTrackerUnavailable) return
        val tracker =
            faceTracker ?: try {
                LiveFaceTracker(context).also { faceTracker = it }
            } catch (e: Exception) {
                Log.e(TAG, "Live face tracking unavailable", e)
                faceTrackerUnavailable = true
                return
            }
        val crop = uprightCrop(frame, rotationDegrees, mirror)
        val bitmap =
            faceBitmap?.takeIf { it.width == crop.width && it.height == crop.height }
                ?: Bitmap.createBitmap(crop.width, crop.height, Bitmap.Config.ARGB_8888).also { faceBitmap = it }
        Canvas(bitmap).drawBitmap(frame, crop.matrix, cropPaint)
        val points = tracker.track(bitmap, timestampMs)
        renderer.setFace(points?.copyOf(), tracker.yaw, timestampMs)
    }

    /**
     * Where [frame] (sensor orientation) lands when drawn upright, mirrored
     * when [mirror], and center-cropped to the output's aspect: the region the
     * composited frame shows, since CameraX streams share the field of view's
     * center (a 4:3 analysis frame is wider than the 16:9 preview in
     * portrait). Draw with [UprightCrop.matrix] into a
     * [UprightCrop.width]×[UprightCrop.height] bitmap.
     */
    private fun uprightCrop(
        frame: Bitmap,
        rotationDegrees: Int,
        mirror: Boolean,
    ): UprightCrop {
        val sideways = rotationDegrees % 180 != 0
        val uprightWidth = if (sideways) frame.height else frame.width
        val uprightHeight = if (sideways) frame.width else frame.height
        val aspect = resolution.width.toFloat() / resolution.height
        val width = minOf(uprightWidth.toFloat(), uprightHeight * aspect).roundToInt().coerceAtLeast(1)
        val height = minOf(uprightHeight.toFloat(), uprightWidth / aspect).roundToInt().coerceAtLeast(1)
        val matrix =
            Matrix().apply {
                postTranslate(-frame.width / 2f, -frame.height / 2f)
                postRotate(rotationDegrees.toFloat())
                if (mirror) postScale(-1f, 1f)
                postTranslate(width / 2f, height / 2f)
            }
        return UprightCrop(width, height, matrix)
    }

    private class UprightCrop(
        val width: Int,
        val height: Int,
        val matrix: Matrix,
    )

    /** Logs the analysis stream's geometry once per change (first frame, camera switch). */
    private fun logAnalysisGeometry(
        image: ImageProxy,
        mirror: Boolean,
    ) {
        val geometry =
            "analysis ${image.width}x${image.height} rotation=${image.imageInfo.rotationDegrees} " +
                "crop=${image.cropRect.toShortString()} mirror=$mirror output=${resolution.width}x${resolution.height}"
        if (geometry == loggedAnalysisGeometry) return
        loggedAnalysisGeometry = geometry
        Log.i(TAG, geometry)
    }

    private fun trackHand(
        frame: Bitmap,
        rotationDegrees: Int,
    ) {
        if (handTrackerUnavailable) return
        val tracker =
            handTracker ?: try {
                HandTracker(context).also { handTracker = it }
            } catch (e: Exception) {
                Log.e(TAG, "Hand tracking unavailable", e)
                handTrackerUnavailable = true
                return
            }
        val reading = tracker.detect(frame, rotationDegrees)
        if (handTracking) onHand?.invoke(reading)
    }

    /** Copies the RGBA frame into a reused bitmap, in sensor orientation. */
    private fun copyToBitmap(image: ImageProxy): Bitmap {
        val plane = image.planes[0]
        if (plane.pixelStride != 4 || plane.rowStride != image.width * 4) {
            return image.toBitmap()
        }
        val bitmap =
            analysisBitmap?.takeIf { it.width == image.width && it.height == image.height }
                ?: Bitmap
                    .createBitmap(image.width, image.height, Bitmap.Config.ARGB_8888)
                    .also { analysisBitmap = it }
        plane.buffer.rewind()
        bitmap.copyPixelsFromBuffer(plane.buffer)
        return bitmap
    }

    /**
     * Segments [frame] (sensor orientation) over the same upright crop as the
     * composited frame, unmirrored: GlRenderer flips the mask to match however
     * the camera ends up drawn, so it never has to guess the HAL's mirroring.
     */
    private fun segment(
        frame: Bitmap,
        rotationDegrees: Int,
    ): Mask? {
        if (segmenterUnavailable) return null
        val segmenter =
            segmenter ?: try {
                PersonSegmenter(context).also { segmenter = it }
            } catch (e: Exception) {
                // Keep the camera running without background replacement.
                Log.e(TAG, "Segmentation unavailable", e)
                segmenterUnavailable = true
                return null
            }
        val crop = uprightCrop(frame, rotationDegrees, mirror = false)
        val bitmap =
            maskBitmap?.takeIf { it.width == crop.width && it.height == crop.height }
                ?: Bitmap.createBitmap(crop.width, crop.height, Bitmap.Config.ARGB_8888).also { maskBitmap = it }
        Canvas(bitmap).drawBitmap(frame, crop.matrix, cropPaint)
        return segmenter.segment(bitmap)
    }

    companion object {
        private const val TAG = "bg_camera"

        // The model works at 256 px; a small stream keeps segmentation cheap.
        private val ANALYSIS_SIZE = Size(640, 480)

        // About ten hand readings a second are enough for gestures.
        private const val HAND_INTERVAL_MS = 100L

        // Minimum time between two stall rebinds.
        private const val REBIND_BACKOFF_MS = 1000L

        // Concurrent cameras are limited to about 1080p per stream.
        private val DUAL_PREVIEW_SIZE = Size(1920, 1080)

        private fun slotOf(front: Boolean) = if (front) 1 else 0

        /**
         * Whether the device can stream a front and a back camera at once. The
         * system feature alone isn't enough (the emulator declares it without
         * any usable pair), so the camera service is asked for one.
         */
        fun dualSupported(context: Context): Boolean {
            if (android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.R) return false
            if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_CONCURRENT)) return false
            val manager = context.getSystemService(CameraManager::class.java) ?: return false
            return runCatching {
                manager.concurrentCameraIds.any { ids ->
                    val facings = ids.map { manager.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) }
                    CameraCharacteristics.LENS_FACING_FRONT in facings && CameraCharacteristics.LENS_FACING_BACK in facings
                }
            }.getOrDefault(false)
        }
    }
}

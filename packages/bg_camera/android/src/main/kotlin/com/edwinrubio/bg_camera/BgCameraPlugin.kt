package com.edwinrubio.bg_camera

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import io.flutter.view.TextureRegistry
import java.io.File
import java.util.concurrent.Executors

/** BgCameraPlugin */
class BgCameraPlugin :
    FlutterPlugin,
    ActivityAware,
    PluginRegistry.RequestPermissionsResultListener,
    MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private lateinit var textures: TextureRegistry
    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var pipeline: CameraPipeline? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingPermissionResult: Result? = null
    private lateinit var handsChannel: EventChannel

    /** Where hand readings go while Dart listens to `bg_camera/hands`. Main thread. */
    private var handSink: EventChannel.EventSink? = null
    private lateinit var speechChannel: EventChannel

    /**
     * Listener of `bg_camera/speech`. Voice follow is not implemented on Android
     * yet, so nothing is ever sent; it is kept so listening does not fail.
     */
    private var speechSink: EventChannel.EventSink? = null

    /** Serves `beauty_studio/face_landmarker` for the beauty editor. */
    private var faceTracker: FaceTracker? = null

    /** Frame-by-frame segment retouching for the Dart neural stage. */
    private val retoucher = VideoRetoucher()
    private lateinit var framesChannel: EventChannel
    private lateinit var reactionChannel: EventChannel
    private var reactionSink: EventChannel.EventSink? = null

    /** Listener of `bg_camera/frames`. Main thread. */
    private var frameSink: EventChannel.EventSink? = null

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        context = flutterPluginBinding.applicationContext
        textures = flutterPluginBinding.textureRegistry
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, "bg_camera")
        channel.setMethodCallHandler(this)
        faceTracker = FaceTracker(context, flutterPluginBinding.binaryMessenger)
        handsChannel = EventChannel(flutterPluginBinding.binaryMessenger, "bg_camera/hands")
        handsChannel.setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(
                    arguments: Any?,
                    events: EventChannel.EventSink,
                ) {
                    handSink = events
                }

                override fun onCancel(arguments: Any?) {
                    handSink = null
                }
            },
        )
        framesChannel = EventChannel(flutterPluginBinding.binaryMessenger, "bg_camera/frames")
        framesChannel.setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(
                    arguments: Any?,
                    events: EventChannel.EventSink,
                ) {
                    frameSink = events
                }

                override fun onCancel(arguments: Any?) {
                    frameSink = null
                }
            },
        )
        reactionChannel = EventChannel(flutterPluginBinding.binaryMessenger, "bg_camera/reaction")
        reactionChannel.setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(
                    arguments: Any?,
                    events: EventChannel.EventSink,
                ) {
                    reactionSink = events
                }

                override fun onCancel(arguments: Any?) {
                    reactionSink = null
                }
            },
        )
        speechChannel = EventChannel(flutterPluginBinding.binaryMessenger, "bg_camera/speech")
        speechChannel.setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(
                    arguments: Any?,
                    events: EventChannel.EventSink,
                ) {
                    speechSink = events
                }

                override fun onCancel(arguments: Any?) {
                    speechSink = null
                }
            },
        )
    }

    override fun onMethodCall(
        call: MethodCall,
        result: Result
    ) {
        when (call.method) {
            "requestPermissions" -> requestPermissions(result)
            "openAppSettings" -> {
                val intent =
                    Intent(
                        android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", context.packageName, null),
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
                result.success(null)
            }
            "supportedResolutions" -> result.success(OutputResolution.supported(context).map { it.name })
            "initialize" -> {
                val resolution =
                    OutputResolution.entries.firstOrNull { it.name == call.argument<String>("resolution") }
                        ?: OutputResolution.p1080
                initialize(
                    call.argument<String>("lens") != "back",
                    resolution,
                    call.argument<Int>("frameRate") ?: 30,
                    call.argument<Boolean>("clearLeftovers") ?: true,
                    result,
                )
            }
            "supportedFrameRates" -> {
                val resolution =
                    OutputResolution.entries.firstOrNull { it.name == call.argument<String>("resolution") }
                        ?: OutputResolution.p1080
                worker.execute {
                    val rates = OutputResolution.supportedFrameRates(context, resolution)
                    mainHandler.post { result.success(rates) }
                }
            }
            "setZoom" -> withPipeline(result) {
                it.setZoom(call.argument<Double>("fraction")?.toFloat() ?: 0f)
                result.success(null)
            }
            "subtitlesSupported" -> result.success(false)
            "shareToApp" -> shareToApp(call.argument("path"), call.argument("app"), result)
            "setBackground" ->
                setBackground(
                    call.argument("type"),
                    call.argument("path"),
                    call.argument<Double>("blurStrength") ?: 0.5,
                    result,
                )
            "setBeauty" -> withPipeline(result) { pipeline ->
                pipeline.setBeauty(
                    Beauty(
                        (call.argument<Double>("smoothing") ?: 0.0).toFloat(),
                        (call.argument<Double>("brightness") ?: 0.0).toFloat(),
                    ),
                )
                result.success(null)
            }
            "setPreviewFrames" -> withPipeline(result) { pipeline ->
                pipeline.setPreviewFrames(call.argument<Boolean>("enabled") ?: false)
                result.success(null)
            }
            "retouchBegin" -> {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("retouch_failed", "Missing path", null)
                } else {
                    retoucher.begin(path) { outcome -> replyRetouch(result, outcome) }
                }
            }
            "retouchNext" -> withRetouchId(call, result) { id ->
                retoucher.next(id) { outcome -> replyRetouch(result, outcome) }
            }
            "retouchWrite" -> withRetouchId(call, result) { id ->
                val image = call.argument<ByteArray>("image")
                val ptsMs = call.argument<Number>("ptsMs")?.toLong()
                if (image == null || ptsMs == null) {
                    result.error("retouch_failed", "Missing image or ptsMs", null)
                } else {
                    retoucher.write(id, image, ptsMs) { outcome -> replyRetouch(result, outcome) }
                }
            }
            "retouchFinish" -> withRetouchId(call, result) { id ->
                retoucher.finish(id) { outcome -> replyRetouch(result, outcome) }
            }
            "retouchCancel" -> withRetouchId(call, result) { id ->
                retoucher.cancel(id)
                result.success(null)
            }
            "setEngineBeauty" -> withPipeline(result) { pipeline ->
                pipeline.setEngineBeauty(
                    call.argument<Map<String, Number>>("params").orEmpty().mapValues { it.value.toFloat() },
                    call.argument<Map<String, Number>>("colors").orEmpty().mapValues { it.value.toInt() },
                )
                result.success(null)
            }
            "dualCameraSupported" -> result.success(CameraPipeline.dualSupported(context))
            "dualCameraResolutions" -> result.success(OutputResolution.dualSupported(context).map { it.name })
            "setDualCamera" -> withPipeline(result) { pipeline ->
                pipeline.setDual(call.argument<Boolean>("enabled") ?: false) { error ->
                    if (error == null) {
                        result.success(null)
                    } else {
                        result.error("dual_failed", error.message, null)
                    }
                }
            }
            "setPictureInPicture" -> withPipeline(result) { pipeline ->
                pipeline.setPictureInPicture(
                    (call.argument<Double>("x") ?: 0.0).toFloat(),
                    (call.argument<Double>("y") ?: 0.0).toFloat(),
                    (call.argument<Double>("width") ?: 0.0).toFloat(),
                    (call.argument<Double>("height") ?: 0.0).toFloat(),
                )
                result.success(null)
            }
            "switchCamera" -> withPipeline(result) {
                it.switchCamera()
                result.success(null)
            }
            "torchAvailable" -> withPipeline(result) { result.success(it.torchAvailable()) }
            "setTorch" -> withPipeline(result) {
                it.setTorch(call.argument<Boolean>("on") ?: false)
                result.success(null)
            }
            "setHandTracking" -> withPipeline(result) {
                it.setHandTracking(call.argument<Boolean>("enabled") ?: false)
                result.success(null)
            }
            "setVoiceFollow" ->
                result.error("speech_unsupported", "Voice follow is not implemented on Android yet", null)
            "importVideo" -> withPipeline(result) { pipeline ->
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("import_failed", "Missing path", null)
                    return@withPipeline
                }
                SegmentImporter.import(context, path, pipeline.resolution, pipeline.frameRate, pipeline.bitRate) { outcome ->
                    replySegment(result, outcome, "import_failed")
                }
            }
            "startSegment" -> withPipeline(result) {
                it.startSegment { outcome ->
                    mainHandler.post {
                        outcome.fold(
                            { result.success(null) },
                            { error -> result.error("record_failed", error.message, null) },
                        )
                    }
                }
            }
            "stopSegment" -> withPipeline(result) {
                it.stopSegment { outcome ->
                    mainHandler.post { replySegment(result, outcome, "record_failed") }
                }
            }
            "takePhoto" -> withPipeline(result) {
                it.takePhoto { outcome ->
                    mainHandler.post {
                        outcome.fold(
                            { photo ->
                                result.success(mapOf("path" to photo.path, "thumbnailPath" to photo.thumbnailPath))
                            },
                            { error -> result.error("photo_failed", error.message, null) },
                        )
                    }
                }
            }
            "updatePhoto" -> updatePhoto(call.argument("path"), call.argument("png"), result)
            "mergeSegments" -> {
                val pieces =
                    call.argument<List<Map<String, Any?>>>("segments").orEmpty().map { segment ->
                        SegmentPiece(
                            path = segment["path"] as String,
                            startUs = ((segment["startMs"] as? Number)?.toLong() ?: 0L) * 1000,
                            endUs = (segment["endMs"] as? Number)?.toLong()?.times(1000),
                        )
                    }
                val bitRate = pipeline?.bitRate ?: OutputResolution.p1080.bitRate
                SegmentMerger.merge(context, pieces, bitRate) { outcome ->
                    outcome.fold(
                        { path -> result.success(path) },
                        { error -> result.error("merge_failed", error.message, null) },
                    )
                }
            }
            "setReaction" -> withPipeline(result) { pipeline ->
                val path = call.argument<String>("path")
                val video = pipeline.setReaction(path?.let { Uri.fromFile(File(it)) })
                if (video == null) {
                    result.success(mapOf("durationMs" to 0))
                    return@withPipeline
                }
                video.onProgress = { positionMs, ended ->
                    reactionSink?.success(mapOf("positionMs" to positionMs.toInt(), "ended" to ended))
                }
                // The duration is known once the player is ready; answer then.
                waitForDuration(video, result, triesLeft = 40)
            }
            "changeSpeed" -> {
                val path = call.argument<String>("path")
                val speed = call.argument<Number>("speed")?.toFloat()
                if (path == null || speed == null) {
                    result.error("speed_failed", "Missing path or speed", null)
                } else {
                    SpeedChanger.change(context, path, speed) { outcome ->
                        outcome.fold(
                            { out -> result.success(out) },
                            { error -> result.error("speed_failed", error.message, null) },
                        )
                    }
                }
            }
            "dispose" -> {
                dispose()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        dispose()
        worker.shutdown()
        channel.setMethodCallHandler(null)
        handsChannel.setStreamHandler(null)
        framesChannel.setStreamHandler(null)
        frameSink = null
        speechChannel.setStreamHandler(null)
        speechSink = null
        retoucher.release()
        faceTracker?.close()
        faceTracker = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != PERMISSIONS_REQUEST_CODE) return false
        pendingPermissionResult?.success(grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED })
        pendingPermissionResult = null
        return true
    }

    private fun requestPermissions(result: Result) {
        val missing = PERMISSIONS.filter { context.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        val activity: Activity? = activityBinding?.activity
        when {
            missing.isEmpty() -> result.success(true)
            activity == null -> result.error("no_activity", "Permissions need a foreground activity", null)
            pendingPermissionResult != null -> result.error("busy", "A permission request is already running", null)
            else -> {
                pendingPermissionResult = result
                activity.requestPermissions(missing.toTypedArray(), PERMISSIONS_REQUEST_CODE)
            }
        }
    }

    private fun initialize(
        front: Boolean,
        resolution: OutputResolution,
        frameRate: Int,
        clearLeftovers: Boolean,
        result: Result,
    ) {
        dispose()
        // A reopened camera (resume, settings change) keeps the session's
        // recorded fragments; only a fresh session sweeps leftovers.
        if (clearLeftovers) Recordings.clear(context)
        val pipeline = CameraPipeline(context, textures, resolution, frameRate)
        pipeline.onHand = { reading -> mainHandler.post { handSink?.success(reading) } }
        pipeline.onPreviewFrame = { bytes, width, height, timestampMs ->
            mainHandler.post {
                frameSink?.success(
                    mapOf(
                        "image" to bytes,
                        "width" to width,
                        "height" to height,
                        "timestampMs" to timestampMs,
                    ),
                )
            }
        }
        this.pipeline = pipeline
        pipeline.start(front) { error ->
            if (error != null) {
                dispose()
                result.error("camera_unavailable", error.message, null)
            } else {
                result.success(
                    mapOf(
                        "textureId" to pipeline.textureId,
                        "width" to resolution.width,
                        "height" to resolution.height,
                    ),
                )
            }
        }
    }

    private fun setBackground(
        type: String?,
        path: String?,
        blurStrength: Double,
        result: Result,
    ) = withPipeline(result) { pipeline ->
        when {
            type == "image" && path != null -> worker.execute {
                val bitmap = BitmapLoader.load(File(path), maxSide = 1920)
                mainHandler.post {
                    if (bitmap == null) {
                        result.error("bad_background", "Cannot read image $path", null)
                    } else {
                        pipeline.setBackground(Background.Image(bitmap))
                        result.success(null)
                    }
                }
            }
            type == "blur" -> {
                pipeline.setBackground(Background.Blur(blurStrength.toFloat()))
                result.success(null)
            }
            type == "video" && path != null -> {
                pipeline.setBackground(Background.Video(Uri.fromFile(File(path))))
                result.success(null)
            }
            else -> {
                pipeline.setBackground(null)
                result.success(null)
            }
        }
    }

    /** Sends the video to TikTok, Instagram or YouTube; the chooser if not installed. */
    private fun shareToApp(
        path: String?,
        app: String?,
        result: Result,
    ) {
        val activity = activityBinding?.activity
        if (path == null || app == null || activity == null) {
            result.error("share_failed", "Nothing to share", null)
            return
        }
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.bg_camera.files", File(path))
        // The app's own "share a video" entry (Instagram then asks Reels,
        // Feed, Stories or Direct; YouTube opens its upload/Shorts screen).
        val send =
            Intent(Intent.ACTION_SEND).apply {
                type = "video/mp4"
                putExtra(Intent.EXTRA_STREAM, uri)
                // The grant travels with ClipData on Android 10+.
                clipData = ClipData.newRawUri(null, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        val target =
            SHARE_PACKAGES[app].orEmpty().firstOrNull { pkg ->
                context.packageManager.queryIntentActivities(Intent(send).setPackage(pkg), 0).isNotEmpty()
            }
        if (target == null) {
            result.success("notInstalled")
            return
        }
        try {
            activity.startActivity(send.setPackage(target))
            result.success("opened")
        } catch (e: Exception) {
            result.error("share_failed", e.message, null)
        }
    }

    /** Re-encodes an edited photo over [path] and refreshes its thumbnail, off the main thread. */
    private fun updatePhoto(
        path: String?,
        png: ByteArray?,
        result: Result,
    ) {
        if (path == null || png == null) {
            result.error("update_failed", "Missing path or png", null)
            return
        }
        worker.execute {
            val outcome = runCatching { Photos.replace(path, png) }
            mainHandler.post {
                outcome.fold(
                    { result.success(null) },
                    { error -> result.error("update_failed", error.message, null) },
                )
            }
        }
    }

    /** Answers [result] with the video's duration once the player knows it. */
    private fun waitForDuration(
        video: ReactionVideo,
        result: Result,
        triesLeft: Int,
    ) {
        if (video.durationMs > 0 || triesLeft <= 0) {
            result.success(mapOf("durationMs" to video.durationMs.toInt().coerceAtLeast(0)))
            return
        }
        mainHandler.postDelayed({ waitForDuration(video, result, triesLeft - 1) }, 50)
    }

    private fun replySegment(
        result: Result,
        outcome: kotlin.Result<RecordedSegment>,
        code: String,
    ) = outcome.fold(
        { segment ->
            result.success(
                mapOf(
                    "path" to segment.path,
                    "durationMs" to segment.durationMs,
                    "thumbnailPath" to segment.thumbnailPath,
                    "reactionOffsetMs" to pipeline?.lastReactionOffsetMs?.toInt(),
                ),
            )
        },
        { error -> result.error(code, error.message, null) },
    )

    private fun withRetouchId(
        call: MethodCall,
        result: Result,
        body: (String) -> Unit,
    ) {
        val id = call.argument<String>("id")
        if (id == null) {
            result.error("retouch_failed", "Missing id", null)
        } else {
            body(id)
        }
    }

    /** Retouch callbacks arrive on the session thread; reply on main. */
    private fun replyRetouch(
        result: Result,
        outcome: kotlin.Result<Map<String, Any>>,
    ) = mainHandler.post {
        outcome.fold(
            { map -> result.success(map) },
            { error -> result.error("retouch_failed", error.message, null) },
        )
    }

    private fun withPipeline(result: Result, body: (CameraPipeline) -> Unit) {
        val pipeline = pipeline
        if (pipeline == null) {
            result.error("not_initialized", "Call initialize first", null)
        } else {
            body(pipeline)
        }
    }

    private fun dispose() {
        pipeline?.release()
        pipeline = null
    }

    private companion object {
        const val PERMISSIONS_REQUEST_CODE = 0x6263
        val PERMISSIONS = listOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO)
        val SHARE_PACKAGES =
            mapOf(
                "tiktok" to listOf("com.zhiliaoapp.musically", "com.ss.android.ugc.trill"),
                "instagram" to listOf("com.instagram.android"),
                "youtube" to listOf("com.google.android.youtube"),
            )
    }
}

package com.edwinrubio.bg_camera

import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.view.Surface
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Frame-by-frame retouching of a recorded segment (the Dart side runs the
 * neural blemish stage): decodes the video track to RGBA via a GL surface,
 * hands each frame to Dart, re-encodes the processed frames with their
 * ORIGINAL timestamps, copies the audio track untouched and swaps the file
 * over the segment. Mirrors the iOS VideoRetoucher, capped at a 1920 long
 * side.
 *
 * All session work runs on the session's own thread; the public API takes a
 * callback that is invoked on that thread.
 */
class VideoRetoucher {
    private val sessions = mutableMapOf<String, Session>()

    fun begin(
        path: String,
        callback: (Result<Map<String, Any>>) -> Unit,
    ) {
        val session: Session
        try {
            session = Session(path)
        } catch (e: Exception) {
            callback(Result.failure(e))
            return
        }
        val id = UUID.randomUUID().toString()
        synchronized(sessions) { sessions[id] = session }
        session.handler.post {
            callback(
                runCatching {
                    session.open()
                    mapOf(
                        "id" to id,
                        "width" to session.outWidth,
                        "height" to session.outHeight,
                        "frameCount" to session.frameCount,
                    )
                }.onFailure { remove(id)?.releaseNow() },
            )
        }
    }

    fun next(
        id: String,
        callback: (Result<Map<String, Any>>) -> Unit,
    ) = withSession(id, callback) { it.next() }

    fun write(
        id: String,
        rgba: ByteArray,
        ptsMs: Long,
        callback: (Result<Map<String, Any>>) -> Unit,
    ) = withSession(id, callback) {
        it.write(rgba, ptsMs)
        emptyMap()
    }

    fun finish(
        id: String,
        callback: (Result<Map<String, Any>>) -> Unit,
    ) {
        val session = remove(id) ?: return callback(Result.failure(IllegalStateException("No session $id")))
        session.handler.post {
            callback(runCatching { session.finish() })
            session.releaseNow()
        }
    }

    fun cancel(id: String) {
        val session = remove(id) ?: return
        session.handler.post { session.releaseNow() }
    }

    fun release() {
        val all = synchronized(sessions) { sessions.values.toList().also { sessions.clear() } }
        all.forEach { session -> session.handler.post { session.releaseNow() } }
    }

    private fun remove(id: String): Session? = synchronized(sessions) { sessions.remove(id) }

    private fun withSession(
        id: String,
        callback: (Result<Map<String, Any>>) -> Unit,
        body: (Session) -> Map<String, Any>,
    ) {
        val session = synchronized(sessions) { sessions[id] }
        if (session == null) {
            callback(Result.failure(IllegalStateException("No session $id")))
            return
        }
        session.handler.post { callback(runCatching { body(session) }) }
    }

    private class Session(
        private val path: String,
    ) {
        private val thread = HandlerThread("bg_camera.retouch").apply { start() }
        val handler = Handler(thread.looper)

        // The SurfaceTexture listener needs its own looper: the session
        // thread blocks waiting for the frame.
        private val listenerThread = HandlerThread("bg_camera.retouch.frames").apply { start() }
        private var frameReady: CountDownLatch? = null

        private lateinit var egl: EglCore
        private var decodePass = 0
        private var encodePass = 0
        private var quad: java.nio.FloatBuffer? = null

        private val videoExtractor = MediaExtractor()
        private val audioExtractor = MediaExtractor()
        private var decoder: MediaCodec? = null
        private var encoder: MediaCodec? = null
        private var muxer: MediaMuxer? = null
        private var muxerStarted = false
        private var videoTrack = -1
        private var audioTrack = -1
        private var hasAudio = false
        private var oesTexture = 0
        private var uploadTexture = 0
        private var surfaceTexture: SurfaceTexture? = null
        private var decoderSurface: Surface? = null
        private var encoderSurface: android.opengl.EGLSurface? = null
        private var readTarget = 0
        private var readFramebuffer = 0
        private var pixels: ByteBuffer? = null
        private var rows: ByteArray? = null
        private val stMatrix = FloatArray(16)
        private var inputDone = false
        private var outputDone = false
        private var released = false

        var outWidth = 0
            private set
        var outHeight = 0
            private set
        var frameCount = 0
            private set

        private val output = File(path.removeSuffix(".mp4") + "_retouch.mp4")

        /** Opens the readers and writer; session thread. */
        fun open() {
            videoExtractor.setDataSource(path)
            val videoIndex =
                (0 until videoExtractor.trackCount).firstOrNull {
                    videoExtractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
                } ?: throw IllegalStateException("No video track in $path")
            videoExtractor.selectTrack(videoIndex)
            val format = videoExtractor.getTrackFormat(videoIndex)
            val width = format.getInteger(MediaFormat.KEY_WIDTH)
            val height = format.getInteger(MediaFormat.KEY_HEIGHT)
            val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) else 0L
            val frameRate =
                if (format.containsKey(MediaFormat.KEY_FRAME_RATE)) format.getInteger(MediaFormat.KEY_FRAME_RATE) else 30
            frameCount = (durationUs * frameRate / 1_000_000L).toInt().coerceAtLeast(1)

            // Cap the retouch at a 1920 long side, like iOS: the neural stage
            // upstream can't keep up with 4K anyway.
            val scale = minOf(1f, MAX_LONG_SIDE / maxOf(width, height).toFloat())
            outWidth = ((width * scale).toInt() / 2) * 2
            outHeight = ((height * scale).toInt() / 2) * 2

            egl = EglCore()
            quad =
                ByteBuffer
                    .allocateDirect(GlRenderer.QUAD.size * 4)
                    .order(ByteOrder.nativeOrder())
                    .asFloatBuffer()
                    .put(GlRenderer.QUAD)
                    .apply { position(0) }
            decodePass = Programs.link(VERTEX, DECODE_FRAGMENT)
            encodePass = Programs.link(VERTEX, ENCODE_FRAGMENT)
            oesTexture = GlRenderer.createTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES)
            uploadTexture = GlRenderer.createTexture(GLES20.GL_TEXTURE_2D)
            val ids = IntArray(1)
            GLES20.glGenFramebuffers(1, ids, 0)
            readFramebuffer = ids[0]
            readTarget = GlRenderer.createTexture(GLES20.GL_TEXTURE_2D)
            GLES20.glTexImage2D(
                GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, outWidth, outHeight, 0,
                GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, null,
            )
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, readFramebuffer)
            GLES20.glFramebufferTexture2D(
                GLES20.GL_FRAMEBUFFER, GLES20.GL_COLOR_ATTACHMENT0, GLES20.GL_TEXTURE_2D, readTarget, 0,
            )
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
            pixels = ByteBuffer.allocateDirect(outWidth * outHeight * 4).order(ByteOrder.nativeOrder())

            val st = SurfaceTexture(oesTexture)
            st.setDefaultBufferSize(width, height)
            st.setOnFrameAvailableListener({ frameReady?.countDown() }, Handler(listenerThread.looper))
            surfaceTexture = st
            decoderSurface = Surface(st)
            val mime = format.getString(MediaFormat.KEY_MIME)!!
            decoder =
                MediaCodec.createDecoderByType(mime).apply {
                    configure(format, decoderSurface, null, 0)
                    start()
                }

            val sourceBitRate =
                if (format.containsKey(MediaFormat.KEY_BIT_RATE)) format.getInteger(MediaFormat.KEY_BIT_RATE) else 0
            val floor = if (minOf(outWidth, outHeight) >= 1080) 20_000_000 else 10_000_000
            val encodeFormat =
                MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, outWidth, outHeight).apply {
                    setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                    setInteger(MediaFormat.KEY_BIT_RATE, maxOf(sourceBitRate * 2, floor))
                    setInteger(MediaFormat.KEY_FRAME_RATE, frameRate)
                    setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                }
            encoder =
                MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC).apply {
                    configure(encodeFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                }
            encoderSurface = egl.createWindowSurface(encoder!!.createInputSurface())
            encoder!!.start()

            muxer = MediaMuxer(output.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            audioExtractor.setDataSource(path)
            val audioIndex =
                (0 until audioExtractor.trackCount).firstOrNull {
                    audioExtractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
                }
            if (audioIndex != null) {
                audioExtractor.selectTrack(audioIndex)
                audioTrack = muxer!!.addTrack(audioExtractor.getTrackFormat(audioIndex))
                hasAudio = true
            }
        }

        /** The next decoded frame as tight-row top-down RGBA, or done. */
        fun next(): Map<String, Any> {
            val decoder = decoder ?: throw IllegalStateException("Session closed")
            if (outputDone) return mapOf("done" to true)
            val info = MediaCodec.BufferInfo()
            while (true) {
                if (!inputDone) {
                    val index = decoder.dequeueInputBuffer(TIMEOUT_US)
                    if (index >= 0) {
                        val buffer = decoder.getInputBuffer(index)!!
                        val size = videoExtractor.readSampleData(buffer, 0)
                        if (size < 0) {
                            decoder.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            decoder.queueInputBuffer(index, 0, size, videoExtractor.sampleTime, 0)
                            videoExtractor.advance()
                        }
                    }
                }
                val index = decoder.dequeueOutputBuffer(info, TIMEOUT_US)
                if (index < 0) continue
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                    decoder.releaseOutputBuffer(index, false)
                    outputDone = true
                    return mapOf("done" to true)
                }
                if (info.size == 0) {
                    decoder.releaseOutputBuffer(index, false)
                    continue
                }
                val latch = CountDownLatch(1)
                frameReady = latch
                decoder.releaseOutputBuffer(index, true)
                check(latch.await(FRAME_TIMEOUT_MS, TimeUnit.MILLISECONDS)) { "Decoder frame timed out" }
                frameReady = null

                egl.makePbufferCurrent()
                val st = surfaceTexture!!
                st.updateTexImage()
                st.getTransformMatrix(stMatrix)
                GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, readFramebuffer)
                GLES20.glViewport(0, 0, outWidth, outHeight)
                draw(decodePass, GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTexture, stMatrix)
                val pixels = pixels!!
                pixels.clear()
                GLES20.glReadPixels(0, 0, outWidth, outHeight, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
                GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
                val bytes = ByteArray(outWidth * outHeight * 4)
                pixels.position(0)
                pixels.get(bytes)
                return mapOf(
                    "image" to bytes,
                    "width" to outWidth,
                    "height" to outHeight,
                    "ptsMs" to info.presentationTimeUs / 1000,
                )
            }
        }

        /** Encodes the processed RGBA frame with its original timestamp. */
        fun write(
            rgba: ByteArray,
            ptsMs: Long,
        ) {
            val encoder = encoder ?: throw IllegalStateException("Session closed")
            val surface = encoderSurface ?: throw IllegalStateException("Session closed")
            require(rgba.size >= outWidth * outHeight * 4) { "Frame too small" }
            egl.makeCurrent(surface)
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, uploadTexture)
            val buffer = ByteBuffer.wrap(rgba)
            GLES20.glTexImage2D(
                GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, outWidth, outHeight, 0,
                GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buffer,
            )
            GLES20.glViewport(0, 0, outWidth, outHeight)
            draw(encodePass, GLES20.GL_TEXTURE_2D, uploadTexture, null)
            egl.setPresentationTime(surface, ptsMs * 1_000_000L)
            egl.swapBuffers(surface)
            drainEncoder(endOfStream = false)
        }

        /** Finishes the video, copies the audio, swaps the file over [path]. */
        fun finish(): Map<String, Any> {
            val encoder = encoder ?: throw IllegalStateException("Session closed")
            encoder.signalEndOfInputStream()
            drainEncoder(endOfStream = true)
            val muxer = muxer!!
            check(muxerStarted) { "No frames were written" }
            if (hasAudio) {
                val buffer = ByteBuffer.allocateDirect(1 shl 20)
                val info = MediaCodec.BufferInfo()
                while (true) {
                    val size = audioExtractor.readSampleData(buffer, 0)
                    if (size < 0) break
                    info.set(0, size, audioExtractor.sampleTime, audioExtractor.sampleFlags)
                    muxer.writeSampleData(audioTrack, buffer, info)
                    audioExtractor.advance()
                }
            }
            muxer.stop()
            val original = File(path)
            check(output.renameTo(original)) { "Cannot replace ${original.name}" }
            val thumbnail = Recordings.writeThumbnail(original)
            return buildMap { thumbnail?.let { put("thumbnailPath", it) } }
        }

        /** Moves encoded samples to the muxer; with [endOfStream], waits for EOS. */
        private fun drainEncoder(endOfStream: Boolean) {
            val encoder = encoder ?: return
            val muxer = muxer ?: return
            val info = MediaCodec.BufferInfo()
            var idleRounds = 0
            while (true) {
                val index = encoder.dequeueOutputBuffer(info, if (endOfStream) TIMEOUT_US else 0)
                when {
                    index == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                        if (!endOfStream || ++idleRounds > MAX_IDLE_ROUNDS) return
                    }
                    index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        videoTrack = muxer.addTrack(encoder.outputFormat)
                        muxer.start()
                        muxerStarted = true
                    }
                    index >= 0 -> {
                        val buffer = encoder.getOutputBuffer(index)!!
                        val isConfig = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                        if (!isConfig && info.size > 0 && muxerStarted) {
                            muxer.writeSampleData(videoTrack, buffer, info)
                        }
                        encoder.releaseOutputBuffer(index, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                    }
                }
            }
        }

        private fun draw(
            program: Int,
            target: Int,
            texture: Int,
            matrix: FloatArray?,
        ) {
            GLES20.glUseProgram(program)
            val quad = quad!!
            val position = GLES20.glGetAttribLocation(program, "aPosition")
            val texCoord = GLES20.glGetAttribLocation(program, "aTexCoord")
            quad.position(0)
            GLES20.glVertexAttribPointer(position, 2, GLES20.GL_FLOAT, false, 16, quad)
            GLES20.glEnableVertexAttribArray(position)
            quad.position(2)
            GLES20.glVertexAttribPointer(texCoord, 2, GLES20.GL_FLOAT, false, 16, quad)
            GLES20.glEnableVertexAttribArray(texCoord)
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(target, texture)
            GLES20.glUniform1i(GLES20.glGetUniformLocation(program, "uTex"), 0)
            matrix?.let { GLES20.glUniformMatrix4fv(GLES20.glGetUniformLocation(program, "uMatrix"), 1, false, it, 0) }
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        }

        fun releaseNow() {
            if (released) return
            released = true
            runCatching { decoder?.stop() }
            runCatching { decoder?.release() }
            runCatching { encoder?.stop() }
            runCatching { encoder?.release() }
            runCatching { muxer?.release() }
            decoderSurface?.release()
            surfaceTexture?.release()
            if (::egl.isInitialized) {
                encoderSurface?.let { egl.releaseSurface(it) }
                egl.release()
            }
            videoExtractor.release()
            audioExtractor.release()
            output.delete()
            listenerThread.quitSafely()
            thread.quitSafely()
        }

        private companion object {
            const val MAX_LONG_SIDE = 1920f
            const val TIMEOUT_US = 10_000L
            const val FRAME_TIMEOUT_MS = 2_000L
            const val MAX_IDLE_ROUNDS = 100

            const val VERTEX = """
                attribute vec4 aPosition;
                attribute vec2 aTexCoord;
                varying vec2 vUv;
                void main() {
                    gl_Position = aPosition;
                    vUv = aTexCoord;
                }
            """

            // Decode read-back: the framebuffer's bottom row must hold the
            // image's TOP row so glReadPixels returns top-down rows; the
            // SurfaceTexture matrix expects bottom-left coordinates.
            const val DECODE_FRAGMENT = """
                #extension GL_OES_EGL_image_external : require
                precision mediump float;
                varying vec2 vUv;
                uniform samplerExternalOES uTex;
                uniform mat4 uMatrix;
                void main() {
                    vec2 image = vec2(vUv.x, 1.0 - vUv.y);
                    vec2 st = (uMatrix * vec4(image.x, 1.0 - image.y, 0.0, 1.0)).xy;
                    gl_FragColor = texture2D(uTex, st);
                }
            """

            // Encode: the uploaded texture is top-down; the window surface's
            // bottom row is the image's bottom.
            const val ENCODE_FRAGMENT = """
                precision mediump float;
                varying vec2 vUv;
                uniform sampler2D uTex;
                void main() {
                    gl_FragColor = texture2D(uTex, vUv);
                }
            """
        }
    }
}

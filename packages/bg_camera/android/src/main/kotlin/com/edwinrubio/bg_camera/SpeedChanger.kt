package com.edwinrubio.bg_camera

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.SpeedChangeEffect
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import java.io.File

/** Re-renders a finished video at a faster rate, keeping the voice pitch. */
@OptIn(UnstableApi::class)
object SpeedChanger {
    /** Call on the main thread; [callback] runs on it too. */
    fun change(
        context: Context,
        path: String,
        speed: Float,
        callback: (kotlin.Result<String>) -> Unit,
    ) {
        require(speed > 0f) { "invalid speed $speed" }
        val output = Recordings.newFile(context, "socialmaker_speed")
        val item =
            EditedMediaItem
                .Builder(MediaItem.fromUri(Uri.fromFile(File(path))))
                .setEffects(
                    Effects(
                        // Sonic stretches the audio without raising its pitch.
                        listOf(SonicAudioProcessor().apply { setSpeed(speed) }),
                        listOf(SpeedChangeEffect(speed)),
                    ),
                ).build()
        Transformer
            .Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .addListener(
                object : Transformer.Listener {
                    override fun onCompleted(
                        composition: Composition,
                        exportResult: ExportResult,
                    ) = callback(kotlin.Result.success(output.path))

                    override fun onError(
                        composition: Composition,
                        exportResult: ExportResult,
                        exportException: ExportException,
                    ) {
                        output.delete()
                        callback(kotlin.Result.failure(exportException))
                    }
                },
            ).build()
            .start(item, output.path)
    }
}

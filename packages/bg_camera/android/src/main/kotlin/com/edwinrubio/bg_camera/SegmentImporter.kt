package com.edwinrubio.bg_camera

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import java.io.File

/**
 * Converts a video (e.g. from the gallery) to the recording's format: the
 * output size filled edge to edge, at most the recording's frame rate, H.264
 * and mono 44.1 kHz AAC like [SegmentRecorder], so it can sit among the
 * recorded fragments.
 */
@OptIn(UnstableApi::class)
object SegmentImporter {
    /** Call on the main thread; [callback] runs on it too. */
    fun import(
        context: Context,
        source: String,
        resolution: OutputResolution,
        frameRate: Int,
        bitRate: Int,
        callback: (kotlin.Result<RecordedSegment>) -> Unit,
    ) {
        val output = Recordings.newFile(context, "segment")
        val item =
            EditedMediaItem
                .Builder(MediaItem.fromUri(Uri.fromFile(File(source))))
                .setEffects(
                    Effects(
                        listOf(
                            SonicAudioProcessor().apply { setOutputSampleRateHz(SAMPLE_RATE) },
                            ChannelMixingAudioProcessor().apply {
                                putChannelMixingMatrix(ChannelMixingMatrix.createForConstantGain(1, 1))
                                putChannelMixingMatrix(ChannelMixingMatrix.createForConstantGain(2, 1))
                            },
                        ),
                        listOf(
                            Presentation.createForWidthAndHeight(
                                resolution.width,
                                resolution.height,
                                Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP,
                            ),
                            FrameDropEffect.createDefaultFrameDropEffect(frameRate.toFloat()),
                        ),
                    ),
                ).build()
        transformer(context, bitRate, output, callback).start(item, output.path)
    }

    /**
     * Joins [pieces] by re-encoding them, for when they were not all encoded
     * alike (see [SegmentMerger]). Call on the main thread.
     */
    fun merge(
        context: Context,
        pieces: List<SegmentPiece>,
        bitRate: Int,
        output: File,
        callback: (kotlin.Result<RecordedSegment>) -> Unit,
    ) {
        val items =
            pieces.map { piece ->
                val clipping =
                    MediaItem.ClippingConfiguration
                        .Builder()
                        .setStartPositionMs(piece.startUs / 1000)
                        .apply { piece.endUs?.let { setEndPositionMs(it / 1000) } }
                        .build()
                EditedMediaItem
                    .Builder(
                        MediaItem
                            .Builder()
                            .setUri(Uri.fromFile(File(piece.path)))
                            .setClippingConfiguration(clipping)
                            .build(),
                    ).build()
            }
        val composition =
            Composition
                .Builder(
                    androidx.media3.transformer.EditedMediaItemSequence
                        .Builder(items)
                        .experimentalSetForceAudioTrack(true)
                        .build(),
                ).build()
        transformer(context, bitRate, output, callback).start(composition, output.path)
    }

    private fun transformer(
        context: Context,
        bitRate: Int,
        output: File,
        callback: (kotlin.Result<RecordedSegment>) -> Unit,
    ) = Transformer
        .Builder(context)
        .setVideoMimeType(MimeTypes.VIDEO_H264)
        .setAudioMimeType(MimeTypes.AUDIO_AAC)
        .setEncoderFactory(
            DefaultEncoderFactory
                .Builder(context)
                .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(bitRate).build())
                .build(),
        ).addListener(
            object : Transformer.Listener {
                override fun onCompleted(
                    composition: Composition,
                    exportResult: ExportResult,
                ) = callback(
                    kotlin.Result.success(
                        RecordedSegment(output.path, exportResult.durationMs, Recordings.writeThumbnail(output)),
                    ),
                )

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

    private const val SAMPLE_RATE = 44_100
}

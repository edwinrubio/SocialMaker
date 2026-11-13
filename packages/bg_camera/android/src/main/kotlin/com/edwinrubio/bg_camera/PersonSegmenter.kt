package com.edwinrubio.bg_camera

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import org.tensorflow.lite.Interpreter
import java.io.Closeable
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.nio.channels.FileChannel
import kotlin.math.roundToInt

/**
 * Runs the MediaPipe selfie segmentation model directly with LiteRT on the CPU.
 * (MediaPipe Tasks post-processes with OpenGL, which fails on some GPUs and on
 * emulators.)
 *
 * Not thread-safe: use from one thread only (CameraPipeline's segmentation
 * thread).
 */
class PersonSegmenter(
    context: Context,
) : Closeable {
    private val interpreter: Interpreter
    private val inputWidth: Int
    private val inputHeight: Int
    private val outputChannels: Int
    private val input: ByteBuffer
    private val output: ByteBuffer
    private val inputFloats: FloatBuffer
    private val outputFloats: FloatBuffer
    private val pixels: IntArray

    // Packed on the JVM heap, then copied into the direct buffers in one bulk call.
    private val inputArray: FloatArray
    private val outputArray: FloatArray
    private val maskArray: ByteArray
    private val modelBitmap: Bitmap
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)

    // Reused across frames; the renderer is done with it before the next frame.
    private val maskBytes: ByteBuffer

    init {
        val model =
            context.assets.openFd(MODEL_ASSET).use { fd ->
                FileInputStream(fd.fileDescriptor).channel.use {
                    it.map(FileChannel.MapMode.READ_ONLY, fd.startOffset, fd.declaredLength)
                }
            }
        // The face, hand and GL threads run alongside: 2 threads up to 8 cores,
        // half the cores (at most 4) above that.
        val cores = Runtime.getRuntime().availableProcessors()
        val threads = if (cores <= 8) 2 else minOf(4, cores / 2)
        interpreter = Interpreter(model, Interpreter.Options().setNumThreads(threads).setUseXNNPACK(true))
        // Input [1, height, width, 3] in 0..1; output [1, height, width, channels]
        // whose last channel is the person confidence.
        val inputShape = interpreter.getInputTensor(0).shape()
        inputHeight = inputShape[1]
        inputWidth = inputShape[2]
        outputChannels = interpreter.getOutputTensor(0).shape().last()

        input = ByteBuffer.allocateDirect(inputWidth * inputHeight * 3 * 4).order(ByteOrder.nativeOrder())
        output =
            ByteBuffer.allocateDirect(inputWidth * inputHeight * outputChannels * 4).order(ByteOrder.nativeOrder())
        inputFloats = input.asFloatBuffer()
        outputFloats = output.asFloatBuffer()
        pixels = IntArray(inputWidth * inputHeight)
        inputArray = FloatArray(inputWidth * inputHeight * 3)
        outputArray = FloatArray(inputWidth * inputHeight * outputChannels)
        maskArray = ByteArray(inputWidth * inputHeight)
        modelBitmap = Bitmap.createBitmap(inputWidth, inputHeight, Bitmap.Config.ARGB_8888)
        maskBytes = ByteBuffer.allocateDirect(inputWidth * inputHeight)
    }

    /**
     * Segments [frame], already upright, unmirrored and cropped to the region
     * the mask must cover (see CameraPipeline.uprightCrop), and returns the
     * person mask over that same region, upright and unmirrored. The frame is
     * only scaled to the model input.
     */
    fun segment(frame: Bitmap): Mask {
        val matrix =
            Matrix().apply {
                setScale(inputWidth.toFloat() / frame.width, inputHeight.toFloat() / frame.height)
            }
        Canvas(modelBitmap).drawBitmap(frame, matrix, paint)

        modelBitmap.getPixels(pixels, 0, inputWidth, 0, 0, inputWidth, inputHeight)
        val inv = 1f / 255f
        var j = 0
        for (pixel in pixels) {
            inputArray[j] = (pixel shr 16 and 0xFF) * inv
            inputArray[j + 1] = (pixel shr 8 and 0xFF) * inv
            inputArray[j + 2] = (pixel and 0xFF) * inv
            j += 3
        }
        inputFloats.rewind()
        inputFloats.put(inputArray)
        input.rewind()
        output.rewind()
        interpreter.run(input, output)

        outputFloats.rewind()
        outputFloats.get(outputArray)
        var k = outputChannels - 1
        for (i in maskArray.indices) {
            maskArray[i] = (outputArray[k].coerceIn(0f, 1f) * 255f).roundToInt().toByte()
            k += outputChannels
        }
        maskBytes.clear()
        maskBytes.put(maskArray)
        maskBytes.flip()
        return Mask(maskBytes, inputWidth, inputHeight)
    }

    override fun close() = interpreter.close()

    private companion object {
        const val MODEL_ASSET = "selfie_segmenter.tflite"
    }
}

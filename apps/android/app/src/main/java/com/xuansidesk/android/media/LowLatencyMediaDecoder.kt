package com.xuansidesk.android.media

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.view.Surface

/**
 * Zero-copy hardware MediaCodec decoder outputting directly to an Android Surface
 * with KEY_LOW_LATENCY enabled and up to 144Hz display frame rate hint.
 */
class LowLatencyMediaDecoder(
    private val surface: Surface,
    private val width: Int = 3840,
    private val height: Int = 2160,
    private val targetFps: Float = 144f,
    private val useHevc: Boolean = true
) {
    private var codec: MediaCodec? = null

    fun start() {
        stop()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            surface.setFrameRate(targetFps, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE)
        }

        val mime = if (useHevc) MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
        val format = MediaFormat.createVideoFormat(mime, width, height).apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }
            setInteger(MediaFormat.KEY_PRIORITY, 0) // Real-time priority
        }

        codec = MediaCodec.createDecoderByType(mime).apply {
            configure(format, surface, null, 0)
            start()
        }
    }

    fun queueAnnexBFrame(data: ByteArray, presentationTimeUs: Long) {
        val decoder = codec ?: return
        val inputIndex = decoder.dequeueInputBuffer(5_000)
        if (inputIndex >= 0) {
            val inputBuffer = decoder.getInputBuffer(inputIndex) ?: return
            inputBuffer.clear()
            inputBuffer.put(data)
            decoder.queueInputBuffer(inputIndex, 0, data.size, presentationTimeUs, 0)
        }

        val info = MediaCodec.BufferInfo()
        var outputIndex = decoder.dequeueOutputBuffer(info, 0)
        while (outputIndex >= 0) {
            // Render immediately to Surface for lowest glass-to-glass latency
            decoder.releaseOutputBuffer(outputIndex, true)
            outputIndex = decoder.dequeueOutputBuffer(info, 0)
        }
    }

    fun stop() {
        codec?.runCatching {
            stop()
            release()
        }
        codec = null
    }
}

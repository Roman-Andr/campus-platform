package io.github.romanandr.campus

import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.SystemClock

/** One bounded worker-only resource. No permissions, channel, files or network. */
internal object ChatVoiceCaptureCore {
    const val SAMPLE_RATE = 16_000
    const val LIMIT_FRAMES = 960_000
    private const val DEADLINE_MS = 60_000L
    private const val READ_FRAMES = 640
    private const val MAX_DEVICE_BUFFER_BYTES = 64 * 1024

    enum class Intent { CONTINUE, FINISH, DISCARD }

    /**
     * This must run only on the single native capture worker. The owner,
     * current chat and foreground must be checked again on result delivery.
     */
    fun record(intent: () -> Intent): ByteArray? {
        if (intent() != Intent.CONTINUE) return null
        val minimum = AudioRecord.getMinBufferSize(
            SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minimum !in 1..MAX_DEVICE_BUFFER_BYTES) return null
        val recorder = AudioRecord.Builder()
            .setAudioSource(MediaRecorder.AudioSource.MIC)
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(SAMPLE_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .build(),
            )
            .setBufferSizeInBytes(maxOf(minimum, READ_FRAMES * 2))
            .build()
        val frame = ShortArray(READ_FRAMES)
        val pcm = ByteArray(LIMIT_FRAMES * 2)
        try {
            if (recorder.state != AudioRecord.STATE_INITIALIZED ||
                recorder.sampleRate != SAMPLE_RATE ||
                recorder.channelCount != 1 ||
                recorder.audioFormat != AudioFormat.ENCODING_PCM_16BIT ||
                intent() != Intent.CONTINUE
            ) return null
            recorder.startRecording()
            if (recorder.recordingState != AudioRecord.RECORDSTATE_RECORDING) return null
            val deadline = SystemClock.elapsedRealtime() + DEADLINE_MS
            var frames = 0
            while (intent() == Intent.CONTINUE &&
                frames < LIMIT_FRAMES && SystemClock.elapsedRealtime() < deadline
            ) {
                val count = recorder.read(
                    frame, 0, minOf(READ_FRAMES, LIMIT_FRAMES - frames),
                    AudioRecord.READ_NON_BLOCKING,
                )
                if (count < 0) return null
                if (count == 0) {
                    Thread.sleep(8)
                    continue
                }
                if (intent() == Intent.DISCARD) return null
                for (i in 0 until count) {
                    val sample = frame[i].toInt()
                    pcm[frames * 2] = sample.toByte()
                    pcm[frames * 2 + 1] = (sample shr 8).toByte()
                    frames++
                }
            }
            return if (intent() != Intent.DISCARD && frames > 0)
                pcm.copyOf(frames * 2)
            else null
        } finally {
            frame.fill(0)
            pcm.fill(0)
            try {
                if (recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING) recorder.stop()
            } finally {
                recorder.release()
            }
        }
    }
}

package com.auratv.player

import android.content.Context
import android.media.AudioAttributes as PlatformAudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.SurfaceView
import android.view.View
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ColorInfo
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.UUID

@OptIn(UnstableApi::class)
class Media3BridgePlugin(private val context: Context) :
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    Player.Listener {

    private var player: ExoPlayer? = null
    private var trackSelector: DefaultTrackSelector? = null
    private var surfaceView: SurfaceView? = null
    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var audioPassthrough = true
    private var matchContentFrameRate = true
    private var bufferDurationMs = 15000
    private var enableLiveTimeshift = true
    private var currentIsLive = false
    private var currentIsDirectLiveMpegTs = false
    private var liveRecoveryAttempts = 0
    private var liveRecoveryPending = false
    private var liveRecoveryGeneration = 0
    private var liveRecoveryError: String? = null

    private val progressRunnable = object : Runnable {
        override fun run() {
            emitState()
            mainHandler.postDelayed(this, 500)
        }
    }

    fun attachSurfaceView(view: SurfaceView) {
        surfaceView = view
        player?.setVideoSurfaceView(view)
    }

    private fun ensurePlayer() {
        if (player != null) return

        val selector = DefaultTrackSelector(context).apply {
            setParameters(
                buildUponParameters()
                    .setTunnelingEnabled(false)
                    .setAllowAudioMixedMimeTypeAdaptiveness(true)
                    .setAllowAudioMixedSampleRateAdaptiveness(true)
            )
        }
        trackSelector = selector

        val renderersFactory = DefaultRenderersFactory(context)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
            .setEnableDecoderFallback(true)

        // Respect the user's selected live buffer (4/8/16 seconds). A previous
        // 15-second floor silently ignored the Low and Balanced settings and made
        // channel startup/tuning unnecessarily sluggish.
        val minBufferMs = bufferDurationMs.coerceIn(4_000, 16_000)
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                minBufferMs,
                (minBufferMs * 3).coerceAtMost(48_000),
                1_500,
                3_000
            )
            .build()

        val audioAttrs = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()

        player = ExoPlayer.Builder(context, renderersFactory)
            .setTrackSelector(selector)
            .setLoadControl(loadControl)
            .setAudioAttributes(audioAttrs, true)
            .setVideoChangeFrameRateStrategy(
                if (matchContentFrameRate) {
                    C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS
                } else {
                    C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_OFF
                }
            )
            .build().also { exo ->
                exo.addListener(this)
                surfaceView?.let { exo.setVideoSurfaceView(it) }
            }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "configure" -> {
                audioPassthrough = call.argument<Boolean>("audioPassthrough") ?: true
                matchContentFrameRate = call.argument<Boolean>("matchContentFrameRate") ?: true
                bufferDurationMs = call.argument<Int>("bufferDurationMs") ?: 15000
                enableLiveTimeshift = call.argument<Boolean>("enableLiveTimeshift") ?: true
                ensurePlayer()
                result.success(null)
            }
            "open" -> {
                ensurePlayer()
                val url = call.argument<String>("url") ?: ""
                val userAgent = call.argument<String>("userAgent") ?: "NexoTV/1.0 (AndroidTV 14)"
                val referrer = call.argument<String>("referrer")
                val drmScheme = call.argument<String>("drmScheme")
                val drmLicenseUrl = call.argument<String>("drmLicenseUrl")
                currentIsLive = call.argument<Boolean>("isLive") ?: false
                currentIsDirectLiveMpegTs =
                    currentIsLive && call.argument<Boolean>("isDirectLiveMpegTs") == true
                liveRecoveryAttempts = 0
                liveRecoveryPending = false
                liveRecoveryGeneration += 1
                liveRecoveryError = null

                val headers = mutableMapOf<String, String>()
                if (!referrer.isNullOrBlank()) headers["Referer"] = referrer

                val httpFactory = DefaultHttpDataSource.Factory()
                    .setUserAgent(userAgent)
                    .setAllowCrossProtocolRedirects(true)
                    .setConnectTimeoutMs(15000)
                    .setReadTimeoutMs(20000)
                    .setDefaultRequestProperties(headers)

                val mediaItemBuilder = MediaItem.Builder().setUri(Uri.parse(url))
                if (!drmScheme.isNullOrBlank() && !drmLicenseUrl.isNullOrBlank()) {
                    val uuid: UUID? = when (drmScheme.lowercase()) {
                        "widevine", "com.widevine.alpha" -> C.WIDEVINE_UUID
                        "clearkey", "org.w3.clearkey" -> C.CLEARKEY_UUID
                        "playready", "com.microsoft.playready" -> C.PLAYREADY_UUID
                        else -> null
                    }
                    if (uuid != null) {
                        mediaItemBuilder.setDrmConfiguration(
                            MediaItem.DrmConfiguration.Builder(uuid)
                                .setLicenseUri(drmLicenseUrl)
                                .build()
                        )
                    }
                }

                val mediaSourceFactory = DefaultMediaSourceFactory(httpFactory)
                if (currentIsDirectLiveMpegTs) {
                    // Direct endless TS responses need a bounded HTTP-layer retry
                    // window. Keep HLS, VOD and unknown formats on Media3 defaults.
                    mediaSourceFactory.setLoadErrorHandlingPolicy(
                        DefaultLoadErrorHandlingPolicy(10)
                    )
                }
                val mediaSource = mediaSourceFactory.createMediaSource(mediaItemBuilder.build())

                player?.apply {
                    setMediaSource(mediaSource)
                    prepare()
                    playWhenReady = true
                }
                mainHandler.removeCallbacks(progressRunnable)
                mainHandler.post(progressRunnable)
                result.success(null)
            }
            "play" -> {
                player?.play()
                result.success(null)
            }
            "pause" -> {
                player?.pause()
                result.success(null)
            }
            "seek" -> {
                val posMs = (call.argument<Number>("positionMs") ?: 0).toLong()
                player?.seekTo(posMs.coerceAtLeast(0L))
                result.success(null)
            }
            "seekPrecise" -> {
                val posMs = (call.argument<Number>("positionMs") ?: 0).toLong()
                player?.let { exo ->
                    val previousSeekParameters = exo.seekParameters
                    exo.setSeekParameters(SeekParameters.EXACT)
                    exo.seekTo(posMs.coerceAtLeast(0L))
                    exo.setSeekParameters(previousSeekParameters)
                }
                result.success(null)
            }
            "seekRelative" -> {
                val deltaMs = (call.argument<Number>("deltaMs") ?: 0).toLong()
                player?.let { exo ->
                    exo.seekTo((exo.currentPosition + deltaMs).coerceAtLeast(0L))
                }
                result.success(null)
            }
            "jumpToLive" -> {
                player?.seekToDefaultPosition()
                player?.play()
                result.success(null)
            }
            "setVolume" -> {
                val vol = (call.argument<Number>("volume") ?: 100.0).toFloat() / 100f
                player?.volume = vol.coerceIn(0f, 1f)
                result.success(null)
            }
            "setPlaybackSpeed" -> {
                val spd = (call.argument<Number>("speed") ?: 1.0).toFloat()
                player?.setPlaybackSpeed(spd.coerceIn(0.5f, 2.0f))
                result.success(null)
            }
            "selectAudioTrack" -> {
                val trackId = call.argument<String>("trackId") ?: ""
                applyTrackSelection(trackId, C.TRACK_TYPE_AUDIO)
                result.success(null)
            }
            "selectSubtitleTrack" -> {
                val trackId = call.argument<String>("trackId") ?: ""
                if (trackId == "no") {
                    trackSelector?.let { sel ->
                        sel.setParameters(
                            sel.buildUponParameters().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                        )
                    }
                } else {
                    applyTrackSelection(trackId, C.TRACK_TYPE_TEXT)
                }
                result.success(null)
            }
            "getCapabilities" -> {
                result.success(queryAndroidTv14Capabilities())
            }
            "release" -> {
                mainHandler.removeCallbacks(progressRunnable)
                liveRecoveryGeneration += 1
                liveRecoveryPending = false
                player?.release()
                player = null
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun applyTrackSelection(trackId: String, trackType: Int) {
        val parts = trackId.split("_")
        if (parts.size != 2) return
        val groupIdx = parts[0].toIntOrNull() ?: return
        val trackIdx = parts[1].toIntOrNull() ?: return
        val p = player ?: return
        val sel = trackSelector ?: return
        val groups = p.currentTracks.groups
        if (groupIdx !in 0 until groups.size) return
        val mediaGroup = groups[groupIdx].mediaTrackGroup
        sel.setParameters(
            sel.buildUponParameters()
                .setTrackTypeDisabled(trackType, false)
                .setOverrideForType(TrackSelectionOverride(mediaGroup, listOf(trackIdx)))
        )
    }

    private fun queryAndroidTv14Capabilities(): Map<String, Any> {
        val supportedEncodings = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val attrs = PlatformAudioAttributes.Builder()
                .setUsage(PlatformAudioAttributes.USAGE_MEDIA)
                .setContentType(PlatformAudioAttributes.CONTENT_TYPE_MOVIE)
                .build()
            val profiles = audioManager.getDirectProfilesForAttributes(attrs)
            for (profile in profiles) {
                val name = when (profile.format) {
                    AudioFormat.ENCODING_E_AC3_JOC -> "Dolby Atmos (E-AC-3 JOC)"
                    AudioFormat.ENCODING_DOLBY_TRUEHD -> "Dolby TrueHD"
                    AudioFormat.ENCODING_E_AC3 -> "Dolby Digital Plus (E-AC-3)"
                    AudioFormat.ENCODING_AC3 -> "Dolby Digital (AC-3)"
                    AudioFormat.ENCODING_DTS -> "DTS"
                    AudioFormat.ENCODING_DTS_HD -> "DTS-HD"
                    AudioFormat.ENCODING_DTS_UHD_P2 -> "DTS:X"
                    else -> null
                }
                if (name != null && !supportedEncodings.contains(name)) {
                    supportedEncodings.add(name)
                }
            }
        }
        return mapOf(
            "apiLevel" to Build.VERSION.SDK_INT,
            "isAndroidTv14OrHigher" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE),
            "hdmiAudioPassthroughProfiles" to supportedEncodings,
            "matchContentFrameRateSupported" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
        )
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        emitState()
        emitTelemetry()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        if (isPlaying && currentIsDirectLiveMpegTs) {
            liveRecoveryAttempts = 0
            liveRecoveryError = null
        }
        emitState()
    }

    override fun onTracksChanged(tracks: Tracks) {
        emitTelemetry()
        emitTracks(tracks)
    }

    override fun onPlayerError(error: PlaybackException) {
        if (currentIsDirectLiveMpegTs && player?.playWhenReady == true && scheduleLiveRecovery()) {
            return
        }
        eventSink?.success(
            mapOf(
                "type" to "state",
                "isPlaying" to false,
                "isBuffering" to false,
                "isEnded" to false,
                "positionMs" to (player?.currentPosition ?: 0L),
                "durationMs" to (player?.duration?.coerceAtLeast(0L) ?: 0L),
                "error" to (error.message ?: error.errorCodeName)
            )
        )
    }

    /** Retry only after Media3 reports an error on direct live MPEG-TS. */
    private fun scheduleLiveRecovery(): Boolean {
        val p = player ?: return false
        if (!currentIsDirectLiveMpegTs || !p.playWhenReady || liveRecoveryPending) return liveRecoveryPending
        if (liveRecoveryAttempts >= 5) {
            liveRecoveryError = "A transmissão ao vivo parou de responder após várias tentativas de reconexão."
            p.pause()
            emitState()
            return false
        }

        liveRecoveryAttempts += 1
        liveRecoveryPending = true
        val generation = liveRecoveryGeneration
        val delayMs = (750L * liveRecoveryAttempts).coerceAtMost(4_000L)
        mainHandler.postDelayed({
            if (generation != liveRecoveryGeneration) return@postDelayed
            liveRecoveryPending = false
            val active = player
            if (active == null || !currentIsDirectLiveMpegTs || !active.playWhenReady) return@postDelayed
            try {
                active.seekToDefaultPosition()
                active.prepare()
                active.playWhenReady = true
            } catch (_: Exception) {
                // The normal player error callback will surface failure or schedule
                // another bounded recovery attempt.
            }
        }, delayMs)
        return true
    }

    private fun liveTimeshiftMetrics(p: ExoPlayer): Pair<Int, Int> {
        if (!enableLiveTimeshift || !currentIsLive || p.currentTimeline.isEmpty) {
            return 0 to 0
        }
        val windowIndex = p.currentMediaItemIndex
        if (windowIndex !in 0 until p.currentTimeline.windowCount) return 0 to 0

        val window = Timeline.Window()
        p.currentTimeline.getWindow(windowIndex, window)
        val durationMs = window.durationMs
        if (!window.isDynamic || !window.isSeekable || durationMs <= 0L) return 0 to 0

        val positionMs = p.currentPosition.coerceIn(0L, durationMs)
        val bufferedSeconds = (durationMs / 1000L).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        val behindSeconds = ((durationMs - positionMs) / 1000L)
            .coerceAtMost(Int.MAX_VALUE.toLong())
            .toInt()
        return bufferedSeconds to behindSeconds
    }

    private fun emitState() {
        val p = player ?: return
        val (timeshiftBufferSeconds, timeshiftBehindSeconds) = liveTimeshiftMetrics(p)
        eventSink?.success(
            mapOf(
                "type" to "state",
                "isPlaying" to p.isPlaying,
                "isBuffering" to (p.playbackState == Player.STATE_BUFFERING),
                "isEnded" to (p.playbackState == Player.STATE_ENDED),
                "positionMs" to p.currentPosition,
                "durationMs" to p.duration.coerceAtLeast(0L),
                "timeshiftBufferSeconds" to timeshiftBufferSeconds,
                "timeshiftBehindSeconds" to timeshiftBehindSeconds,
                "error" to liveRecoveryError
            )
        )
    }

    private fun emitTelemetry() {
        val p = player ?: return
        val vf: Format? = p.videoFormat
        val af: Format? = p.audioFormat

        val dynamicRange = when {
            vf?.sampleMimeType == MimeTypes.VIDEO_DOLBY_VISION -> "dolbyVision"
            vf?.colorInfo?.colorTransfer == C.COLOR_TRANSFER_ST2084 -> "hdr10"
            vf?.colorInfo?.colorTransfer == C.COLOR_TRANSFER_HLG -> "hlg"
            else -> "sdr"
        }

        val audioMime = af?.sampleMimeType ?: ""
        val channels = af?.channelCount ?: 2
        val spatialFormat = when {
            audioMime == MimeTypes.AUDIO_E_AC3_JOC -> "dolbyAtmos"
            audioMime == MimeTypes.AUDIO_TRUEHD -> "dolbyTrueHd"
            audioMime == MimeTypes.AUDIO_DTS_HD -> "dtsHdMa"
            audioMime == MimeTypes.AUDIO_DTS -> "dts"
            audioMime == MimeTypes.AUDIO_E_AC3 -> "dolbyDigitalPlus"
            channels >= 8 -> "surround71"
            channels >= 6 -> "surround51"
            else -> "stereo"
        }

        eventSink?.success(
            mapOf(
                "type" to "telemetry",
                "videoCodec" to (vf?.sampleMimeType?.substringAfter("/")?.uppercase() ?: "HEVC"),
                "width" to (vf?.width ?: 0),
                "height" to (vf?.height ?: 0),
                "frameRate" to (vf?.frameRate?.toDouble() ?: 0.0),
                "dynamicRange" to dynamicRange,
                "audioCodec" to (audioMime.substringAfter("/").uppercase().ifEmpty { "AAC" }),
                "audioChannels" to channels,
                "spatialFormat" to spatialFormat,
                "passthroughActive" to audioPassthrough,
                "videoBitrateKbps" to ((vf?.bitrate ?: 0) / 1000)
            )
        )
    }

    private fun emitTracks(tracks: Tracks) {
        val audioList = mutableListOf<Map<String, Any?>>()
        val subList = mutableListOf<Map<String, Any?>>()
        for (groupIndex in 0 until tracks.groups.size) {
            val group = tracks.groups[groupIndex]
            for (trackIndex in 0 until group.length) {
                val fmt = group.getTrackFormat(trackIndex)
                val selected = group.isTrackSelected(trackIndex)
                if (group.type == C.TRACK_TYPE_AUDIO) {
                    audioList.add(
                        mapOf(
                            "id" to "${groupIndex}_${trackIndex}",
                            "label" to (fmt.label ?: fmt.language ?: "Áudio ${trackIndex + 1}"),
                            "language" to fmt.language,
                            "codec" to fmt.sampleMimeType?.substringAfter("/")?.uppercase(),
                            "channels" to fmt.channelCount,
                            "selected" to selected
                        )
                    )
                } else if (group.type == C.TRACK_TYPE_TEXT) {
                    subList.add(
                        mapOf(
                            "id" to "${groupIndex}_${trackIndex}",
                            "label" to (fmt.label ?: fmt.language ?: "Legenda ${trackIndex + 1}"),
                            "language" to fmt.language,
                            "selected" to selected
                        )
                    )
                }
            }
        }
        eventSink?.success(
            mapOf(
                "type" to "tracks",
                "audio" to audioList,
                "subtitles" to subList
            )
        )
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    companion object {
        fun register(context: Context, flutterEngine: FlutterEngine) {
            val plugin = Media3BridgePlugin(context)
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "auratv/media3")
                .setMethodCallHandler(plugin)
            EventChannel(flutterEngine.dartExecutor.binaryMessenger, "auratv/media3_events")
                .setStreamHandler(plugin)
            flutterEngine.platformViewsController.registry.registerViewFactory(
                "auratv/media3_surface",
                object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                    override fun create(ctx: Context, viewId: Int, args: Any?): PlatformView {
                        val sv = SurfaceView(ctx)
                        plugin.attachSurfaceView(sv)
                        return object : PlatformView {
                            override fun getView(): View = sv
                            override fun dispose() {}
                        }
                    }
                }
            )
        }
    }
}

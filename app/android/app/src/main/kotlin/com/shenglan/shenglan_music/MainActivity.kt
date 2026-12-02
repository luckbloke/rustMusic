package com.shenglan.shenglan_music

import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.AssetManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.abs

/**
 * 系统 TTS 桥接。
 *
 * 走 Android 自带的 `TextToSpeech` 引擎（离线语音包即可用），逐行合成到 WAV 文件，
 * 再由 Rust 侧 `mn_assemble_tts` 按时间轴拼成整轨人声。这条路径不联网、不额外占包体，
 * 声音就是设备上的真实人声（音质取决于 ROM 装的语音包）。
 *
 * 线程模型：`synthesizeToFile` 的完成回调在主线程回调，所以真正的等待放在单线程池里，
 * 结果通过 `Handler.post` 回主线程 —— 否则会在主线程上自己等自己，直接死锁。
 *
 * 这个类最容易出错的地方（都真正踩过）：
 *  1. 早期实现把 `INIT_FAILED` 永久缓存，用户装完语音包再重试仍然读到旧错误 →
 *     现在失败只在本次会话内算数，`force = true` 会重新走一遍初始化。
 *  2. 某些 ROM 的引擎永远不回调 `OnInitListener`，`initState` 卡在 BUSY →
 *     整个 MethodChannel 调用永不返回，界面就永远挂着上一次的错误。
 *     现在每个引擎都有硬超时（[INIT_TIMEOUT_MS]），超时就换下一个引擎。
 *  3. 引擎能建、`isLanguageAvailable` 也返回可用，但真正合成时只写出静音
 *     （语音包是空壳 / 只装了部分数据）→ 现在初始化成功后先用 [PROBE_TEXT] 试一句，
 *     峰值不过 [SILENCE_PEAK] 就判定这个引擎不能用，继续换下一个。
 *  4. 只认 `zh-CN`：只装了 `zh`、`zh-TW`、`zh-HK` 的引擎会被误判成不可用 →
 *     现在按 [ZH_LOCALES] 顺序挑第一个可用的中文 locale。
 *  5. 先设语速/音高、后设语音：部分厂商引擎在 `setVoice` 时会重置参数 →
 *     现在先定语音/语言，再设语速音高。
 */
class MainActivity : AudioServiceActivity() {

    companion object {
        private const val CHANNEL = "shenglan/tts"
        private const val INIT_NONE = 0
        private const val INIT_BUSY = 1
        private const val INIT_READY = 2
        private const val INIT_FAILED = -1

        /** 单个引擎等 OnInitListener 的上限，超时就换下一个（有 ROM 永不回调）。 */
        private const val INIT_TIMEOUT_MS = 8000L

        /** 单个引擎的探测合成上限。首次合成可能要唤醒引擎，给宽一点。 */
        private const val PROBE_TIMEOUT_SECS = 20L

        private const val SYNTH_TIMEOUT_SECS = 120L

        /** 失败后允许重试的最小间隔，防止连点反复建引擎。 */
        private const val RETRY_COOLDOWN_MS = 800L

        /** 合成结果峰值低于这个值就当成「没出声」（16-bit 满幅 32767）。 */
        private const val SILENCE_PEAK = 24

        /** 探测用的短句：两个常用字，任何中文语音包都读得出来。 */
        private const val PROBE_TEXT = "你好"

        /** 中文 locale 的尝试顺序：先简体，再通用中文，最后退到繁体（多数引擎能读简体字）。 */
        private val ZH_LOCALES: List<Locale> = listOf(
            Locale.SIMPLIFIED_CHINESE,
            Locale.CHINESE,
            Locale.TRADITIONAL_CHINESE,
            Locale("zh", "HK"),
        )
    }

    /** 一个引擎的尝试记录，用来在设置页展示「到底哪一步失败了」。 */
    private data class Attempt(
        val engine: String,
        val ok: Boolean,
        val reason: String,
        val locale: String,
        val peak: Int,
        val bytes: Long,
        val ms: Long,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "engine" to engine,
            "ok" to ok,
            "reason" to reason,
            "locale" to locale,
            "peak" to peak,
            "bytes" to bytes,
            "ms" to ms,
        )
    }

    private var tts: TextToSpeech? = null
    private var initState = INIT_NONE
    private var initError = ""
    private var needsVoiceData = false
    private var voiceNameLabel = ""
    private var readyLocale: Locale? = null
    private var lastInitAt = 0L
    private val initWaiters = mutableListOf<(Boolean) -> Unit>()

    /** 每次初始化一个自增令牌：超时任务和迟到回调都靠它判断自己是不是过期的。 */
    private var initToken = 0

    /** 待尝试的引擎名，`null` 表示系统默认。 */
    private var engineQueue: List<String?> = listOf(null)
    private var engineIndex = 0

    /** 这个引擎是否已经用探测合成确认过「真能出声」。没验证过的就绪状态不能信。 */
    private var verified = false

    /** 用户指定的引擎包名（设置里选的），空表示系统默认。 */
    private var preferredEngine = ""

    /** 本轮初始化的逐引擎记录，随 status 一起返回给界面。 */
    private val attempts = mutableListOf<Attempt>()
    private var attemptsStartedAt = 0L

    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "shenglan-tts").apply { isDaemon = true }
    }
    private val main = Handler(Looper.getMainLooper())
    private val latches = ConcurrentHashMap<String, CountDownLatch>()
    private val failures = ConcurrentHashMap<String, String>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> {
                        val force = call.argument<Boolean>("force") ?: false
                        applyPreferred(call.argument<String>("engine"))
                        ensureReady(force) { ok -> reply(result) { statusMap(ok) } }
                    }
                    "voices" -> {
                        applyPreferred(call.argument<String>("engine"))
                        ensureReady(false) { ok -> reply(result) { statusMap(ok)["voices"] } }
                    }
                    "restart" -> {
                        applyPreferred(call.argument<String>("engine"))
                        resetEngine()
                        ensureReady(true) { ok -> reply(result) { statusMap(ok) } }
                    }
                    "installData" -> {
                        val engine = call.argument<String>("engine").orEmpty()
                        reply(result) { openVoiceDataInstaller(engine) }
                    }
                    "synthesize" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val path = call.argument<String>("path").orEmpty()
                        val rate = (call.argument<Double>("rate") ?: 1.0).toFloat()
                        val pitch = (call.argument<Double>("pitch") ?: 1.0).toFloat()
                        val voice = call.argument<String>("voice")
                        val language = call.argument<String>("language")
                        applyPreferred(call.argument<String>("engine"))
                        synthesize(text, path, rate, pitch, voice, language, result)
                    }
                    "stop" -> {
                        try {
                            tts?.stop()
                        } catch (_: Throwable) {
                        }
                        reply(result) { true }
                    }
                    // 把安装包内置的离线模型资产流式复制到应用目录。
                    // 170 MB 走 rootBundle 会整块进内存，必须用 assets 流复制。
                    "extractAsset" -> {
                        val asset = call.argument<String>("asset").orEmpty()
                        val target = call.argument<String>("target").orEmpty()
                        worker.execute {
                            val out = try {
                                extractAsset(asset, target)
                            } catch (e: Throwable) {
                                -1
                            }
                            main.post { result.success(out) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (_: Throwable) {
        }
        tts = null
        initState = INIT_NONE
        worker.shutdownNow()
        super.onDestroy()
    }

    // ---------------------------------------------------------------- 初始化

    /** 记下用户选定的引擎；变化时让下一次初始化重新排队。 */
    private fun applyPreferred(engine: String?) {
        val want = engine?.trim().orEmpty()
        if (want == preferredEngine) return
        synchronized(this) {
            preferredEngine = want
            // 选中的引擎变了，已经就绪的会话不再代表用户的选择。
            if (initState == INIT_READY || initState == INIT_FAILED) {
                initState = INIT_NONE
                verified = false
            }
        }
    }

    /** 丢掉当前引擎，下一次 `ensureReady(true)` 会重新建。 */
    private fun resetEngine() {
        val old = tts
        tts = null
        try {
            old?.stop()
            old?.shutdown()
        } catch (_: Throwable) {
        }
        synchronized(this) {
            initState = INIT_NONE
            initError = ""
            needsVoiceData = false
            voiceNameLabel = ""
            readyLocale = null
            verified = false
            engineIndex = 0
            engineQueue = listOf(null)
            attempts.clear()
            initToken++
        }
    }

    private fun ensureReady(force: Boolean, cb: (Boolean) -> Unit) {
        synchronized(this) {
            when (initState) {
                INIT_READY -> {
                    // 就绪 ≠ 能出声：只探测过（或者真合成成功过）才敢直接交付。
                    if (!force || verified) {
                        cb(true)
                        return
                    }
                    initState = INIT_NONE
                }
                INIT_BUSY -> {
                    initWaiters.add(cb)
                    return
                }
                INIT_FAILED -> {
                    if (!force &&
                        SystemClock.elapsedRealtime() - lastInitAt < RETRY_COOLDOWN_MS
                    ) {
                        cb(false)
                        return
                    }
                    initState = INIT_NONE
                }
            }
            initState = INIT_BUSY
            initError = ""
            lastInitAt = SystemClock.elapsedRealtime()
            attempts.clear()
            attemptsStartedAt = lastInitAt
            engineIndex = 0
            engineQueue = buildEngineQueue()
            initWaiters.add(cb)
        }
        discardEngine()
        startEngine(engineQueue[0])
    }

    /** 用户选的引擎在前，其次系统默认，最后是系统里安装的其它引擎（去重）。 */
    private fun buildEngineQueue(): List<String?> {
        val installed = installedEnginePackages()
        val names = mutableListOf<String?>()
        val want = preferredEngine
        if (want.isNotEmpty() && installed.contains(want)) names.add(want)
        if (!names.contains(null)) names.add(null)
        installed.forEach { pkg ->
            if (!names.contains(pkg)) names.add(pkg)
        }
        return if (names.isEmpty()) listOf(null) else names
    }

    /**
     * 起一个引擎，并给自己上闹钟：有些 ROM 的引擎根本不回调 `OnInitListener`，
     * 没有超时就会永远卡在 BUSY。
     */
    private fun startEngine(engineName: String?) {
        val token: Int
        synchronized(this) {
            token = ++initToken
        }
        main.postDelayed({
            onInitTimeout(token)
        }, INIT_TIMEOUT_MS)
        val label = engineName ?: "系统默认"
        val listener = TextToSpeech.OnInitListener { status ->
            onEngineInit(token, label, status)
        }
        try {
            tts = if (engineName == null) {
                TextToSpeech(this, listener)
            } else {
                TextToSpeech(this, listener, engineName)
            }
        } catch (e: Throwable) {
            recordAttempt(label, false, "无法创建 TextToSpeech：${e.message}", "", 0, 0)
            tts = null
            advanceEngine()
        }
    }

    private fun onInitTimeout(token: Int) {
        val stale = synchronized(this) {
            if (token != initToken || initState != INIT_BUSY) {
                true
            } else {
                initState = INIT_NONE
                false
            }
        }
        if (stale) return
        val label = engineQueue.getOrNull(engineIndex) ?: "系统默认"
        recordAttempt(
            label,
            false,
            "初始化超时：${INIT_TIMEOUT_MS}ms 内引擎没有回调，换下一个引擎",
            "",
            0,
            0,
        )
        discardEngine()
        advanceEngine()
    }

    private fun onEngineInit(token: Int, label: String, status: Int) {
        if (token != initToken) return
        if (status != TextToSpeech.SUCCESS) {
            recordAttempt(
                label,
                false,
                "引擎初始化失败（OnInitListener status=$status）",
                "",
                0,
                0,
            )
            discardEngine()
            advanceEngine()
            return
        }
        val engine = tts
        if (engine == null) {
            recordAttempt(label, false, "引擎句柄为空", "", 0, 0)
            advanceEngine()
            return
        }
        try {
            engine.setOnUtteranceProgressListener(progress)
        } catch (e: Throwable) {
            recordAttempt(label, false, "注册进度回调失败：${e.message}", "", 0, 0)
            discardEngine()
            advanceEngine()
            return
        }
        val locale = pickChineseLocale(engine)
        if (locale == null) {
            recordAttempt(
                label,
                false,
                "引擎里没有一个可用的中文语音（zh / zh-CN / zh-TW 都没有），" +
                    "需要安装中文语音包",
                "",
                0,
                0,
            )
            needsVoiceData = true
            discardEngine()
            advanceEngine()
            return
        }
        // 能建会话、语言也支持，不代表真能出声（空壳语音包很常见）→ 试一句。
        worker.execute {
            val probe = probeSpeech(engine, locale)
            main.post {
                if (token != initToken) return@post
                if (probe.ok) {
                    verified = true
                    recordAttempt(
                        label,
                        true,
                        "探测通过（峰值 ${probe.peak}）",
                        locale.toLanguageTag(),
                        probe.peak,
                        probe.bytes,
                    )
                    finishInit(true)
                } else {
                    recordAttempt(
                        label,
                        false,
                        probe.error,
                        locale.toLanguageTag(),
                        probe.peak,
                        probe.bytes,
                    )
                    needsVoiceData = needsVoiceData || probe.missingData
                    discardEngine()
                    advanceEngine()
                }
            }
        }
    }

    private data class Probe(
        val ok: Boolean,
        val error: String,
        val peak: Int,
        val bytes: Long,
        val missingData: Boolean,
    )

    /** 真合一句，等回调，读峰值。合成失败/静音都算这个引擎不能用。 */
    private fun probeSpeech(engine: TextToSpeech, locale: Locale): Probe {
        val dir = File(cacheDir, "tts_probe")
        try {
            dir.mkdirs()
        } catch (_: Throwable) {
        }
        val file = File(dir, "probe_${System.nanoTime()}.wav")
        return try {
            engine.language = locale
            engine.setSpeechRate(1.0f)
            engine.setPitch(1.0f)
            val id = "probe" + System.nanoTime()
            val latch = CountDownLatch(1)
            latches[id] = latch
            failures.remove(id)
            val code = engine.synthesizeToFile(PROBE_TEXT, Bundle(), file, id)
            if (code != TextToSpeech.SUCCESS) {
                latches.remove(id)
                return Probe(
                    false,
                    "探测合成就被拒绝（code=$code），通常是缺中文语音包",
                    0,
                    0,
                    true,
                )
            }
            val done = latch.await(PROBE_TIMEOUT_SECS, TimeUnit.SECONDS)
            val err = failures.remove(id)
            val bytes = waitForStableSize(file)
            val peak = if (bytes > 44) wavPeak(file) else 0
            when {
                err != null -> Probe(false, "探测合成报错：$err", peak, bytes, false)
                !done -> Probe(false, "探测合成超时（${PROBE_TIMEOUT_SECS}s 无回调）", peak, bytes, false)
                bytes <= 44 -> Probe(false, "探测合成只写出空文件，语音包可能没装全", peak, bytes, true)
                peak in 0 until SILENCE_PEAK ->
                    Probe(false, "探测合成只有静音（峰值 $peak），语音包是空壳或引擎不支持中文", peak, bytes, true)
                peak < 0 -> Probe(true, "", 0, bytes, false) // 非 PCM16，不参与静音判定
                else -> Probe(true, "", peak, bytes, false)
            }
        } catch (e: Throwable) {
            Probe(false, "探测异常：${e.message}", 0, 0, false)
        } finally {
            try {
                file.delete()
            } catch (_: Throwable) {
            }
        }
    }

    /** 按 zh-CN → zh → zh-TW → zh-HK 的顺序找第一个可用的中文 locale。 */
    private fun pickChineseLocale(engine: TextToSpeech): Locale? {
        for (locale in ZH_LOCALES) {
            val available = try {
                engine.isLanguageAvailable(locale)
            } catch (_: Throwable) {
                TextToSpeech.LANG_NOT_SUPPORTED
            }
            if (available == TextToSpeech.LANG_AVAILABLE ||
                available == TextToSpeech.LANG_COUNTRY_AVAILABLE ||
                available == TextToSpeech.LANG_COUNTRY_VAR_AVAILABLE
            ) {
                return locale
            }
        }
        // 语言层面不支持，但如果引擎里挂了中文 voice，仍然可以用（voice 自带 locale）。
        val hasZhVoice = try {
            engine.voices.orEmpty().any { it.locale.language == "zh" }
        } catch (_: Throwable) {
            false
        }
        return if (hasZhVoice) Locale.SIMPLIFIED_CHINESE else null
    }

    private fun recordAttempt(
        engine: String,
        ok: Boolean,
        reason: String,
        localeTag: String,
        peak: Int,
        bytes: Long,
    ) {
        synchronized(this) {
            attempts.add(
                Attempt(
                    engine = engine,
                    ok = ok,
                    reason = reason,
                    locale = localeTag,
                    peak = peak,
                    bytes = bytes,
                    ms = SystemClock.elapsedRealtime() - attemptsStartedAt,
                ),
            )
        }
    }

    private fun discardEngine() {
        val old = tts
        tts = null
        try {
            old?.stop()
            old?.shutdown()
        } catch (_: Throwable) {
        }
    }

    private fun advanceEngine() {
        val next: String?
        val hasNext: Boolean
        synchronized(this) {
            engineIndex++
            hasNext = engineIndex < engineQueue.size
            next = if (hasNext) engineQueue[engineIndex] else null
        }
        if (hasNext) {
            startEngine(next)
        } else {
            finishInit(false)
        }
    }

    private fun finishInit(ok: Boolean) {
        val waiters: List<(Boolean) -> Unit>
        synchronized(this) {
            if (ok) {
                initState = INIT_READY
                initError = ""
                needsVoiceData = false
                voiceNameLabel = currentVoiceLabel()
            } else {
                initState = INIT_FAILED
                voiceNameLabel = ""
                readyLocale = null
                verified = false
                initError = failureSummary()
            }
            waiters = initWaiters.toList()
            initWaiters.clear()
        }
        main.post { waiters.forEach { it(ok) } }
    }

    /** 把所有引擎的失败原因压缩成一句能给用户看的结论。 */
    private fun failureSummary(): String {
        val tried = synchronized(this) { attempts.toList() }
        if (tried.isEmpty()) {
            return "系统语音引擎初始化失败：设备上没有找到任何 TTS 引擎。"
        }
        val first = tried.first()
        val detail = tried.joinToString("；") { a ->
            "${a.engine}：${a.reason}"
        }
        return "系统语音引擎初始化失败（试了 ${tried.size} 个引擎）。$detail" +
            if (first.reason.contains("静音") || first.reason.contains("空")) {
                "\n这类情况一般是中文语音包没装全：" +
                    "点下面的「安装语音包」装完再回来试听。"
            } else {
                ""
            }
    }

    private val progress = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String?) {}

        override fun onDone(utteranceId: String?) {
            latches.remove(utteranceId)?.countDown()
        }

        @Deprecated("Deprecated in Java")
        override fun onError(utteranceId: String?) {
            if (utteranceId != null) failures[utteranceId] = "合成失败"
            latches.remove(utteranceId)?.countDown()
        }

        override fun onError(utteranceId: String?, errorCode: Int) {
            if (utteranceId != null) failures[utteranceId] = "合成失败（code=$errorCode）"
            latches.remove(utteranceId)?.countDown()
        }
    }

    /**
     * 拉起系统的语音包安装入口。三个候选按可用性依次尝试：
     * 引擎自己的「安装语音数据」页 → 系统 TTS 设置页 → 引擎的应用详情页。
     */
    private fun openVoiceDataInstaller(enginePackage: String): Map<String, Any?> {
        val candidates = mutableListOf<Intent>()
        candidates.add(
            Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        candidates.add(
            Intent("com.android.settings.TTS_SETTINGS")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        val pkg = enginePackage.ifEmpty { defaultEnginePackage() }
        if (pkg.isNotEmpty()) {
            candidates.add(
                Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                    .setData(android.net.Uri.parse("package:$pkg"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
        val errors = mutableListOf<String>()
        for (intent in candidates) {
            try {
                startActivity(intent)
                return mapOf("ok" to true, "error" to "")
            } catch (e: Throwable) {
                errors.add(e.message ?: e.javaClass.simpleName)
            }
        }
        return mapOf(
            "ok" to false,
            "error" to "打不开语音包安装页（${errors.joinToString(" / ")}）。" +
                "请到「系统设置 → 无障碍 / 文字转语音」里给引擎下载中文语音数据。",
        )
    }

    // ---------------------------------------------------------------- 合成

    private fun synthesize(
        text: String,
        path: String,
        rate: Float,
        pitch: Float,
        voiceName: String?,
        language: String?,
        result: MethodChannel.Result,
    ) {
        if (text.isBlank()) {
            reply(result) { mapOf("ok" to false, "error" to "空文本") }
            return
        }
        if (path.isBlank()) {
            reply(result) { mapOf("ok" to false, "error" to "缺少输出路径") }
            return
        }
        // 用户点了合成说明现在就想听：失败过也强制重试一次初始化。
        ensureReady(true) { ok ->
            if (!ok) {
                reply(result) {
                    mapOf(
                        "ok" to false,
                        "error" to initError,
                        "engine" to engineName(),
                        "needs_data" to needsVoiceData,
                        "attempts" to attemptMaps(),
                    )
                }
                return@ensureReady
            }
            worker.execute { runSynthesis(text, path, rate, pitch, voiceName, language, result) }
        }
    }

    private fun runSynthesis(
        text: String,
        path: String,
        rate: Float,
        pitch: Float,
        voiceName: String?,
        language: String?,
        result: MethodChannel.Result,
    ) {
        val engine = tts
        if (engine == null) {
            reply(result) { mapOf("ok" to false, "error" to "语音引擎未就绪") }
            return
        }
        val file = File(path)
        try {
            file.parentFile?.mkdirs()
            if (file.exists() && !file.delete()) {
                reply(result) { mapOf("ok" to false, "error" to "无法覆盖已有文件：$path") }
                return
            }
        } catch (e: Throwable) {
            reply(result) { mapOf("ok" to false, "error" to "写入目录失败：${e.message}") }
            return
        }
        try {
            // 先定语音/语言，再设语速音高：部分厂商引擎在 setVoice 时会重置这两个参数。
            val picked = pickVoice(engine, voiceName, language)
            if (picked != null) {
                try {
                    engine.voice = picked
                } catch (_: Throwable) {
                }
            } else {
                val locale = readyLocale
                    ?: language?.takeIf { it.isNotBlank() }?.let { Locale.forLanguageTag(it) }
                    ?: Locale.SIMPLIFIED_CHINESE
                try {
                    engine.language = locale
                } catch (_: Throwable) {
                }
            }
            engine.setSpeechRate(rate.coerceIn(0.3f, 2.5f))
            engine.setPitch(pitch.coerceIn(0.5f, 2.0f))
        } catch (_: Throwable) {
        }

        val id = "sl" + System.nanoTime()
        val latch = CountDownLatch(1)
        latches[id] = latch
        failures.remove(id)
        val code = try {
            engine.synthesizeToFile(text, Bundle(), file, id)
        } catch (e: Throwable) {
            latches.remove(id)
            reply(result) { mapOf("ok" to false, "error" to "调用合成失败：${e.message}") }
            return
        }
        if (code != TextToSpeech.SUCCESS) {
            latches.remove(id)
            reply(result) {
                mapOf(
                    "ok" to false,
                    "error" to "合成请求被拒绝（code=$code），可能是语音包缺失",
                    "needs_data" to true,
                )
            }
            return
        }
        val finished = latch.await(SYNTH_TIMEOUT_SECS, TimeUnit.SECONDS)
        val err = failures.remove(id)
        val bytes = waitForStableSize(file)
        val peak = if (bytes > 44) wavPeak(file) else 0
        val silent = peak in 1 until SILENCE_PEAK
        if (finished && err == null && bytes > 44 && !silent) verified = true
        reply(result) {
            mapOf(
                "ok" to (finished && err == null && bytes > 44 && !silent),
                "bytes" to bytes,
                "path" to file.absolutePath,
                "engine" to engineName(),
                "voice" to currentVoiceLabel(),
                "peak" to peak,
                "needs_data" to needsVoiceData,
                "error" to when {
                    err != null -> err
                    !finished -> "合成超时（${SYNTH_TIMEOUT_SECS}s）"
                    bytes <= 44 -> "合成结果为空文件"
                    // 最容易被误判成「App 静音」的情况：引擎返回成功，但写出来是静音。
                    silent -> "语音引擎只写入了静音（$bytes 字节 / 峰值 $peak），" +
                        "通常是中文语音包没装或引擎不支持中文"
                    else -> ""
                },
            )
        }
    }

    /** 等文件长度稳定下来：少数引擎 `onDone` 之后还在 flush，立即读会拿到半截 WAV。 */
    private fun waitForStableSize(file: File): Long {
        var last = -1L
        var stable = 0
        repeat(12) {
            val size = if (file.exists()) file.length() else 0L
            if (size > 0 && size == last) {
                stable++
                if (stable >= 2) return size
            } else {
                stable = 0
            }
            last = size
            try {
                Thread.sleep(60)
            } catch (_: InterruptedException) {
                return last
            }
        }
        return if (file.exists()) file.length() else 0L
    }

    /**
     * 读 16-bit PCM WAV 的峰值。只用来区分「真的有人声」和「静音文件」，
     * 不追求格式全支持：不是 PCM16 就返回 -1（不参与静音判定）。
     */
    private fun wavPeak(file: File): Int {
        return try {
            RandomAccessFile(file, "r").use { raf ->
                if (raf.length() < 44) return 0
                val header = ByteArray(12)
                raf.readFully(header)
                if (String(header, 0, 4) != "RIFF" || String(header, 8, 4) != "WAVE") {
                    return -1
                }
                var bits = 16
                var channels = 1
                var dataAt = -1L
                var dataLen = 0L
                var pos = 12L
                val chunk = ByteArray(8)
                while (pos + 8 <= raf.length()) {
                    raf.seek(pos)
                    raf.readFully(chunk)
                    val id = String(chunk, 0, 4)
                    var size = 0L
                    for (i in 0 until 4) {
                        size = size or ((chunk[4 + i].toLong() and 0xFF) shl (8 * i))
                    }
                    if (id == "fmt ") {
                        val fmt = ByteArray(minOf(size, 16L).toInt())
                        raf.readFully(fmt)
                        if (fmt.size >= 16) {
                            channels = ((fmt[2].toInt() and 0xFF) or
                                ((fmt[3].toInt() and 0xFF) shl 8)).coerceAtLeast(1)
                            bits = ((fmt[14].toInt() and 0xFF) or
                                ((fmt[15].toInt() and 0xFF) shl 8))
                        }
                    } else if (id == "data") {
                        dataAt = pos + 8
                        dataLen = minOf(size, raf.length() - dataAt)
                        break
                    }
                    pos += 8 + size + (size and 1L)
                }
                if (dataAt < 0 || bits != 16 || dataLen <= 0) return -1
                raf.seek(dataAt)
                val buf = ByteArray(1 shl 16)
                var peak = 0
                var left = dataLen
                while (left > 0) {
                    val n = raf.read(buf, 0, minOf(left, buf.size.toLong()).toInt())
                    if (n <= 0) break
                    var i = 0
                    while (i + 1 < n) {
                        val v = ((buf[i].toInt() and 0xFF) or (buf[i + 1].toInt() shl 8)).toShort()
                        val a = abs(v.toInt())
                        if (a > peak) peak = a
                        i += 2 * channels
                    }
                    left -= n
                }
                peak
            }
        } catch (_: Throwable) {
            -1
        }
    }

    private fun pickVoice(
        engine: TextToSpeech,
        voiceName: String?,
        language: String?,
    ): android.speech.tts.Voice? {
        val all = try {
            engine.voices?.toList().orEmpty()
        } catch (_: Throwable) {
            emptyList()
        }
        if (!voiceName.isNullOrBlank()) {
            all.firstOrNull { it.name == voiceName }?.let { return it }
        }
        val want = language?.takeIf { it.isNotBlank() }?.let { Locale.forLanguageTag(it) }
            ?: readyLocale
            ?: Locale.SIMPLIFIED_CHINESE
        val same = all.filter { it.locale.language == want.language }
        if (same.isEmpty()) return null
        // 优先离线、优先高质量，避免走网络语音包时离线不可用。
        return same.sortedWith(
            compareBy(
                { it.isNetworkConnectionRequired },
                { -it.quality },
            ),
        ).first()
    }

    private fun currentVoiceLabel(): String {
        return try {
            val v = tts?.voice
            if (v == null) "" else "${v.name} (${v.locale.toLanguageTag()})"
        } catch (_: Throwable) {
            ""
        }
    }

    private fun engineName(): String {
        return try {
            tts?.defaultEngine.orEmpty()
        } catch (_: Throwable) {
            ""
        }
    }

    /** 系统当前默认的 TTS 引擎包名（`TextToSpeech.getDefaultEngine()` 不在公开 SDK 里）。 */
    private fun defaultEnginePackage(): String {
        return try {
            android.provider.Settings.Secure.getString(
                contentResolver,
                "tts_default_synth",
            ).orEmpty()
        } catch (_: Throwable) {
            ""
        }
    }

    private fun installedEnginePackages(): List<String> {
        val out = mutableListOf<String>()
        try {
            val intent = Intent(TextToSpeech.Engine.INTENT_ACTION_TTS_SERVICE)
            packageManager.queryIntentServices(intent, PackageManager.MATCH_DEFAULT_ONLY)
                .mapNotNull { it.serviceInfo?.packageName }
                .forEach { pkg ->
                    if (!out.contains(pkg)) out.add(pkg)
                }
        } catch (_: Throwable) {
        }
        return out
    }

    private fun installedEngineList(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        val defaultEngine = defaultEnginePackage()
        try {
            val intent = Intent(TextToSpeech.Engine.INTENT_ACTION_TTS_SERVICE)
            packageManager.queryIntentServices(intent, PackageManager.MATCH_DEFAULT_ONLY)
                .forEach { si ->
                    val pkg = si.serviceInfo?.packageName ?: return@forEach
                    if (out.any { it["package"] == pkg }) return@forEach
                    val label = try {
                        si.serviceInfo?.loadLabel(packageManager)?.toString().orEmpty()
                    } catch (_: Throwable) {
                        ""
                    }
                    out.add(
                        mapOf(
                            "package" to pkg,
                            "label" to label.ifEmpty { pkg },
                            "default" to (pkg == defaultEngine),
                        ),
                    )
                }
        } catch (_: Throwable) {
        }
        return out
    }

    private fun attemptMaps(): List<Map<String, Any?>> =
        synchronized(this) { attempts.toList() }.map { it.toMap() }

    private fun statusMap(ok: Boolean): Map<String, Any?> {
        val voices: List<Map<String, Any?>> = try {
            tts?.voices?.map { v ->
                mapOf(
                    "name" to v.name,
                    "locale" to v.locale.toLanguageTag(),
                    "language" to v.locale.language,
                    "quality" to v.quality,
                    "network" to v.isNetworkConnectionRequired,
                )
            }.orEmpty()
        } catch (_: Throwable) {
            emptyList()
        }
        val chinese = voices.count { (it["language"] as? String) == "zh" }
        return mapOf(
            "available" to ok,
            "engine" to engineName(),
            "error" to initError,
            "voices" to voices,
            "chinese" to chinese,
            "voice" to voiceNameLabel.ifEmpty { currentVoiceLabel() },
            // 引擎起来了但缺中文语音包：界面提示「安装语音包」而不是「初始化失败」。
            "needs_data" to (needsVoiceData || (ok && chinese == 0)),
            "locale" to (readyLocale?.toLanguageTag().orEmpty()),
            "engines" to installedEngineList(),
            "attempts" to attemptMaps(),
            "preferred" to preferredEngine,
        )
    }

    private inline fun reply(result: MethodChannel.Result, crossinline build: () -> Any?) {
        main.post {
            try {
                result.success(build())
            } catch (_: Throwable) {
            }
        }
    }

    /// 从 APK 的 assets 里把文件流式复制到 [target]，返回写入字节数。
    /// 先写 `.part` 再 rename，避免中途被杀留下半截文件被当成完整模型。
    private fun extractAsset(asset: String, target: String): Int {
        if (asset.isEmpty() || target.isEmpty()) return -1
        val dest = File(target)
        dest.parentFile?.mkdirs()
        val temp = File(target + ".part")
        var total = 0
        assets.open(asset, AssetManager.ACCESS_STREAMING).use { input ->
            FileOutputStream(temp).use { output ->
                val buf = ByteArray(1 shl 20)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    output.write(buf, 0, n)
                    total += n
                }
                output.flush()
                output.fd.sync()
            }
        }
        if (dest.exists()) dest.delete()
        if (!temp.renameTo(dest)) {
            temp.copyTo(dest, overwrite = true)
            temp.delete()
        }
        return total
    }
}

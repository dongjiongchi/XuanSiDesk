package com.xuansidesk.android.bridge

import org.json.JSONObject

data class ParsedTarget(
    val ok: Boolean,
    val kind: String? = null,
    val value: String? = null,
    val error: String? = null
)

/**
 * JNI bridge to the shared Rust `xuansi-core` engine (`libxuansi_core.so`).
 * Includes a safe Kotlin fallback so Compose previews and debug builds work even before
 * cross-compiling the Android NDK shared library.
 */
object XuanSiCoreBridge {
    private val nativeLoaded: Boolean = try {
        System.loadLibrary("xuansi_core")
        true
    } catch (_: UnsatisfiedLinkError) {
        false
    }

    private external fun nativeAbiVersion(): Int
    private external fun nativeGenerateDeviceId(): String
    private external fun nativeParseTargetJson(rawInput: String): String

    fun abiVersion(): Int = if (nativeLoaded) nativeAbiVersion() else 1

    fun generateDeviceId(): String = if (nativeLoaded) {
        nativeGenerateDeviceId()
    } else {
        "384 216 144"
    }

    fun parseTarget(rawInput: String): ParsedTarget {
        val trimmed = rawInput.trim()
        if (trimmed.isEmpty()) return ParsedTarget(false, error = "empty")

        if (nativeLoaded) {
            val json = JSONObject(nativeParseTargetJson(trimmed))
            return ParsedTarget(
                ok = json.optBoolean("ok", false),
                kind = json.optString("kind").takeIf { it.isNotEmpty() },
                value = json.optString("value").takeIf { it.isNotEmpty() },
                error = json.optString("error").takeIf { it.isNotEmpty() }
            )
        }

        val compact = trimmed.filter { !it.isWhitespace() && it != '-' }
        if (compact.length == 9 && compact.all { it.isDigit() }) {
            return ParsedTarget(true, kind = "device_id", value = compact)
        }
        if (trimmed.contains('.') || trimmed.contains(':')) {
            val withPort = if (trimmed.contains(':')) trimmed else "$trimmed:21118"
            return ParsedTarget(true, kind = "direct_ip", value = withPort)
        }
        return ParsedTarget(false, error = "请输入 9 位设备 ID 或 IP 地址")
    }
}

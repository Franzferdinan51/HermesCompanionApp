#!/usr/bin/env python3
"""Adapt the Flutter app's Kotlin bridges to the native port.

PhoneBridge/ScreenControl were written against Flutter's MethodChannel.
The port replaces that plumbing with a small BridgeResult callback
interface; every implementation body is byte-identical to the shipping
Flutter build.
"""
import re
import sys
from pathlib import Path

SRC = Path(__file__).parent / "bridge-src"
DST = Path(__file__).parent / "app/src/main/java/com/duckets/hermescompanion/phone"
DST.mkdir(parents=True, exist_ok=True)

REGISTER_REPLACEMENT = '''    /** Native-port entry point (replaces the Flutter MethodChannel). */
    fun start() {
        startTts()
    }

    /** Direct bridge methods (the old method-channel top-level calls). */
    fun callDirect(method: String, args: Map<String, Any?>, result: BridgeResult) {
        try {
            when (method) {
                "captureJpeg" -> captureJpeg(result, args["facing"] as? String ?: "back")
                "captureRgb565" -> captureRgb565(result, args["facing"] as? String ?: "back")
                "adbInfo" -> adbInfo(result)
                "startRecording" -> {
                    startRecording()
                    result.success(null)
                }
                "stopRecording" -> result.success(stopRecording())
                "recordingAmplitude" -> result.success(recordingAmplitude())
                "recordWav" -> {
                    val seconds = (args["seconds"] as? Number)?.toInt() ?: 5
                    io.post {
                        try {
                            startRecording()
                            Thread.sleep(seconds.coerceIn(1, 20) * 1000L)
                            val wav = stopRecording()
                            main.post { result.success(wav) }
                        } catch (e: Exception) {
                            main.post { result.error("phone", e.message, null) }
                        }
                    }
                }
                "speak" -> speakAwait(args["text"] as? String ?: "", result)
                "stopSpeak" -> {
                    stopSpeak()
                    result.success(null)
                }
                "setSpeechVoice" -> {
                    requestedVoice = sanitizeVoice(args["name"] as? String ?: "")
                    val engine = tts
                    if (ttsReady && engine != null) prepareEngine(engine)
                    result.success(null)
                }
                "listVoices" -> listVoices(result)
                "openTtsSettings" -> {
                    openTtsSettings()
                    result.success(null)
                }
                "openNotificationAccess" -> {
                    openNotificationAccess()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("phone", e.message ?: e.javaClass.simpleName, null)
        }
    }

    /** The generic command dispatcher (the old "run" method). */
    fun runCommand(command: String, params: Map<String, Any?>, result: BridgeResult) {
        try {
            when (command) {
                "phone.location" -> locate(result)
                "phone.screenshot" -> ScreenControl.screenshot(context, main, io, result)
                "phone.tap" -> ScreenControl.tap(context, main, params, result)
                "phone.swipe" -> ScreenControl.swipe(context, main, params, result)
                else -> result.success(dispatch(command, params))
            }
        } catch (e: Exception) {
            result.error("phone", e.message ?: e.javaClass.simpleName, null)
        }
    }

    /** Wake-word PCM frames (the old EventChannel stream). */
    fun startWakeWordStream(sink: BridgeResult) {
        wakeWordSink = sink
        startWakeWordCapture()
    }

    fun stopWakeWordStream() {
        stopWakeWordCapture()
        wakeWordSink = null
    }
'''


def transform_phone_bridge() -> None:
    text = (SRC / "PhoneBridge.kt").read_text()
    text = text.replace(
        "package com.duckets.hermescompanion\n",
        "package com.duckets.hermescompanion.phone\n",
        1,
    )
    for imp in (
        "import io.flutter.plugin.common.BinaryMessenger\n",
        "import io.flutter.plugin.common.EventChannel\n",
        "import io.flutter.plugin.common.MethodChannel\n",
    ):
        assert imp in text, imp
        text = text.replace(imp, "")
    text = text.replace(
        "class PhoneBridge(private val activity: MainActivity) {",
        "class PhoneBridge(private val activity: android.app.Activity) {",
    )
    text = text.replace(
        "private var wakeWordSink: EventChannel.EventSink? = null",
        "private var wakeWordSink: BridgeResult? = null",
    )
    text = text.replace("MethodChannel.Result", "BridgeResult")
    # Replace the whole register() function with native entry points.
    start = text.index("    fun register(messenger: BinaryMessenger) {")
    end = text.index("    private fun adbInfo(")
    text = text[:start] + REGISTER_REPLACEMENT + "\n" + text[end:]
    # Scrub remaining mentions in comments so no Flutter type names linger.
    text = text.replace("MethodChannel", "method channel")
    text = text.replace("EventChannel", "event channel")
    text = text.replace("BinaryMessenger", "binary messenger")
    assert "io.flutter" not in text
    assert "method channel.Result" not in text
    (DST / "PhoneBridge.kt").write_text(text)


def transform_simple(name: str) -> None:
    text = (SRC / name).read_text()
    text = text.replace(
        "package com.duckets.hermescompanion\n",
        "package com.duckets.hermescompanion.phone\n",
        1,
    )
    text = text.replace("import io.flutter.plugin.common.MethodChannel\n", "")
    text = text.replace("MethodChannel.Result", "BridgeResult")
    assert "io.flutter" not in text, name
    (DST / name).write_text(text)


def main() -> None:
    transform_phone_bridge()
    for name in (
        "ScreenControl.kt",
        "UsbOtgManager.kt",
        "UsbSerialManager.kt",
        "HermesNotificationListener.kt",
    ):
        transform_simple(name)
    (DST / "BridgeResult.kt").write_text(
        "package com.duckets.hermescompanion.phone\n\n"
        "/**\n"
        " * Callback shape replacing Flutter's MethodChannel.Result /\n"
        " * EventChannel.EventSink in the native port. The bridge code from\n"
        " * the Flutter build reports through this interface unchanged.\n"
        " */\n"
        "interface BridgeResult {\n"
        "    fun success(value: Any?)\n"
        "    fun error(code: String, message: String?, details: Any?)\n"
        "    fun notImplemented() {\n"
        "        error(\"not_implemented\", \"not implemented\", null)\n"
        "    }\n"
        "}\n"
    )
    print("bridge adaptation done")


if __name__ == "__main__":
    sys.exit(main())

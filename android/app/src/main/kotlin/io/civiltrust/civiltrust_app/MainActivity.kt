package io.civiltrust.civiltrust_app

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var nfcReader: Icao9303NfcReader
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        nfcReader = Icao9303NfcReader(this)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "civiltrust/nfc")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSupported" -> result.success(nfcReader.isSupported())
                    "readChip" -> {
                        val mrzKey = call.argument<String>("mrzKey")
                        if (mrzKey.isNullOrBlank()) {
                            result.error("invalidArgs", "Thiếu khóa MRZ để mở chip NFC.", null)
                        } else {
                            val challengeHex = call.argument<String>("aaChallengeHex")
                            nfcReader.readChip(mrzKey, challengeHex, result)
                        }
                    }
                    "cancel" -> {
                        nfcReader.cancel()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // Vault key derivation. The 600k-iteration PBKDF2 loop must not run on
        // the platform main thread, so it is executed on a worker thread and
        // the reply is posted back to the main looper.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "civiltrust/vault-kdf")
            .setMethodCallHandler { call, result ->
                if (call.method != "pbkdf2HmacSha256") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val password = call.argument<ByteArray>("password")
                val salt = call.argument<ByteArray>("salt")
                val iterations = call.argument<Int>("iterations")
                val keyLengthBytes = call.argument<Int>("keyLengthBytes")
                if (password == null || salt == null ||
                    iterations == null || keyLengthBytes == null
                ) {
                    result.error("invalidArgs", "Thiếu tham số suy dẫn khóa kho.", null)
                    return@setMethodCallHandler
                }
                Thread {
                    try {
                        val key = VaultKdf.pbkdf2HmacSha256(
                            password,
                            salt,
                            iterations,
                            keyLengthBytes,
                        )
                        mainHandler.post { result.success(key) }
                    } catch (e: Throwable) {
                        mainHandler.post { result.error("kdfFailed", e.message, null) }
                    }
                }.start()
            }
    }
}

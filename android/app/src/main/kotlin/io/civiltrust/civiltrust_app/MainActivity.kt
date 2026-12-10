package io.civiltrust.civiltrust_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var nfcReader: Icao9303NfcReader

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
    }
}

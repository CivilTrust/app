package io.civiltrust.civiltrust_app

import android.app.Activity
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.IsoDep
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Base64
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Arrays
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Native Android IsoDep ICAO 9303 reader implementing:
 *  - BAC (Basic Access Control) from MRZ key
 *  - Secure Messaging (3DES-CBC + ISO 9797-1 Retail MAC)
 *  - EF.DG1, EF.SOD, and optional EF.DG15 extraction
 *  - Active Authentication (INTERNAL AUTHENTICATE) over a ceremony challenge
 */
class Icao9303NfcReader(private val activity: Activity) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var nfcAdapter: NfcAdapter? = NfcAdapter.getDefaultAdapter(activity)
    @Volatile
    private var pendingResult: MethodChannel.Result? = null
    @Volatile
    private var cancelled = false

    fun isSupported(): Boolean {
        val adapter = NfcAdapter.getDefaultAdapter(activity)
        nfcAdapter = adapter
        return adapter != null && adapter.isEnabled
    }

    fun cancel() {
        cancelled = true
        try {
            nfcAdapter?.disableReaderMode(activity)
        } catch (_: Throwable) {
        }
        val res = pendingResult
        pendingResult = null
        if (res != null) {
            mainHandler.post {
                res.error("cancelled", "Đã hủy đọc chip NFC.", null)
            }
        }
    }

    fun readChip(
        mrzKey: String,
        aaChallengeHex: String?,
        result: MethodChannel.Result,
    ) {
        val adapter = NfcAdapter.getDefaultAdapter(activity)
        nfcAdapter = adapter
        if (adapter == null) {
            result.error("unsupported", "Thiết bị không có phần cứng NFC.", null)
            return
        }
        if (!adapter.isEnabled) {
            result.error("misconfigured", "Vui lòng bật NFC trong Cài đặt Android.", null)
            return
        }
        if (pendingResult != null) {
            result.error("busy", "Đang có phiên đọc NFC khác.", null)
            return
        }

        cancelled = false
        pendingResult = result

        val flags = NfcAdapter.FLAG_READER_NFC_A or
            NfcAdapter.FLAG_READER_NFC_B or
            NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK

        adapter.enableReaderMode(
            activity,
            { tag: Tag ->
                handleTag(tag, mrzKey, aaChallengeHex)
            },
            flags,
            Bundle(),
        )
    }

    private fun handleTag(tag: Tag, mrzKey: String, aaChallengeHex: String?) {
        if (cancelled) return
        val isoDep = IsoDep.get(tag)
        if (isoDep == null) {
            finishError("unsupportedCard", "Thẻ không hỗ trợ chuẩn ISO 14443-4 (IsoDep).")
            return
        }

        var kSeed: ByteArray? = null
        try {
            isoDep.timeout = 10000
            isoDep.connect()

            // Select eMRTD applet AID: A0 00 00 02 47 10 01
            val selectAid = byteArrayOf(
                0x00, 0xA4.toByte(), 0x04, 0x0C, 0x07,
                0xA0.toByte(), 0x00, 0x00, 0x02, 0x47, 0x10, 0x01,
            )
            val aidResp = isoDep.transceive(selectAid)
            if (!isSuccessSw(aidResp)) {
                finishError("unsupportedCard", "Không chọn được ứng dụng ICAO 9303 trên chip.")
                return
            }

            kSeed = sha1(mrzKey.toByteArray(Charsets.US_ASCII)).copyOfRange(0, 16)
            val sm = performBac(isoDep, kSeed)

            val dg1 = readEf(isoDep, sm, byteArrayOf(0x01, 0x01))
            val sod = readEf(isoDep, sm, byteArrayOf(0x01, 0x1D))

            // Vietnamese CCCD stores the printed personal details (including
            // permanent address) in DG13. It is optional on passports, so a
            // failure must not abort the identity read.
            var dg13: ByteArray? = null
            try {
                dg13 = readEf(isoDep, sm, byteArrayOf(0x01, 0x0D))
            } catch (_: Throwable) {
            }

            var dg15: ByteArray? = null
            var aaSignature: ByteArray? = null
            try {
                dg15 = readEf(isoDep, sm, byteArrayOf(0x01, 0x0F))
                if (aaChallengeHex != null && aaChallengeHex.isNotEmpty()) {
                    val challenge = hexToBytes(aaChallengeHex).copyOf(8)
                    aaSignature = internalAuthenticate(isoDep, sm, challenge)
                }
            } catch (_: Throwable) {
                // EF.DG15 / Active Authentication is optional on some documents.
            }

            val payload = hashMapOf<String, Any?>(
                "dg1Base64" to Base64.encodeToString(dg1, Base64.NO_WRAP),
                "sodBase64" to Base64.encodeToString(sod, Base64.NO_WRAP),
                "dg13Base64" to dg13?.let { Base64.encodeToString(it, Base64.NO_WRAP) },
                "dg15Base64" to dg15?.let { Base64.encodeToString(it, Base64.NO_WRAP) },
                "aaSignatureBase64" to aaSignature?.let { Base64.encodeToString(it, Base64.NO_WRAP) },
                "aaChallengeHex" to aaChallengeHex,
            )
            finishSuccess(payload)
        } catch (e: SecurityException) {
            finishError("accessDenied", "Sai khóa MRZ/BAC khi mở chip: ${e.message}")
        } catch (e: Throwable) {
            finishError("authenticationFailed", "Lỗi đọc chip NFC: ${e.message}")
        } finally {
            kSeed?.let { Arrays.fill(it, 0) }
            try {
                isoDep.close()
            } catch (_: Throwable) {
            }
            try {
                nfcAdapter?.disableReaderMode(activity)
            } catch (_: Throwable) {
            }
        }
    }

    private fun finishSuccess(payload: Map<String, Any?>) {
        val res = pendingResult ?: return
        pendingResult = null
        mainHandler.post { res.success(payload) }
    }

    private fun finishError(code: String, message: String) {
        val res = pendingResult ?: return
        pendingResult = null
        mainHandler.post { res.error(code, message, null) }
    }

    private class SecureMessaging(
        val ksEnc: ByteArray,
        val ksMac: ByteArray,
        val ssc: ByteArray,
    ) {
        fun incrementSsc() {
            for (i in ssc.indices.reversed()) {
                val next = (ssc[i].toInt() and 0xFF) + 1
                ssc[i] = (next and 0xFF).toByte()
                if (next <= 0xFF) break
            }
        }
    }

    private fun performBac(isoDep: IsoDep, kSeed: ByteArray): SecureMessaging {
        val kEnc = derive3DesKey(kSeed, 1)
        val kMac = derive3DesKey(kSeed, 2)

        // GET CHALLENGE
        val challengeResp = isoDep.transceive(byteArrayOf(0x00, 0x84.toByte(), 0x00, 0x00, 0x08))
        if (!isSuccessSw(challengeResp) || challengeResp.size < 10) {
            throw SecurityException("GET CHALLENGE thất bại.")
        }
        val rndIc = challengeResp.copyOfRange(0, 8)
        val rndIfd = ByteArray(8)
        val kIfd = ByteArray(16)
        SecureRandom().apply {
            nextBytes(rndIfd)
            nextBytes(kIfd)
        }

        val s = ByteArrayOutputStream().apply {
            write(rndIfd)
            write(rndIc)
            write(kIfd)
        }.toByteArray()

        val eIfd = des3Encrypt(kEnc, s)
        val mIfd = retailMac(kMac, padIso9797M2(eIfd))

        val mutAuth = ByteArrayOutputStream().apply {
            write(byteArrayOf(0x00, 0x82.toByte(), 0x00, 0x00, 0x28))
            write(eIfd)
            write(mIfd)
            write(0x28)
        }.toByteArray()

        val authResp = isoDep.transceive(mutAuth)
        if (!isSuccessSw(authResp) || authResp.size < 42) {
            throw SecurityException("MUTUAL AUTHENTICATE bị từ chối (kiểm tra lại MRZ).")
        }

        val eIc = authResp.copyOfRange(0, 32)
        val mIc = authResp.copyOfRange(32, 40)
        val expectedMac = retailMac(kMac, padIso9797M2(eIc))
        if (!Arrays.equals(mIc, expectedMac)) {
            throw SecurityException("MAC phản hồi từ chip không hợp lệ.")
        }

        val decIc = des3Decrypt(kEnc, eIc)
        val rndIcCheck = decIc.copyOfRange(0, 8)
        val rndIfdCheck = decIc.copyOfRange(8, 16)
        val kIc = decIc.copyOfRange(16, 32)
        if (!Arrays.equals(rndIc, rndIcCheck) || !Arrays.equals(rndIfd, rndIfdCheck)) {
            throw SecurityException("RND.IC / RND.IFD không khớp.")
        }

        val kSeedSess = ByteArray(16) { i -> (kIfd[i].toInt() xor kIc[i].toInt()).toByte() }
        val ksEnc = derive3DesKey(kSeedSess, 1)
        val ksMac = derive3DesKey(kSeedSess, 2)
        val ssc = ByteArrayOutputStream().apply {
            write(rndIc.copyOfRange(4, 8))
            write(rndIfd.copyOfRange(4, 8))
        }.toByteArray()

        Arrays.fill(kSeedSess, 0)
        Arrays.fill(kIfd, 0)
        Arrays.fill(kIc, 0)
        return SecureMessaging(ksEnc, ksMac, ssc)
    }

    private fun readEf(isoDep: IsoDep, sm: SecureMessaging, fid: ByteArray): ByteArray {
        val selectApdu = wrapSm(sm, 0x00, 0xA4, 0x02, 0x0C, fid, null)
        val selectResp = unwrapSm(sm, isoDep.transceive(selectApdu))
        if (!isSuccessSw(selectResp)) {
            throw IllegalStateException("Không mở được EF ${fid.joinToString("") { "%02X".format(it) }}")
        }

        val header = unwrapSm(sm, isoDep.transceive(wrapSm(sm, 0x00, 0xB0, 0x00, 0x00, null, 4)))
        if (!isSuccessSw(header) || header.size < 4) {
            throw IllegalStateException("Không đọc được header EF.")
        }
        val totalLen = parseTlvTotalLength(header)
        val out = ByteArrayOutputStream()
        var offset = 0
        while (offset < totalLen) {
            val chunk = minOf(200, totalLen - offset)
            val p1 = (offset shr 8) and 0xFF
            val p2 = offset and 0xFF
            val resp = unwrapSm(sm, isoDep.transceive(wrapSm(sm, 0x00, 0xB0, p1, p2, null, chunk)))
            if (!isSuccessSw(resp) || resp.size <= 2) {
                throw IllegalStateException("Lỗi đọc dữ liệu EF tại offset $offset")
            }
            val dataLen = resp.size - 2
            out.write(resp, 0, dataLen)
            offset += dataLen
        }
        return out.toByteArray()
    }

    private fun internalAuthenticate(
        isoDep: IsoDep,
        sm: SecureMessaging,
        challenge8: ByteArray,
    ): ByteArray {
        val apdu = wrapSm(sm, 0x00, 0x88, 0x00, 0x00, challenge8, 0)
        val resp = unwrapSm(sm, isoDep.transceive(apdu))
        if (!isSuccessSw(resp) || resp.size <= 2) {
            throw IllegalStateException("INTERNAL AUTHENTICATE thất bại.")
        }
        return resp.copyOfRange(0, resp.size - 2)
    }

    private fun wrapSm(
        sm: SecureMessaging,
        cla: Int,
        ins: Int,
        p1: Int,
        p2: Int,
        data: ByteArray?,
        le: Int?,
    ): ByteArray {
        sm.incrementSsc()
        val maskedCla = (cla or 0x0C).toByte()
        val cmdHeader = padIso9797M2(
            byteArrayOf(maskedCla, ins.toByte(), p1.toByte(), p2.toByte()),
        )
        val doStream = ByteArrayOutputStream()
        if (data != null && data.isNotEmpty()) {
            val enc = des3Encrypt(sm.ksEnc, padIso9797M2(data))
            val inner = byteArrayOf(0x01) + enc
            doStream.write(buildTlv(0x87, inner))
        }
        if (le != null) {
            doStream.write(byteArrayOf(0x97.toByte(), 0x01, (le and 0xFF).toByte()))
        }
        val doBytes = doStream.toByteArray()
        val macInput = padIso9797M2(sm.ssc + cmdHeader + doBytes)
        val mac = retailMac(sm.ksMac, macInput)
        val do8e = byteArrayOf(0x8E.toByte(), 0x08) + mac
        val payload = doBytes + do8e

        return ByteArrayOutputStream().apply {
            write(maskedCla.toInt())
            write(ins)
            write(p1)
            write(p2)
            write(payload.size)
            write(payload)
            write(0x00)
        }.toByteArray()
    }

    private fun unwrapSm(sm: SecureMessaging, resp: ByteArray): ByteArray {
        if (resp.size < 2) throw IllegalStateException("Phản hồi SM quá ngắn.")
        sm.incrementSsc()
        val sw1 = resp[resp.size - 2]
        val sw2 = resp[resp.size - 1]
        val body = resp.copyOfRange(0, resp.size - 2)

        var idx = 0
        var do87Plain: ByteArray? = null
        var do99: ByteArray? = null
        var do8e: ByteArray? = null
        val macData = ByteArrayOutputStream().apply { write(sm.ssc) }

        while (idx < body.size) {
            val tag = body[idx].toInt() and 0xFF
            val lenRes = readDerLen(body, idx + 1)
            val valStart = lenRes.first
            val len = lenRes.second
            val valEnd = valStart + len
            val tlv = body.copyOfRange(idx, valEnd)
            val value = body.copyOfRange(valStart, valEnd)

            when (tag) {
                0x87 -> {
                    macData.write(tlv)
                    val enc = value.copyOfRange(1, value.size)
                    do87Plain = unpadIso9797M2(des3Decrypt(sm.ksEnc, enc))
                }
                0x99 -> {
                    macData.write(tlv)
                    do99 = value
                }
                0x8E -> {
                    do8e = value
                }
            }
            idx = valEnd
        }

        if (do8e == null) throw SecurityException("Thiếu DO8E trong phản hồi SM.")
        val expectedMac = retailMac(sm.ksMac, padIso9797M2(macData.toByteArray()))
        if (!Arrays.equals(do8e, expectedMac)) {
            throw SecurityException("Sai MAC SM trong phản hồi từ chip.")
        }

        val out = ByteArrayOutputStream()
        if (do87Plain != null) out.write(do87Plain)
        if (do99 != null && do99.size >= 2) {
            out.write(do99[0].toInt())
            out.write(do99[1].toInt())
        } else {
            out.write(sw1.toInt())
            out.write(sw2.toInt())
        }
        return out.toByteArray()
    }

    private fun parseTlvTotalLength(header: ByteArray): Int {
        var idx = 1
        val b = header[idx++].toInt() and 0xFF
        val len: Int = if ((b and 0x80) == 0) {
            b
        } else {
            val count = b and 0x7F
            var v = 0
            for (i in 0 until count) {
                v = (v shl 8) or (header[idx++].toInt() and 0xFF)
            }
            v
        }
        return idx + len
    }

    private fun readDerLen(buf: ByteArray, offset: Int): Pair<Int, Int> {
        val first = buf[offset].toInt() and 0xFF
        if ((first and 0x80) == 0) return Pair(offset + 1, first)
        val count = first and 0x7F
        var len = 0
        for (i in 0 until count) {
            len = (len shl 8) or (buf[offset + 1 + i].toInt() and 0xFF)
        }
        return Pair(offset + 1 + count, len)
    }

    private fun buildTlv(tag: Int, value: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(tag)
        when {
            value.size < 0x80 -> out.write(value.size)
            value.size <= 0xFF -> {
                out.write(0x81)
                out.write(value.size)
            }
            else -> {
                out.write(0x82)
                out.write((value.size shr 8) and 0xFF)
                out.write(value.size and 0xFF)
            }
        }
        out.write(value)
        return out.toByteArray()
    }

    private fun isSuccessSw(resp: ByteArray): Boolean =
        resp.size >= 2 &&
            resp[resp.size - 2] == 0x90.toByte() &&
            resp[resp.size - 1] == 0x00.toByte()

    private fun sha1(input: ByteArray): ByteArray =
        MessageDigest.getInstance("SHA-1").digest(input)

    private fun derive3DesKey(kSeed: ByteArray, c: Int): ByteArray {
        val d = kSeed + byteArrayOf(0x00, 0x00, 0x00, c.toByte())
        val h = sha1(d)
        val ka = adjustParity(h.copyOfRange(0, 8))
        val kb = adjustParity(h.copyOfRange(8, 16))
        return ka + kb + ka
    }

    private fun adjustParity(key8: ByteArray): ByteArray =
        ByteArray(8) { i ->
            val b = key8[i].toInt() and 0xFE
            var ones = 0
            for (bit in 1 until 8) {
                if (((b shr bit) and 1) == 1) ones++
            }
            val parityBit = if (ones % 2 == 0) 1 else 0
            (b or parityBit).toByte()
        }

    private fun des3Encrypt(key24: ByteArray, data: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("DESede/CBC/NoPadding")
        val key: SecretKey = SecretKeySpec(key24, "DESede")
        cipher.init(Cipher.ENCRYPT_MODE, key, IvParameterSpec(ByteArray(8)))
        return cipher.doFinal(data)
    }

    private fun des3Decrypt(key24: ByteArray, data: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("DESede/CBC/NoPadding")
        val key: SecretKey = SecretKeySpec(key24, "DESede")
        cipher.init(Cipher.DECRYPT_MODE, key, IvParameterSpec(ByteArray(8)))
        return cipher.doFinal(data)
    }

    private fun retailMac(key24: ByteArray, padded: ByteArray): ByteArray {
        val ka = SecretKeySpec(key24.copyOfRange(0, 8), "DES")
        val desCbc = Cipher.getInstance("DES/CBC/NoPadding")
        var block = ByteArray(8)
        var offset = 0
        while (offset < padded.size - 8) {
            val xored = ByteArray(8) { i -> (block[i].toInt() xor padded[offset + i].toInt()).toByte() }
            desCbc.init(Cipher.ENCRYPT_MODE, ka, IvParameterSpec(ByteArray(8)))
            block = desCbc.doFinal(xored)
            offset += 8
        }
        val lastXored = ByteArray(8) { i -> (block[i].toInt() xor padded[offset + i].toInt()).toByte() }
        return des3Encrypt(key24, lastXored)
    }

    private fun padIso9797M2(input: ByteArray): ByteArray {
        val padLen = 8 - (input.size % 8)
        val out = ByteArray(input.size + padLen)
        System.arraycopy(input, 0, out, 0, input.size)
        out[input.size] = 0x80.toByte()
        return out
    }

    private fun unpadIso9797M2(padded: ByteArray): ByteArray {
        var i = padded.size - 1
        while (i >= 0 && padded[i] == 0x00.toByte()) i--
        if (i < 0 || padded[i] != 0x80.toByte()) {
            throw IllegalStateException("Padding ISO 9797-1 M2 không hợp lệ.")
        }
        return padded.copyOfRange(0, i)
    }

    private fun hexToBytes(hex: String): ByteArray {
        val clean = hex.removePrefix("0x")
        return ByteArray(clean.length / 2) { i ->
            clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
    }
}

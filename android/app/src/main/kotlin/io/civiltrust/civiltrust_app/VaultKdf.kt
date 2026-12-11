package io.civiltrust.civiltrust_app

import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * PBKDF2-HMAC-SHA256 over explicit UTF-8 password bytes.
 *
 * The vault key must be byte-identical to the pure-Dart derivation used on
 * Web/iOS, so the password is always passed as UTF-8 bytes and the loop is
 * implemented here instead of relying on a JCA provider (providers differ in
 * how they encode `PBEKeySpec` characters for non-ASCII passwords).
 */
object VaultKdf {
    fun pbkdf2HmacSha256(
        password: ByteArray,
        salt: ByteArray,
        iterations: Int,
        keyLengthBytes: Int,
    ): ByteArray {
        require(iterations >= 1) { "iterations must be >= 1" }
        require(keyLengthBytes >= 1) { "keyLengthBytes must be >= 1" }
        require(password.isNotEmpty()) { "password must not be empty" }

        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(password, "HmacSHA256"))
        val hLen = mac.macLength
        val blocks = (keyLengthBytes + hLen - 1) / hLen
        val output = ByteArray(blocks * hLen)
        val index = ByteArray(4)

        for (block in 1..blocks) {
            index[0] = (block ushr 24).toByte()
            index[1] = (block ushr 16).toByte()
            index[2] = (block ushr 8).toByte()
            index[3] = block.toByte()

            // U1 = HMAC(password, salt || INT_BE(block)); doFinal() resets the Mac.
            mac.update(salt)
            var u = mac.doFinal(index)
            val t = u.copyOf()

            for (iteration in 2..iterations) {
                u = mac.doFinal(u)
                for (i in t.indices) {
                    t[i] = (t[i].toInt() xor u[i].toInt()).toByte()
                }
            }
            System.arraycopy(t, 0, output, (block - 1) * hLen, hLen)
        }

        return if (output.size == keyLengthBytes) output else output.copyOf(keyLengthBytes)
    }
}

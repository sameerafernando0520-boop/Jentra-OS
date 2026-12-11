package com.jentra.jentra_employee

// Keep in step with apps/jentra_sales/.../MobileEnrollmentChannel.kt (only the package differs).

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * Mobile enrollment: a non-exportable P-256 key in the Android Keystore that
 * signs the enrollment submission and every sign-in challenge, and a photo
 * picker that returns a re-encoded JPEG (no metadata) of at most 2 MiB.
 */
class MobileEnrollmentChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val photoRequest = 7181
    private var photoResult: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "com.jentra/mobile-enrollment").setMethodCallHandler { call, result ->
            val alias = call.argument<String>("alias")
            if (alias == null || !alias.matches(Regex("^jentra\\.enrollment\\.[a-z]+$"))) {
                result.error("DEVICE_KEY_FAILED", "Unknown key.", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "publicKey" -> background(result) { publicKey(alias) }
                "sign" -> {
                    val message = call.argument<String>("message")
                    if (message == null) result.error("DEVICE_KEY_FAILED", "Nothing to sign.", null)
                    else background(result) { sign(alias, message) }
                }
                "deleteKey" -> background(result) { keyStore().deleteEntry(alias); null }
                "deviceInfo" -> result.success(mapOf(
                    "model" to "${Build.MANUFACTURER} ${Build.MODEL}".take(64),
                    "os" to "android",
                    "os_version" to Build.VERSION.RELEASE.take(64),
                ))
                "choosePhoto" -> choosePhoto(result)
                else -> result.notImplemented()
            }
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        Thread {
            try {
                val value = work()
                activity.runOnUiThread { result.success(value) }
            } catch (_: Exception) {
                activity.runOnUiThread { result.error("DEVICE_KEY_FAILED", "The device key is unavailable.", null) }
            }
        }.start()
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun generate(alias: String, strongBox: Boolean) {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .apply { if (strongBox && Build.VERSION.SDK_INT >= 28) setIsStrongBoxBacked(true) }
            .build()
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").run {
            initialize(spec)
            generateKeyPair()
        }
    }

    @Synchronized
    private fun publicKey(alias: String): String {
        val store = keyStore()
        if (!store.containsAlias(alias)) {
            try {
                generate(alias, strongBox = true)
            } catch (_: Exception) {
                // StrongBoxUnavailableException and older devices: the TEE keystore.
                generate(alias, strongBox = false)
            }
        }
        // X.509 SubjectPublicKeyInfo, as the edge function imports it.
        return Base64.encodeToString(keyStore().getCertificate(alias).publicKey.encoded, Base64.NO_WRAP)
    }

    private fun sign(alias: String, message: String): String {
        val key = keyStore().getKey(alias, null) as? PrivateKey ?: throw IllegalStateException("No key")
        val signer = Signature.getInstance("SHA256withECDSA")
        signer.initSign(key)
        signer.update(message.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(signer.sign(), Base64.NO_WRAP) // DER
    }

    private fun choosePhoto(result: MethodChannel.Result) {
        if (photoResult != null) {
            result.error("PHOTO_PICKER_FAILED", "A photo selector is already open.", null)
            return
        }
        photoResult = result
        try {
            val intent = if (Build.VERSION.SDK_INT >= 33) {
                Intent(MediaStore.ACTION_PICK_IMAGES).apply { type = "image/*" }
            } else {
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "image/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/jpeg", "image/png"))
                }
            }
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, photoRequest)
        } catch (_: Exception) {
            photoResult = null
            result.error("PHOTO_PICKER_FAILED", "The photo selector could not open.", null)
        }
    }

    /** Returns true when the result belonged to this channel. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != photoRequest) return false
        val result = photoResult ?: return true
        photoResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        Thread {
            try {
                val jpeg = encode(uri)
                activity.runOnUiThread { result.success(jpeg) }
            } catch (e: Exception) {
                val code = if (e.message == "PHOTO_TOO_LARGE") "PHOTO_TOO_LARGE" else "PHOTO_PICKER_FAILED"
                activity.runOnUiThread { result.error(code, "Choose a readable photo smaller than 8 MB.", null) }
            }
        }.start()
        return true
    }

    fun cancel() {
        photoResult?.error("PHOTO_PICKER_FAILED", "Photo selection was interrupted.", null)
        photoResult = null
    }

    private fun encode(uri: Uri): ByteArray {
        val bytes = activity.contentResolver.openInputStream(uri)?.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                if (output.size() + count > 8 * 1024 * 1024) throw IllegalArgumentException("PHOTO_TOO_LARGE")
                output.write(buffer, 0, count)
            }
            output.toByteArray()
        } ?: throw IllegalStateException("Unreadable photo")
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) throw IllegalStateException("Not an image")
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 1024) sample *= 2
        var bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size,
            BitmapFactory.Options().apply { inSampleSize = sample })
            ?: throw IllegalStateException("Not an image")
        val scale = 1024f / maxOf(bitmap.width, bitmap.height)
        val matrix = Matrix()
        if (scale < 1f) matrix.postScale(scale, scale)
        if (Build.VERSION.SDK_INT >= 24) {
            val orientation = ExifInterface(bytes.inputStream())
                .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
            when (orientation) {
                ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
                ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
                ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            }
        }
        if (!matrix.isIdentity) {
            bitmap = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
        }
        // Re-encoding drops EXIF (location, device) before anything leaves the phone.
        var quality = 85
        while (true) {
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
            if (out.size() <= 2 * 1024 * 1024 || quality <= 40) {
                if (out.size() > 2 * 1024 * 1024) throw IllegalArgumentException("PHOTO_TOO_LARGE")
                return out.toByteArray()
            }
            quality -= 15
        }
    }
}

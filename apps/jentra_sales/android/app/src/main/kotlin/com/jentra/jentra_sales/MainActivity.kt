package com.jentra.sales

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var enrollment: MobileEnrollmentChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        enrollment = MobileEnrollmentChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    @Deprecated("Activity-result bridge for the native system photo selector")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        enrollment?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        enrollment?.cancel()
        super.onDestroy()
    }
}

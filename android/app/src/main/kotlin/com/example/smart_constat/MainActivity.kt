package com.example.smart_constat

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var demoAlbum: DemoAlbum? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        demoAlbum = DemoAlbum(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        demoAlbum?.dispose()
        demoAlbum = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}

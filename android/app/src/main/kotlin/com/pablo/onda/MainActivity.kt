package com.pablo.onda

import com.pablo.onda.extractor.NewPipeExtractorChannel
import com.pablo.onda.storage.DiskSpaceChannel
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var extractorHandler: NewPipeExtractorChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val extractorChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.pablo.onda/extractor",
        )
        val extractor = NewPipeExtractorChannel(extractorChannel)
        extractorHandler = extractor
        extractorChannel.setMethodCallHandler(extractor)

        val storageChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.pablo.onda/storage",
        )
        storageChannel.setMethodCallHandler(DiskSpaceChannel(applicationContext))
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        extractorHandler?.dispose()
        extractorHandler = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}

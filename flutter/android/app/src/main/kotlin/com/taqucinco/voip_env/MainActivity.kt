package com.taqucinco.voip_env

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache

class MainActivity : FlutterActivity() {
    // 通話中に履歴からアプリを消しても通話を続けられるよう、FlutterEngineを画面と一緒に破棄しない。
    // 画面が作ったエンジンは画面と同時に破棄され、通話用のサービスだけが動き続けてしまう。
    // ここで渡したエンジンは破棄されず、次に開いた画面が同じエンジンを引き継ぐ。
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        return cache.get(ENGINE_ID)
            ?: FlutterEngine(context.applicationContext).also { cache.put(ENGINE_ID, it) }
    }

    private companion object {
        const val ENGINE_ID = "main"
    }
}

package com.taqucinco.voip_env

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        showWhenLockedIfAccepted(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        showWhenLockedIfAccepted(intent)
    }

    // 通話中に履歴からアプリを消しても通話を続けられるよう、FlutterEngineを画面と一緒に破棄しない。
    // 画面が作ったエンジンは画面と同時に破棄され、通話用のサービスだけが動き続けてしまう。
    // ここで渡したエンジンは破棄されず、次に開いた画面が同じエンジンを引き継ぐ。
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        return cache.get(ENGINE_ID)
            ?: FlutterEngine(context.applicationContext).also { cache.put(ENGINE_ID, it) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        lockScreenChannel(flutterEngine).setMethodCallHandler { call, result ->
            if (call.method == "setShowWhenLocked") {
                setVisibleWhenLocked(call.arguments as Boolean)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    // エンジンは残り続けるため、破棄された画面への参照を外す。
    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        lockScreenChannel(flutterEngine).setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    // 着信画面で応答すると、パッケージがこのactionを付けて画面を起動する。Dartの処理が始まるのを
    // 待つと、ロック画面の後ろに隠れたまま起動するため、起動した時点で前に出す。
    private fun showWhenLockedIfAccepted(intent: Intent?) {
        if (intent?.action?.endsWith("ACTION_CALL_ACCEPT") == true) {
            setVisibleWhenLocked(true)
        }
    }

    // 通話が終わるとfalseにし、ロックを解除しないとアプリを操作できない状態に戻す。
    private fun setVisibleWhenLocked(isVisible: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(isVisible)
            setTurnScreenOn(isVisible)
        }
    }

    private fun lockScreenChannel(flutterEngine: FlutterEngine) =
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "voip_env/lock_screen")

    private companion object {
        const val ENGINE_ID = "main"
    }
}

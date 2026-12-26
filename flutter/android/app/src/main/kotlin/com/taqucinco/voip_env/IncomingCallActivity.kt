package com.taqucinco.voip_env

import android.app.Activity
import android.os.Bundle
import android.view.WindowManager
import android.widget.Button
import android.widget.TextView
import com.hiennv.flutter_callkit_incoming.CallkitConstants
import com.hiennv.flutter_callkit_incoming.CallkitEventCallback
import com.hiennv.flutter_callkit_incoming.CallkitIncomingBroadcastReceiver
import com.hiennv.flutter_callkit_incoming.CallkitNotificationManager
import com.hiennv.flutter_callkit_incoming.CallkitNotificationService
import com.hiennv.flutter_callkit_incoming.FlutterCallkitIncomingPlugin
import com.hiennv.flutter_callkit_incoming.TransparentActivity

// 全画面の着信画面。AndroidManifest.xmlのactivity-aliasで、flutter_callkit_incomingの画面と差し替える。
// パッケージの画面は、応答時にロックの解除を求めて通話画面の操作を妨げ、発信者が取り消しても閉じないため。
class IncomingCallActivity : Activity() {
    private var roomId: String? = null

    // 通知やアプリの画面での操作、発信者の取り消しなど、この画面の外で呼び出しが終わった場合に閉じる。
    // パッケージは弱参照で保持するため、画面が持ち続ける。
    private val callEventCallback = object : CallkitEventCallback {
        override fun onCallEvent(event: CallkitEventCallback.CallEvent, callData: Bundle) {
            if (callData.getString(CallkitConstants.EXTRA_CALLKIT_ID) == roomId) {
                finishAndRemoveTask()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        FlutterCallkitIncomingPlugin.registerEventCallback(callEventCallback)
        val data = intent.getBundleExtra(CallkitConstants.EXTRA_CALLKIT_INCOMING_DATA)
        if (data == null) {
            finishAndRemoveTask()
            return
        }
        roomId = data.getString(CallkitConstants.EXTRA_CALLKIT_ID)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        setContentView(R.layout.activity_incoming_call)
        findViewById<TextView>(R.id.caller_name).text =
            data.getString(CallkitConstants.EXTRA_CALLKIT_NAME_CALLER)
        findViewById<TextView>(R.id.call_type).text =
            data.getString(CallkitConstants.EXTRA_CALLKIT_HANDLE)
        findViewById<Button>(R.id.accept).apply {
            text = data.getString(CallkitConstants.EXTRA_CALLKIT_TEXT_ACCEPT)
            setOnClickListener { accept(data) }
        }
        findViewById<Button>(R.id.decline).apply {
            text = data.getString(CallkitConstants.EXTRA_CALLKIT_TEXT_DECLINE)
            setOnClickListener { decline(data) }
        }
        // 画面の点灯と同時に着信音が止まらないようにする。
        FlutterCallkitIncomingPlugin.getInstance()
            ?.getCallkitSoundPlayerManager()
            ?.keepRingingOnFullScreen()
        finishWhenRingingExpires(data)
    }

    override fun onDestroy() {
        FlutterCallkitIncomingPlugin.unregisterEventCallback(callEventCallback)
        super.onDestroy()
    }

    // 着信音が鳴ったまま画面だけが閉じないよう、「戻る」では閉じない。
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() = Unit

    private fun accept(data: Bundle) {
        // Android 14以降、マイクを使うサービスは画面が見えている間でないと始められない。
        CallkitNotificationService.startServiceWithAction(
            this,
            CallkitConstants.ACTION_CALL_ACCEPT,
            data,
        )
        // 通知で応答した場合と同じ経路で、応答をDartに伝えて通話画面を開く。
        startActivity(
            TransparentActivity.getIntent(this, CallkitConstants.ACTION_CALL_ACCEPT, data),
        )
        finishAndRemoveTask()
    }

    private fun decline(data: Bundle) {
        sendBroadcast(CallkitIncomingBroadcastReceiver.getIntentDecline(this, data))
        finishAndRemoveTask()
    }

    // 時間切れの場合は、パッケージがイベントを送らない。
    private fun finishWhenRingingExpires(data: Bundle) {
        val now = System.currentTimeMillis()
        val startedAt = data.getLong(CallkitNotificationManager.EXTRA_TIME_START_CALL, now)
        val duration = data.getLong(CallkitConstants.EXTRA_CALLKIT_DURATION)
        window.decorView.postDelayed(::finishAndRemoveTask, startedAt + duration - now)
    }
}

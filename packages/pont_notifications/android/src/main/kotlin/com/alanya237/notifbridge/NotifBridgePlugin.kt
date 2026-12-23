package com.alanya237.notifbridge

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Ce que l'application branche sur le pont. Le plugin ne voit pas les classes
 * de l'app (MessageNotificationHelper) : c'est `TalkyApplication.onCreate`
 * qui renseigne ces gestionnaires, avant tout moteur Flutter.
 */
object NotifBridge {
    /** (contexte, conversation, msgID, texte) → la notification a-t-elle été touchée ? */
    @Volatile
    var remplacerTexte: ((Context, Int, Int, String) -> Boolean)? = null

    /** (msgID) → aucun texte ne viendra pour ce message : l'afficher sans attendre. */
    @Volatile
    var texteIndisponible: ((Int) -> Unit)? = null
}

/** Canal `alanya/notif_messages`, présent dans chaque moteur Flutter. */
class NotifBridgePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var canal: MethodChannel? = null
    private var contexte: Context? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        contexte = binding.applicationContext
        canal = MethodChannel(binding.binaryMessenger, "alanya/notif_messages").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        canal?.setMethodCallHandler(null)
        canal = null
        contexte = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "remplacerTexte" -> {
                val ctx = contexte
                val conv = call.argument<Int>("conversationId") ?: 0
                val msgID = call.argument<Int>("msgID") ?: 0
                val texte = call.argument<String>("texte").orEmpty()
                val gestionnaire = NotifBridge.remplacerTexte
                if (ctx == null || gestionnaire == null || conv <= 0 || msgID <= 0 || texte.isEmpty()) {
                    result.success(false)
                    return
                }
                // Hors du fil principal : la réécriture lit et écrit des
                // SharedPreferences (commit synchrone).
                Thread {
                    val ok = try {
                        gestionnaire(ctx, conv, msgID, texte)
                    } catch (e: Exception) {
                        Log.e(TAG, "remplacerTexte conv=$conv msgID=$msgID", e)
                        false
                    }
                    Handler(Looper.getMainLooper()).post { result.success(ok) }
                }.start()
            }
            "texteIndisponible" -> {
                val msgID = call.argument<Int>("msgID") ?: 0
                if (msgID > 0) {
                    try {
                        NotifBridge.texteIndisponible?.invoke(msgID)
                    } catch (e: Exception) {
                        Log.e(TAG, "texteIndisponible msgID=$msgID", e)
                    }
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        private const val TAG = "NotifE2ee"
    }
}

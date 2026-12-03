package org.thingsboard.app

import androidx.annotation.NonNull
import com.google.firebase.FirebaseApp
import com.google.firebase.appdistribution.FirebaseAppDistribution
import com.google.firebase.appdistribution.FirebaseAppDistributionException
import com.google.firebase.appdistribution.FirebaseAppDistributionException.Status
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    private var checkedAtStartup = false
    private var updateInProgress = false

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerTbWebAuth(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "monohub_app_updates")
            .setMethodCallHandler { call, result ->
                if (call.method == "checkForUpdates") {
                    checkForUpdates(result)
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onPostResume() {
        super.onPostResume()
        if (checkedAtStartup) return
        checkedAtStartup = true
        if (FirebaseApp.getApps(this).isNotEmpty() &&
            FirebaseAppDistribution.getInstance().isTesterSignedIn
        ) {
            checkForUpdates()
        }
    }

    private fun checkForUpdates(result: MethodChannel.Result? = null) {
        if (updateInProgress) {
            result?.success("skipped")
            return
        }
        if (FirebaseApp.getApps(this).isEmpty()) {
            result?.error("firebase-unavailable", null, null)
            return
        }

        updateInProgress = true
        FirebaseAppDistribution.getInstance().updateIfNewReleaseAvailable()
            .addOnCompleteListener { task ->
                updateInProgress = false
                val status = (task.exception as? FirebaseAppDistributionException)?.errorCode
                when {
                    task.isSuccessful ->
                        result?.success(if (task.result == null) "upToDate" else "handled")
                    status == Status.UPDATE_NOT_AVAILABLE ->
                        result?.success("upToDate")
                    task.isCanceled || status == Status.AUTHENTICATION_CANCELED ||
                        status == Status.INSTALLATION_CANCELED ->
                        result?.success("skipped")
                    else -> result?.error(status?.name ?: "update-failed", null, null)
                }
            }
    }

    fun registerTbWebAuth(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(flutterEngine.dartExecutor, "tb_web_auth")
        channel.setMethodCallHandler(TbWebAuthHandler(this))
    }

}

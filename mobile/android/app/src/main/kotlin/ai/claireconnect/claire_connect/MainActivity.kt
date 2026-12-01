package ai.claireconnect.claire_connect

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// The Nexconn plugin's native engine (rongcloud_im_wrapper_plugin) is a process-wide singleton bound to the first
// Flutter engine. If this activity is closed while the process survives, the next launch gets a new Flutter engine
// that never receives the SDK's callbacks ("FlutterJNI was detached from native C++"), and every chat fails with
// 34001 (not connected). So:
// - Back on the Home tab sends the app to the background (ShellScreen calls "moveToBack"), as messaging apps do.
// - If the activity is closed for good anyway (system back on the sign-in screen, swiped away), the process ends
//   with it, so the next launch starts clean.
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ai.claireconnect/app").setMethodCallHandler { call, result ->
            if (call.method == "moveToBack") {
                moveTaskToBack(true)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    override fun popSystemNavigator(): Boolean {
        moveTaskToBack(true)
        return true
    }

    override fun onDestroy() {
        val closing = isFinishing && !isChangingConfigurations
        super.onDestroy()
        if (closing) android.os.Process.killProcess(android.os.Process.myPid())
    }
}

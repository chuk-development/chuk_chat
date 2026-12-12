package dev.chuk.chat.assist

import android.os.Bundle
import android.view.View
import dev.chuk.chat.MainActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.android.RenderMode

class AssistOverlayActivity : AssistantHostActivity() {
  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chuk/assistant/account")
      .setMethodCallHandler { call, result ->
        val launcher = MainActivity.account
        when {
          call.method != "token" -> result.notImplemented()
          launcher == null -> result.success(null)
          else -> launcher.invokeMethod("token", null, result)
        }
      }
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    AssistantRuntime.overlayActivity = this
    AssistantRuntime.reset()
    AssistantRuntime.sessionActive = true
  }

  // noHistory prevents Android from delivering a microphone permission
  // result. Finish explicitly when the surface actually leaves the screen.
  override fun onStop() {
    super.onStop()
    if (!isChangingConfigurations && !isFinishing) finish()
  }

  override fun onDestroy() {
    if (AssistantRuntime.overlayActivity === this) {
      AssistantRuntime.overlayActivity = null
    }
    // The captured screen text must not outlive the surface that asked for it.
    AssistantRuntime.sessionActive = false
    AssistantRuntime.reset()
    super.onDestroy()
  }

  fun hideForScreenshot(capture: () -> Unit) {
    val root = window.decorView
    root.alpha = 0f
    root.visibility = View.INVISIBLE
    root.postDelayed({
      capture()
    }, 180)
  }

  fun showAfterScreenshot() {
    val root = window.decorView
    root.visibility = View.VISIBLE
    root.alpha = 1f
  }

  override fun getRenderMode(): RenderMode {
    return RenderMode.texture
  }

  override fun getBackgroundMode(): BackgroundMode {
    return BackgroundMode.transparent
  }

  override fun getInitialRoute(): String {
    return "/assistant-overlay"
  }
}

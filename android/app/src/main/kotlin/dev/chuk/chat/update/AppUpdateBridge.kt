package dev.chuk.chat.update

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Own class: two providers with the same class name clash in the manifest. */
class UpdateFileProvider : FileProvider()

/**
 * Installs an update the app downloaded itself
 * (lib/app/bootstrap/update_installer_io.dart).
 *
 * Channel `chuk/app_update`:
 *  - `canInstall`: true when the user allows this app to install packages.
 *  - `openInstallSettings`: opens the system page for that permission.
 *  - `install {path}`: opens the system package installer for the APK. Android
 *    accepts it only with the signing key of the installed app.
 */
class AppUpdateBridge(private val activity: Activity, messenger: BinaryMessenger) {
  init {
    MethodChannel(messenger, "chuk/app_update").setMethodCallHandler { call, result ->
      try {
        when (call.method) {
          "canInstall" -> result.success(canInstall())
          "openInstallSettings" -> {
            openInstallSettings()
            result.success(null)
          }
          "install" -> {
            install(requireNotNull(call.argument<String>("path")))
            result.success(null)
          }
          else -> result.notImplemented()
        }
      } catch (e: Exception) {
        result.error("update_failed", e.javaClass.simpleName, null)
      }
    }
  }

  // Before Android 8 there is one system-wide switch, and the installer
  // itself asks for it.
  private fun canInstall(): Boolean =
    Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
      activity.packageManager.canRequestPackageInstalls()

  private fun openInstallSettings() {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
    activity.startActivity(
      Intent(
        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
        Uri.parse("package:${activity.packageName}"),
      ),
    )
  }

  private fun install(path: String) {
    val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", File(path))
    activity.startActivity(
      Intent(Intent.ACTION_VIEW)
        .setDataAndType(uri, "application/vnd.android.package-archive")
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
    )
  }
}

package io.github.e3fko.landrop

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.Settings
import android.webkit.MimeTypeMap
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import io.flutter.plugin.common.BinaryMessenger.TaskQueueOptions
import java.util.concurrent.Executors

/** Connects Dart with Android. Lives as long as the Flutter engine. */
class PlatformBridge(private val context: Context, engine: FlutterEngine) : MethodChannel.MethodCallHandler {
    private val messenger = engine.dartExecutor.binaryMessenger
    private val channel = MethodChannel(messenger, "landrop/platform")
    private val files = FileAccess(context)
    private val background = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val multicastLock = context.getSystemService(WifiManager::class.java)
        .createMulticastLock("landrop:discovery").apply { setReferenceCounted(false) }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingPermission: MethodChannel.Result? = null
    private val shared = mutableListOf<Map<String, Any?>>()
    private var shareFailed = false
    var activity: Activity? = null

    init {
        channel.setMethodCallHandler(this)
        val queue = messenger.makeBackgroundTaskQueue(TaskQueueOptions().setIsSerial(false))
        MethodChannel(messenger, "landrop/files", StandardMethodCodec.INSTANCE, queue).setMethodCallHandler(files)
        NetworkBinder(context.getSystemService(ConnectivityManager::class.java)) {
            channel.invokeMethod("networkChanged", null)
        }.start()
        instance = this
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "deviceName" -> result.success(
                Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL,
            )
            "pickFiles" -> pick(
                result,
                PICK_FILES,
                Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*")
                    .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true),
            )
            "pickFolder" -> pick(result, PICK_FOLDER, Intent(Intent.ACTION_OPEN_DOCUMENT_TREE))
            "pickSaveFolder" -> pick(result, PICK_SAVE_FOLDER, Intent(Intent.ACTION_OPEN_DOCUMENT_TREE))
            "takeShared" -> {
                result.success(mapOf("items" to shared.toList(), "failed" to shareFailed))
                shared.clear()
                shareFailed = false
            }
            "multicast" -> {
                if (call.arguments == true) multicastLock.acquire() else multicastLock.release()
                result.success(null)
            }
            "showService" -> result.success(
                TransferService.show(
                    context,
                    TransferService.State(
                        call.argument("title")!!,
                        call.argument("text")!!,
                        call.argument("progress")!!,
                        call.argument("active")!!,
                    ),
                ),
            )
            "hideService" -> {
                TransferService.hide()
                result.success(null)
            }
            "showOffer" -> {
                TransferService.showOffer(
                    context,
                    call.argument("id")!!,
                    call.argument("title")!!,
                    call.argument("text")!!,
                    call.argument("accept"),
                    call.argument("decline"),
                )
                result.success(null)
            }
            "hideOffer" -> {
                TransferService.hideOffer(context, call.arguments as String)
                result.success(null)
            }
            "requestNotifications" -> requestNotifications(result)
            "openFile" -> result.success(openFile(Uri.parse(call.argument("uri")), call.argument("name")!!))
            "openFolder" -> result.success(openFolder(call.arguments as String?))
            else -> result.notImplemented()
        }
    }

    fun answerOffer(id: String, accept: Boolean) =
        channel.invokeMethod("offerAnswered", mapOf("id" to id, "accept" to accept))

    // --------------------------------------------------------------- pickers

    private fun pick(result: MethodChannel.Result, request: Int, intent: Intent) {
        val host = activity
        if (host == null) {
            result.success(null)
            return
        }
        pendingResult?.success(null)
        pendingResult = result
        try {
            @Suppress("DEPRECATION")
            host.startActivityForResult(intent, request)
        } catch (e: ActivityNotFoundException) {
            pendingResult = null
            result.error("no_picker", e.toString(), null)
        }
    }

    fun onActivityResult(request: Int, resultCode: Int, data: Intent?) {
        if (request !in PICK_FILES..PICK_SAVE_FOLDER) return
        val result = pendingResult ?: return
        pendingResult = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(null)
            return
        }
        runInBackground(result) {
            when (request) {
                PICK_FILES -> urisOf(data).map { uri ->
                    persist(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    files.describe(uri)
                }
                PICK_FOLDER -> {
                    val tree = data.data!!
                    persist(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    files.listTree(tree)
                }
                else -> {
                    val tree = data.data!!
                    persist(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    tree.toString()
                }
            }
        }
    }

    /** Lets a transfer continue after the app was restarted. */
    private fun persist(uri: Uri, flags: Int) {
        val resolver = context.contentResolver
        try {
            // Android limits the number of grants, so old read-only ones go.
            val old = resolver.persistedUriPermissions.filter { !it.isWritePermission }.sortedBy { it.persistedTime }
            if (old.size > 400) {
                old.take(old.size - 400).forEach {
                    resolver.releasePersistableUriPermission(it.uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            }
            resolver.takePersistableUriPermission(uri, flags)
        } catch (e: SecurityException) {
            // Some providers do not offer lasting access; this session works.
        }
    }

    private fun runInBackground(result: MethodChannel.Result, work: () -> Any?) {
        background.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("io", e.toString(), null) }
            }
        }
    }

    private fun urisOf(intent: Intent): List<Uri> {
        val clip = intent.clipData
        if (clip != null) return (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        return listOfNotNull(intent.data)
    }

    // ----------------------------------------------------------------- share

    fun onShareIntent(intent: Intent) {
        if (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE) return
        @Suppress("DEPRECATION")
        val streams: List<Uri> = if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        } else {
            listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        }
        // Other apps may only hand over content they own, never file paths.
        val allowed = streams.filter {
            it.scheme == "content" && it.authority?.startsWith(context.packageName) != true
        }
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
        background.execute {
            val items = mutableListOf<Map<String, Any?>>()
            var failed = allowed.size < streams.size
            for (uri in allowed) {
                try {
                    items += files.describe(uri)
                } catch (e: Exception) {
                    failed = true
                }
            }
            if (streams.isEmpty() && !text.isNullOrEmpty()) items += files.describeText(text)
            main.post {
                shared += items
                shareFailed = shareFailed || failed
                channel.invokeMethod("shared", null)
            }
        }
    }

    // ----------------------------------------------------------- permissions

    private fun requestNotifications(result: MethodChannel.Result) {
        val host = activity
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
        } else if (host == null || pendingPermission != null) {
            result.success(false)
        } else {
            pendingPermission = result
            host.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS)
        }
    }

    fun onPermissionResult(request: Int, results: IntArray) {
        if (request != NOTIFICATIONS) return
        pendingPermission?.success(results.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        pendingPermission = null
    }

    // --------------------------------------------------------------- opening

    private fun openFile(uri: Uri, name: String): Boolean {
        val extension = name.substringAfterLast('.', "").lowercase()
        val type = context.contentResolver.getType(uri)
            ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension) ?: "*/*"
        return launch(
            Intent(Intent.ACTION_VIEW).setDataAndType(uri, type).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
    }

    private fun openFolder(tree: String?): Boolean {
        val folder = if (tree != null) {
            val uri = Uri.parse(tree)
            DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri))
        } else {
            DocumentsContract.buildDocumentUri(FileAccess.EXTERNAL_STORAGE, "primary:Download/LanDrop")
        }
        val view = Intent(Intent.ACTION_VIEW)
            .setDataAndType(folder, DocumentsContract.Document.MIME_TYPE_DIR)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return launch(view) || launch(Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS))
    }

    private fun launch(intent: Intent): Boolean = try {
        (activity ?: context).startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (e: ActivityNotFoundException) {
        false
    } catch (e: SecurityException) {
        false
    }

    companion object {
        private const val PICK_FILES = 101
        private const val PICK_FOLDER = 102
        private const val PICK_SAVE_FOLDER = 103
        private const val NOTIFICATIONS = 104

        var instance: PlatformBridge? = null
            private set
    }
}

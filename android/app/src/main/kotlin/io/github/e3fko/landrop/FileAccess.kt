package io.github.e3fko.landrop

import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.OsConstants
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/** Streams files through MediaStore and the Storage Access Framework. */
class FileAccess(private val context: Context) : MethodChannel.MethodCallHandler {
    private class Handle(
        val descriptor: ParcelFileDescriptor,
        val input: FileInputStream?,
        val output: FileOutputStream?,
    )

    private val resolver: ContentResolver = context.contentResolver
    private val handles = ConcurrentHashMap<Int, Handle>()
    private val nextHandle = AtomicInteger(1)
    private val folders = ConcurrentHashMap<String, Uri>()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            result.success(handle(call))
        } catch (e: NotImplementedError) {
            result.notImplemented()
        } catch (e: Exception) {
            result.error(if (isDiskFull(e)) "disk_full" else "io", e.toString(), null)
        }
    }

    private fun handle(call: MethodCall): Any? = when (call.method) {
        "openRead" -> openRead(Uri.parse(call.argument("uri")))
        "read" -> read(call.argument("handle")!!, call.argument("max")!!)
        "openPart" -> openPart(Uri.parse(call.argument("uri")))
        "length" -> handles.getValue(call.argument("handle")!!).output!!.channel.size()
        "append" -> {
            handles.getValue(call.argument("handle")!!).output!!.write(call.argument<ByteArray>("bytes")!!)
            null
        }
        "close" -> close(call.argument("handle")!!)
        "freeSpace" -> freeSpace(call.argument("tree"))
        "createPart" -> createPart(call.argument("tree"), call.argument("path")!!).toString()
        "finish" -> finish(Uri.parse(call.argument("uri")), call.argument("path")!!).toString()
        "discard" -> discard(Uri.parse(call.argument("uri")))
        "createFolder" -> createFolder(call.argument("tree"), call.argument("path")!!)
        else -> throw NotImplementedError()
    }

    // ------------------------------------------------------------- streams

    private fun openRead(uri: Uri): Int {
        val descriptor = resolver.openFileDescriptor(uri, "r") ?: throw FileNotFoundException("$uri")
        return register(Handle(descriptor, FileInputStream(descriptor.fileDescriptor), null))
    }

    private fun openPart(uri: Uri): Int {
        val descriptor = resolver.openFileDescriptor(uri, "rw") ?: throw FileNotFoundException("$uri")
        val output = FileOutputStream(descriptor.fileDescriptor)
        output.channel.position(output.channel.size())
        return register(Handle(descriptor, null, output))
    }

    private fun register(handle: Handle): Int {
        val id = nextHandle.getAndIncrement()
        handles[id] = handle
        return id
    }

    private fun read(id: Int, max: Int): ByteArray {
        val handle = handles.getValue(id)
        val buffer = ByteArray(max)
        var filled = 0
        while (filled < max) {
            val count = handle.input!!.read(buffer, filled, max - filled)
            if (count < 0) {
                // Reports a provider that failed instead of reaching the end.
                if (handle.descriptor.canDetectErrors()) handle.descriptor.checkError()
                break
            }
            filled += count
        }
        return if (filled == max) buffer else buffer.copyOf(filled)
    }

    private fun close(id: Int): Any? {
        val handle = handles.remove(id) ?: return null
        handle.input?.close()
        handle.output?.close()
        handle.descriptor.close()
        return null
    }

    // ------------------------------------------------------------- receiving

    private fun createPart(tree: String?, path: String): Uri {
        val name = path.substringAfterLast('/')
        val folder = path.substringBeforeLast('/', "")
        if (tree != null) {
            val parent = treeFolder(Uri.parse(tree), folder)
            return DocumentsContract.createDocument(resolver, parent, OCTET_STREAM, name + PART_SUFFIX)
                ?: throw IOException("cannot create $path")
        }
        return try {
            insertPending(folder, name)
        } catch (e: IllegalStateException) {
            // MediaStore stops numbering after 32 equal names.
            val dot = name.lastIndexOf('.').takeIf { it > 0 } ?: name.length
            insertPending(folder, "${name.substring(0, dot)} (${System.currentTimeMillis()})${name.substring(dot)}")
        }
    }

    private fun insertPending(folder: String, name: String): Uri {
        val extension = name.substringAfterLast('.', "").lowercase()
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(
                MediaStore.MediaColumns.MIME_TYPE,
                MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension) ?: OCTET_STREAM,
            )
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath(folder))
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val collection = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        return resolver.insert(collection, values) ?: throw IllegalStateException("cannot create $name")
    }

    private fun finish(uri: Uri, path: String): Uri {
        val name = path.substringAfterLast('/')
        if (uri.authority == MediaStore.AUTHORITY) {
            val values = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            if (resolver.update(uri, values, null, null) != 1) throw IOException("cannot publish $path")
            return uri
        }
        // Document providers pick a free name themselves when this one is taken.
        return DocumentsContract.renameDocument(resolver, uri, name) ?: uri
    }

    private fun discard(uri: Uri): Any? {
        try {
            if (uri.authority == MediaStore.AUTHORITY) {
                resolver.delete(uri, null, null)
            } else {
                DocumentsContract.deleteDocument(resolver, uri)
            }
        } catch (e: FileNotFoundException) {
            // Already gone.
        } catch (e: IllegalArgumentException) {
            // Providers also use this for a missing document.
        }
        return null
    }

    private fun createFolder(tree: String?, path: String): Any? {
        if (tree != null) {
            treeFolder(Uri.parse(tree), path)
        } else {
            // MediaStore has no folders of its own. Direct creation works on
            // Android 11+; on Android 10 empty folders are left out.
            @Suppress("DEPRECATION")
            File(Environment.getExternalStorageDirectory(), relativePath(path)).mkdirs()
        }
        return null
    }

    private fun freeSpace(tree: String?): Long? {
        if (tree != null && !isPrimaryStorage(Uri.parse(tree))) return null
        @Suppress("DEPRECATION")
        return StatFs(Environment.getExternalStorageDirectory().path).availableBytes
    }

    private fun isPrimaryStorage(tree: Uri) =
        tree.authority == EXTERNAL_STORAGE &&
            DocumentsContract.getTreeDocumentId(tree).startsWith("primary:")

    private fun relativePath(folder: String): String {
        val base = "${Environment.DIRECTORY_DOWNLOADS}/LanDrop"
        return if (folder.isEmpty()) base else "$base/$folder"
    }

    /** Finds or creates a nested folder inside a user-selected tree. */
    @Synchronized
    private fun treeFolder(tree: Uri, path: String): Uri {
        var current = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        var key = tree.toString()
        for (segment in path.split('/').filter { it.isNotEmpty() }) {
            key += "/$segment"
            val cached = folders[key]
            current = if (cached != null && exists(cached)) {
                cached
            } else {
                val found = childFolder(tree, current, segment)
                    ?: DocumentsContract.createDocument(resolver, current, Document.MIME_TYPE_DIR, segment)
                    ?: throw IOException("cannot create folder $path")
                folders[key] = found
                found
            }
        }
        return current
    }

    private fun exists(uri: Uri): Boolean = try {
        resolver.query(uri, arrayOf(Document.COLUMN_DOCUMENT_ID), null, null, null)?.use { it.moveToFirst() } ?: false
    } catch (e: Exception) {
        false
    }

    private fun childFolder(tree: Uri, parent: Uri, name: String): Uri? {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(parent))
        resolver.query(children, CHILD_COLUMNS, null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                if (cursor.getString(1) == name && cursor.getString(2) == Document.MIME_TYPE_DIR) {
                    return DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0))
                }
            }
        }
        return null
    }

    // --------------------------------------------------------------- sending

    /** Describes one picked or shared file. */
    fun describe(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size = -1L
        resolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameColumn = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (nameColumn >= 0) name = cursor.getString(nameColumn)
                if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) size = cursor.getLong(sizeColumn)
            }
        }
        // The descriptor knows the true length when the provider's column lies.
        val actual = resolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: -1L
        if (actual >= 0) size = actual
        val finalName = name ?: uri.lastPathSegment?.substringAfterLast('/') ?: "file"
        if (actual < 0) {
            // A stream of unknown length: store it once so its size is certain.
            val copy = cacheFile()
            resolver.openInputStream(uri)!!.use { input -> copy.outputStream().use { input.copyTo(it, 1 shl 18) } }
            return entry(finalName, copy.length(), 0, copy.path, false)
        }
        return entry(finalName, size, 0, uri.toString(), false)
    }

    fun describeText(text: String): Map<String, Any?> {
        val file = cacheFile()
        file.writeText(text)
        val stamp = java.text.SimpleDateFormat("yyyy-MM-dd HHmmss", java.util.Locale.ROOT).format(java.util.Date())
        return entry("Text $stamp.txt", file.length(), 0, file.path, false)
    }

    private fun cacheFile(): File {
        val folder = File(context.cacheDir, "shared").apply { mkdirs() }
        val limit = System.currentTimeMillis() - 7L * 24 * 3600 * 1000
        folder.listFiles()?.filter { it.lastModified() < limit }?.forEach { it.delete() }
        return File.createTempFile("share", null, folder)
    }

    /** Lists a whole folder picked by the user. */
    fun listTree(tree: Uri): List<Map<String, Any?>> {
        val root = DocumentsContract.getTreeDocumentId(tree)
        val rootUri = DocumentsContract.buildDocumentUriUsingTree(tree, root)
        val rootName = resolver.query(rootUri, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "folder"
        val result = mutableListOf(entry(rootName, 0, 0, rootUri.toString(), true))
        val pending = ArrayDeque(listOf(root to listOf(rootName)))
        while (pending.isNotEmpty()) {
            val (id, path) = pending.removeFirst()
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
            resolver.query(children, CHILD_COLUMNS, null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    val childId = cursor.getString(0)
                    val childPath = path + (cursor.getString(1) ?: "file")
                    val uri = DocumentsContract.buildDocumentUriUsingTree(tree, childId)
                    val isDir = cursor.getString(2) == Document.MIME_TYPE_DIR
                    if (isDir) pending.add(childId to childPath)
                    var size = if (isDir || cursor.isNull(3)) 0 else cursor.getLong(3)
                    if (!isDir && cursor.isNull(3)) {
                        size = resolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: 0
                    }
                    result += entry(childPath, size, if (isDir) 0 else cursor.getLong(4), uri.toString(), isDir)
                }
            }
        }
        return result
    }

    private fun entry(name: String, size: Long, modified: Long, uri: String, dir: Boolean) =
        entry(listOf(name), size, modified, uri, dir)

    private fun entry(path: List<String>, size: Long, modified: Long, uri: String, dir: Boolean): Map<String, Any?> =
        mapOf("path" to path, "size" to size, "modified" to modified, "uri" to uri, "dir" to dir)

    private fun isDiskFull(e: Throwable): Boolean {
        var cause: Throwable? = e
        while (cause != null) {
            if (cause is ErrnoException && cause.errno == OsConstants.ENOSPC) return true
            if (cause.message?.contains("ENOSPC") == true) return true
            cause = cause.cause
        }
        return false
    }

    companion object {
        const val EXTERNAL_STORAGE = "com.android.externalstorage.documents"
        private const val OCTET_STREAM = "application/octet-stream"
        private const val PART_SUFFIX = ".landrop-part"
        private val CHILD_COLUMNS = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_SIZE,
            Document.COLUMN_LAST_MODIFIED,
        )
    }
}

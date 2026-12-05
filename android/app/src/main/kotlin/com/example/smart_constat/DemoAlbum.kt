package com.example.smart_constat

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Point
import android.os.Build
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.util.Size
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.util.concurrent.Executors

internal class DemoAlbum(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "axiora/demo_album")
    private val worker = Executors.newSingleThreadExecutor()
    private val resolver = activity.contentResolver
    private val demoTree = DocumentsContract.buildTreeDocumentUri(STORAGE_PROVIDER, DEMO_FOLDER_ID)

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "listPhotos" -> runInBackground(result) {
                    listPhotos().map { mapOf("id" to it.id, "name" to it.name) }
                }
                "thumbnail" -> runInBackground(result) { thumbnail(call.argument<String>("id")) }
                "readPhoto" -> runInBackground(result) { readPhoto(call.argument<String>("id")) }
                else -> result.notImplemented()
            }
        }
    }

    private fun listPhotos(): List<Photo> {
        val hasReadGrant = resolver.persistedUriPermissions.any {
            it.uri == demoTree && it.isReadPermission
        }
        if (!hasReadGrant) throw AlbumException("folder_unreadable")

        val children = DocumentsContract.buildChildDocumentsUriUsingTree(demoTree, DEMO_FOLDER_ID)
        val columns = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE)
        return resolver.query(children, columns, null, null, null)?.use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    val mimeType = cursor.getString(2) ?: continue
                    val id = cursor.getString(0) ?: continue
                    if (!mimeType.startsWith("image/") || !id.startsWith(DEMO_CHILD_PREFIX)) continue
                    val name = id.removePrefix(DEMO_CHILD_PREFIX)
                    if (name.isEmpty() || '/' in name || name == "." || name == "..") continue
                    add(Photo(id, cursor.getString(1) ?: name, mimeType))
                }
            }.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })
        } ?: throw AlbumException("folder_unreadable")
    }

    private fun thumbnail(id: String?): ByteArray? {
        val photo = listPhotos().firstOrNull { it.id == id } ?: return null
        val uri = DocumentsContract.buildDocumentUriUsingTree(demoTree, photo.id)
        val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            resolver.loadThumbnail(uri, Size(256, 256), null)
        } else {
            DocumentsContract.getDocumentThumbnail(resolver, uri, Point(256, 256), null)
        } ?: return null
        return try {
            ByteArrayOutputStream().use { bytes ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 85, bytes)
                bytes.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun readPhoto(id: String?): String {
        val photo = listPhotos().firstOrNull { it.id == id } ?: throw AlbumException("photo_unreadable")
        val uri = DocumentsContract.buildDocumentUriUsingTree(demoTree, photo.id)
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(photo.mimeType) ?: "img"
        val copy = File.createTempFile("axiora-demo-", ".$extension", activity.cacheDir)
        try {
            val source = resolver.openInputStream(uri) ?: throw FileNotFoundException()
            source.use { input -> copy.outputStream().use { input.copyTo(it) } }
            return copy.absolutePath
        } catch (error: Exception) {
            copy.delete()
            throw error
        }
    }

    private fun runInBackground(result: MethodChannel.Result, operation: () -> Any?) {
        worker.execute {
            try {
                result.success(operation())
            } catch (error: AlbumException) {
                result.error(error.code, null, null)
            } catch (_: Exception) {
                result.error("album_unreadable", null, null)
            }
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    private data class Photo(val id: String, val name: String, val mimeType: String)
    private class AlbumException(val code: String) : Exception()

    private companion object {
        const val STORAGE_PROVIDER = "com.android.externalstorage.documents"
        const val DEMO_FOLDER_ID = "primary:Pictures/demo"
        const val DEMO_CHILD_PREFIX = "$DEMO_FOLDER_ID/"
    }
}

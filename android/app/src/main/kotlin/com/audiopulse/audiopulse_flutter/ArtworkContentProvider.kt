package com.audiopulse.audiopulse_flutter

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import java.io.File
import java.io.FileNotFoundException

/**
 * Read-only ContentProvider exposing cached local artwork files (`filesDir/covers/`)
 * to external system components such as Android Auto and MediaStyle notifications.
 */
class ArtworkContentProvider : ContentProvider() {
    companion object {
        private val ALLOWED_FILENAME_REGEX = Regex(
            "^art_(?:yt43_)?[0-9a-f]{16}\\.(?:jpg|png|webp|gif)$"
        )
    }

    override fun onCreate(): Boolean = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") {
            throw SecurityException("ArtworkContentProvider is strictly read-only.")
        }
        val ctx = context ?: throw FileNotFoundException("Context unavailable.")
        val segments = uri.pathSegments
        if (segments.size != 1) {
            throw FileNotFoundException("Invalid artwork URI.")
        }
        val filename = segments[0]
        if (!ALLOWED_FILENAME_REGEX.matches(filename)) {
            throw FileNotFoundException("Unsupported artwork filename.")
        }
        val coversDir = File(ctx.filesDir, "covers").canonicalFile
        val targetFile = File(coversDir, filename).canonicalFile
        if (targetFile.parentFile != coversDir || !targetFile.isFile || targetFile.length() <= 0L) {
            throw FileNotFoundException("Artwork file not found.")
        }
        return ParcelFileDescriptor.open(targetFile, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String? {
        val filename = uri.lastPathSegment ?: return null
        if (!ALLOWED_FILENAME_REGEX.matches(filename)) return null
        return when {
            filename.endsWith(".jpg") -> "image/jpeg"
            filename.endsWith(".png") -> "image/png"
            filename.endsWith(".webp") -> "image/webp"
            filename.endsWith(".gif") -> "image/gif"
            else -> null
        }
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?
    ): Int = 0
}

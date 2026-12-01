package agersant.polaris

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import java.io.File
import java.io.FileNotFoundException

/**
 * Serves cached artwork to media browsing clients such as Android Auto, which run in another process
 * and cannot read files of this app directly (nor fetch artwork from the server, which requires a session).
 *
 * URIs look like content://agersant.polaris.artwork/v5/image_<sha1>. Only files of the media cache
 * whose names match this pattern can be read, and only for reading. They contain album and artist
 * pictures, nothing else.
 */
class ArtworkProvider : ContentProvider() {

    companion object {
        private val CACHE_VERSION = Regex("v[0-9]{1,3}")
        private val IMAGE_FILE = Regex("image_[0-9a-f]{40}")

        // Artwork is downloaded when the media browser lists it, so it may still be on its way
        private const val WAIT_FOR_DOWNLOAD_MS = 10_000L
        private const val POLL_INTERVAL_MS = 200L
    }

    override fun onCreate(): Boolean = true

    override fun getType(uri: Uri): String = "image/*"

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") {
            throw SecurityException("Artwork is read-only")
        }
        val segments = uri.pathSegments
        if (segments.size != 2 || !CACHE_VERSION.matches(segments[0]) || !IMAGE_FILE.matches(segments[1])) {
            throw FileNotFoundException("Not an artwork URI")
        }
        val cacheDir = context?.cacheDir ?: throw FileNotFoundException("No cache directory")
        val file = File(File(File(cacheDir, "media"), segments[0]), segments[1])

        val deadline = SystemClock.elapsedRealtime() + WAIT_FOR_DOWNLOAD_MS
        while (!file.isFile && SystemClock.elapsedRealtime() < deadline) {
            Thread.sleep(POLL_INTERVAL_MS)
        }
        if (!file.isFile) {
            throw FileNotFoundException("Artwork not available")
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()

    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()
}

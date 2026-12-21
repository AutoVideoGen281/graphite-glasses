package com.graphiteglasses.phone

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.media.ExifInterface
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.util.UUID

/** Photos and videos attached in the chat. */
class Attachments(private val context: Context) {
    private val resolver = context.contentResolver
    val folder = File(context.filesDir, "attachments")

    class Line(val role: String, val text: String, val files: List<Attachment>)

    /** The chat for ChatGPT. Only the newest question carries its photos, made small; earlier ones are mentioned in words.
     * Videos are only mentioned: ChatGPT can't watch them here. */
    fun messages(lines: List<Line>): List<ChatGPT.Message> {
        val newest = lines.indexOfLast { it.role == "user" }
        return lines.mapIndexed { i, l ->
            if (l.files.isEmpty()) return@mapIndexed ChatGPT.Message(l.role, l.text)
            val photos = if (i == newest) l.files.filter { it.kind == Attachment.Kind.PHOTO }.mapNotNull { small(it.path) } else emptyList()
            val note = "[Attached ${TelegramTools.count(l.files)}${if (i == newest) "" else " earlier in the chat"}]"
            ChatGPT.Message(l.role, if (l.text.isEmpty()) note else l.text + "\n" + note, photos)
        }
    }

    /** A JPEG at most [side] pixels wide or high, as a data URL. ImageDecoder turns the picture the right way up. */
    fun small(path: String, side: Int = 1024): String? = runCatching {
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(File(path))) { d, info, _ ->
            val big = maxOf(info.size.width, info.size.height)
            if (big > side) d.setTargetSize(info.size.width * side / big, info.size.height * side / big)
            d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 70, out)
        bitmap.recycle()
        "data:image/jpeg;base64," + Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }.getOrNull()

    /** Copies a picked file into the app's folder, without where it was taken: photos and videos from a phone carry the place
     * in their metadata, and they may be sent on to other people. HEIC photos become JPEG, which Telegram and ChatGPT both take.
     * Null when the place can't be taken out: then the file isn't kept. */
    fun keep(uri: String): Uri? {
        folder.mkdirs()
        val from = Uri.parse(uri)
        val types = android.webkit.MimeTypeMap.getSingleton()
        val named = (from.lastPathSegment ?: "").substringAfterLast('.', "").lowercase()
        val type = resolver.getType(from) ?: types.getMimeTypeFromExtension(named) ?: ""
        // Links from the photo picker may have no extension.
        val ext = named.ifEmpty { types.getExtensionFromMimeType(type)?.lowercase() ?: "" }
        val to = File(folder, "${UUID.randomUUID()}." + when {
            type.startsWith("video/") -> "mp4"
            ext == "heic" || ext == "heif" -> "jpg"
            else -> ext.ifEmpty { "jpg" }
        })
        val ok = runCatching {
            when {
                type.startsWith("video/") -> video(from, to)
                to.extension == "jpg" && ext != "jpg" && ext != "jpeg" -> {
                    // Drawn again as a JPEG, which carries no metadata at all. ImageDecoder turns it the right way up.
                    val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, from)) { d, _, _ -> d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE }
                    to.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }
                    bitmap.recycle()
                }
                else -> {
                    requireNotNull(resolver.openInputStream(from)).use { input -> to.outputStream().use { input.copyTo(it) } }
                    unplace(to)
                }
            }
            !located(to)
        }.getOrDefault(false)
        if (!ok) { to.delete(); return null }
        return Uri.fromFile(to)
    }

    /** Whether a kept file still says where it was taken. */
    fun located(file: File): Boolean = runCatching {
        if (file.extension == "mp4") return@runCatching MediaMetadataRetriever().run {
            try { setDataSource(file.path); extractMetadata(MediaMetadataRetriever.METADATA_KEY_LOCATION) != null } finally { release() }
        }
        if (file.extension !in EXIF) return@runCatching false
        val exif = ExifInterface(file.path)
        PLACE_TAGS.any { exif.getAttribute(it) != null }
    }.getOrDefault(true)

    /** Takes the GPS tags out of a photo's EXIF. The picture itself isn't touched, and which way up it goes stays. */
    private fun unplace(file: File) {
        if (file.extension !in EXIF) return
        val exif = ExifInterface(file.path)
        if (PLACE_TAGS.none { exif.getAttribute(it) != null }) return
        PLACE_TAGS.forEach { exif.setAttribute(it, null) }
        exif.saveAttributes()
    }

    /** Copies a video's sound and pictures as they are into a new MP4, which leaves out the place and the rest of its metadata. */
    private fun video(from: Uri, to: File) {
        val extractor = MediaExtractor()
        val muxer = MediaMuxer(to.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            extractor.setDataSource(context, from, null)
            MediaMetadataRetriever().run {
                try {
                    setDataSource(context, from)
                    extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull()?.let(muxer::setOrientationHint)
                } finally { release() }
            }
            val tracks = HashMap<Int, Int>()
            var size = 1 shl 20
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (!mime.startsWith("video/") && !mime.startsWith("audio/")) continue
                extractor.selectTrack(i)
                tracks[i] = muxer.addTrack(format)
                if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) size = maxOf(size, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE))
            }
            require(tracks.isNotEmpty())
            muxer.start()
            val buffer = ByteBuffer.allocate(size)
            val info = MediaCodec.BufferInfo()
            while (true) {
                val n = extractor.readSampleData(buffer, 0)
                if (n < 0) break
                val key = extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                info.set(0, n, extractor.sampleTime, if (key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                muxer.writeSampleData(tracks.getValue(extractor.sampleTrackIndex), buffer, info)
                extractor.advance()
            }
            muxer.stop()
        } finally {
            runCatching { muxer.release() }
            extractor.release()
        }
    }

    /** A kept file, by its name in the attachments folder. Null for anything else. */
    fun here(uri: String): File? {
        val name = Uri.parse(uri).lastPathSegment ?: return null
        if (name.isEmpty() || name == "." || name == ".." || '/' in name) return null
        return File(folder, name).takeIf { it.isFile }
    }

    /** Deletes kept files that no saved chat uses any more. Files are matched by name. */
    fun forget(keep: List<String>) {
        val used = keep.mapNotNull { Uri.parse(it).lastPathSegment }.toSet()
        folder.listFiles()?.forEach { if (it.name !in used) it.delete() }
    }

    private companion object {
        /** Kinds of photo whose EXIF can be changed in place. */
        val EXIF = setOf("jpg", "jpeg", "png", "webp")
        /** Every EXIF tag about where a photo was taken. */
        val PLACE_TAGS = ExifInterface::class.java.fields
            .filter { it.name.startsWith("TAG_GPS_") && it.type == String::class.java }
            .map { it.get(null) as String }
    }
}

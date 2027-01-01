package io.crossp.clip_app

/** What one tap on the tile or the notification button read. */
data class ClipboardRead(
    val trigger: String,
    /** "read", "empty", "sensitive" (not read) or "no focus" (Android didn't let us read). */
    val outcome: String,
    val types: List<String> = emptyList(),
    val text: String? = null,
    val millis: Long,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "trigger" to trigger,
        "outcome" to outcome,
        "types" to types,
        "text" to text,
        "millis" to millis,
        "details" to (types + "$millis ms").joinToString(" · "),
    )
}

/** The last reads, newest first. Kept in memory only: clipboard text is never saved or logged. */
object ClipboardReads {
    private const val MAX = 10
    private val reads = ArrayDeque<ClipboardRead>()

    @Synchronized
    fun add(read: ClipboardRead) {
        reads.addFirst(read)
        while (reads.size > MAX) reads.removeLast()
    }

    @Synchronized
    fun all(): List<ClipboardRead> = reads.toList()
}

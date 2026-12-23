package com.graphiteglasses.app.link

/**
 * The phone's side of the conversation: messages in, messages out. No Bluetooth here, so tests can run it.
 * Call everything on one thread.
 *
 * The rules come from lukas-kit: one message at a time, and an ended turn never comes back.
 * Confirming every reply piece takes about 33 ms each, so only every 20th and the last one are confirmed.
 * The glasses ask again for any piece that gets lost.
 *
 * Glasses that can take an open reply (protocol/BLUETOOTH.md) get the sound piece by piece while it is being made.
 * Others get it all at once, when it is finished.
 */
class PhoneLink(
    /** Gets the wearer's voice and gives the sound to play through [Reply], as it is made. */
    private val stream: (ShortArray, Reply) -> Unit,
    /** Sends one message. When the flag is false, the glasses don't have to confirm it. */
    private val write: (ByteArray, Boolean) -> Unit,
    private val report: (Event) -> Unit,
) {
    /** For tests and the bench: the same sound for every turn, straight away. */
    constructor(answer: (ShortArray) -> ShortArray, write: (ByteArray, Boolean) -> Unit, report: (Event) -> Unit) :
        this(stream = { voice: ShortArray, reply: Reply -> reply.add(answer(voice)); reply.end() }, write = write, report = report)

    /** Where the answer's sound goes. Call it on the link's thread: [add] as sound is made, then [end] once. Ending with no sound at all cancels the turn. */
    inner class Reply internal constructor(private val id: Int, pieces: Int) {
        /** The most sound these glasses can take, in samples. Anything after it is dropped. */
        val longest = pieces * Adpcm.SAMPLES
        fun add(samples: ShortArray) = add(samples, id)
        fun end() = end(id)
    }

    enum class Event { REPLYING, PLAYED, CANCELED }

    /** The wearer started talking. The rest of the voice, and the wish for an answer, come later. */
    var onTalking: () -> Unit = {}
    /** More of the voice, in order and without gaps, while the wearer is still talking. All of it comes again at the end. */
    var onVoice: (ShortArray) -> Unit = {}
    var online = false
        private set
    /** A message is on its way and Bluetooth isn't ready for the next one yet. */
    var waiting = false
        private set
    /** The current turn, or 0. */
    var turn = 0
        private set

    private var recent = 0
    /** The voice so far, up to the first piece that is missing: [got] pieces. */
    private var voice = ShortArray(0)
    private var got = 0
    /** Pieces that came after a missing one. */
    private val later = HashMap<Int, ShortArray>()
    /** The highest piece so far, and the last one asked for again, when the highest was [askedAt]. */
    private var top = -1
    private var asked = -1
    private var askedAt = 0
    /** How many pieces there are, once the wearer let go. */
    private var pieces = 0
    /** All of the voice is here. */
    private var heard = false
    private var control: ByteArray? = null
    private var reply = emptyList<ByteArray>()
    private var next = 0
    private val repairs = ArrayDeque<Int>()
    /** The answer is being worked out. The glasses keep saying they are ready until it comes. */
    private var thinking = false
    /** A cancel for a turn that has already ended here. */
    private var farewell: ByteArray? = null
    /** The glasses take an open reply: pieces go out as the sound is made. */
    private var open = false
    /** The most pieces these glasses take. */
    private var most = Message.SHORT_REPLY
    /** Sound not yet in a piece: less than one piece in an open reply, all of it otherwise. */
    private var sound = ShortArray(0)
    private var samples = 0
    /** The answer has ended, and in an open reply, its total still has to be sent. */
    private var ended = false
    private var total: ByteArray? = null

    companion object {
        private const val CONFIRM_EVERY = 20
        /** A piece that was asked for is asked for again when this many newer ones came and it didn't. */
        private const val ASK_AGAIN = 25

        /** [answer] gives the whole sound at once, later, on the link's thread. No sound cancels the turn. */
        operator fun invoke(answer: (ShortArray, (ShortArray) -> Unit) -> Unit, write: (ByteArray, Boolean) -> Unit, report: (Event) -> Unit) =
            PhoneLink(stream = { voice: ShortArray, reply: Reply -> answer(voice) { reply.add(it); reply.end() } }, write = write, report = report)
    }

    fun connected() {
        reset()
        online = true
    }

    /** The turn is over. Nothing from it is sent again after reconnecting. */
    fun disconnected() = reset()

    fun endTurn() {
        turn = 0
        voice = ShortArray(0)
        got = 0
        later.clear()
        top = -1
        asked = -1
        askedAt = 0
        pieces = 0
        heard = false
        control = null
        reply = emptyList()
        next = 0
        repairs.clear()
        thinking = false
        open = false
        sound = ShortArray(0)
        samples = 0
        ended = false
        total = null
        // Keep `waiting`: the last message still has to be confirmed.
    }

    private fun reset() {
        endTurn()
        online = false
        waiting = false
        recent = 0
        farewell = null
    }

    fun confirmed() {
        waiting = false
        pump()
    }

    fun receive(bytes: ByteArray) {
        if (!online) return
        val m = Message.parse(bytes) ?: return
        // Recover from lost PLAYED or CANCEL. Keep the pending write slot
        // occupied until its callback drains, just like the iPhone link.
        val startsTurn = m.n == 0 && when (m.type) {
            Message.VOICE -> m.k < Message.LONGEST_VOICE && (m.body[2].toInt() and 255) < 89 &&
                (m.body[82].toInt() and 255) < 16
            Message.END -> m.k in 1..Message.LONGEST_VOICE
            else -> false
        }
        if (startsTurn && isNewer(m.turn)) {
            if (turn != 0) {
                endTurn()
                report(Event.CANCELED)
            }
            turn = m.turn
            recent = m.turn
            onTalking()
        }
        if (turn == 0 || m.turn != turn) return
        when (m.type) {
            Message.VOICE -> if (!heard && m.n == 0 && m.k < Message.LONGEST_VOICE) take(m)
            Message.END -> if (m.n == 0 && m.k in 1..Message.LONGEST_VOICE) {
                if (!heard) pieces = m.k
                control = check()
            }
            Message.READY -> when {
                reply.isEmpty() -> {
                    if (!heard || thinking || ended) return
                    thinking = true
                    open = m.body[0].toInt() and 1 == 1
                    most = if (m.body[0].toInt() and 3 == 3) Message.LONGEST_REPLY else Message.SHORT_REPLY
                    stream(voice.copyOf(pieces * Adpcm.SAMPLES), Reply(turn, most))
                    return
                }
                // The glasses ask again when no piece has reached them.
                next == reply.size && repairs.isEmpty() -> repairs.add(0)
            }
            Message.REPLY_MISSING, Message.REPLY_MISSING_ALT -> if (repairs.isEmpty()) {
                if (m.n == 0 && open) {
                    repairs.addAll(m.missingOpen(next))
                    if (m.type == Message.REPLY_MISSING && ended && next == reply.size) total = Message.pack(Message.REPLY_ENDS, turn, 0, reply.size)
                } else if (m.n == reply.size && ended) {
                    repairs.addAll(m.missing.filter { it < next })
                }
            }
            Message.PLAYED, Message.CANCEL -> {
                endTurn()
                report(if (m.type == Message.PLAYED) Event.PLAYED else Event.CANCELED)
            }
        }
        pump()
    }

    private fun take(m: Message) {
        if (m.k < got || m.k in later) return
        // A damaged piece counts as missing.
        later[m.k] = Adpcm.decode(m.body) ?: return
        top = maxOf(top, m.k)
        val from = got
        while (true) {
            val piece = later.remove(got) ?: break
            val at = got * Adpcm.SAMPLES
            if (voice.size < at + piece.size) voice = voice.copyOf(maxOf(at + piece.size, voice.size * 2))
            piece.copyInto(voice, at)
            got++
        }
        if (got > from) onVoice(voice.copyOfRange(from * Adpcm.SAMPLES, got * Adpcm.SAMPLES))
        when {
            pieces > 0 -> if (got > from) control = check()
            // Pieces arrive in order, so a gap is a lost piece. Asking now leaves less to repair at the end.
            got < top && (got != asked || top >= askedAt + ASK_AGAIN) -> {
                asked = got
                askedAt = top
                control = Message.pack(Message.VOICE_MISSING, turn, got)
            }
        }
    }

    /** The wearer let go: asks for the first piece that is missing, or says all of it is here. */
    private fun check(): ByteArray {
        if (!heard && got < pieces) return Message.pack(Message.VOICE_MISSING, turn, got)
        heard = true
        later.clear()
        return Message.pack(Message.ACCEPTED, turn, pieces)
    }

    // A canceled or newer turn never gets an old answer.
    private fun add(more: ShortArray, id: Int) {
        if (!thinking || id != turn || more.isEmpty()) return
        val room = most * Adpcm.SAMPLES - samples
        if (room <= 0) return
        val kept = if (more.size > room) more.copyOf(room) else more
        samples += kept.size
        sound += kept
        if (!open) return
        val whole = sound.size / Adpcm.SAMPLES * Adpcm.SAMPLES
        if (whole == 0) return
        val first = reply.isEmpty()
        reply = reply + Message.openReply(sound.copyOf(whole), id, reply.size)
        sound = sound.copyOfRange(whole, sound.size)
        if (first) report(Event.REPLYING)
        pump()
    }

    private fun end(id: Int) {
        if (!thinking || id != turn) return
        thinking = false
        ended = true
        when {
            samples == 0 -> {
                endTurn()
                farewell = Message.pack(Message.CANCEL, id)
                report(Event.CANCELED)
            }
            open -> {
                val first = reply.isEmpty()
                if (sound.isNotEmpty()) reply = reply + Message.openReply(sound, id, reply.size)
                sound = ShortArray(0)
                total = Message.pack(Message.REPLY_ENDS, id, 0, reply.size)
                if (first) report(Event.REPLYING)
            }
            else -> {
                reply = Message.reply(sound, id)
                sound = ShortArray(0)
                report(Event.REPLYING)
            }
        }
        pump()
    }

    private fun isNewer(id: Int) = id != 0 && (recent == 0 || id - recent > 0)

    private fun pump() {
        if (!online || waiting) return
        farewell?.let {
            farewell = null
            waiting = true
            return write(it, true)
        }
        if (turn == 0) return
        val urgent = control ?: repairs.firstOrNull()?.let { reply[it] }
        val piece = if (urgent == null) reply.getOrNull(next) else null
        val out = urgent ?: piece ?: total ?: return
        when {
            control != null -> control = null
            urgent != null -> repairs.removeFirst()
            piece != null -> next++
            else -> total = null
        }
        waiting = true
        write(out, piece == null || next % CONFIRM_EVERY == 0 || (!open && next == reply.size))
    }
}

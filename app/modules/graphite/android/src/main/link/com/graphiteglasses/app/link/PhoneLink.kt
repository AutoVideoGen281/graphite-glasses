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
    inner class Reply internal constructor(private val id: Int) {
        fun add(samples: ShortArray) = add(samples, id)
        fun end() = end(id)
    }

    enum class Event { REPLYING, PLAYED, CANCELED }

    var online = false
        private set
    /** A message is on its way and Bluetooth isn't ready for the next one yet. */
    var waiting = false
        private set
    /** The current turn, or 0. */
    var turn = 0
        private set

    private var recent = 0
    private val voice = HashMap<Int, ByteArray>()
    private var heard: ShortArray? = null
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
    /** Sound not yet in a piece: less than one piece in an open reply, all of it otherwise. */
    private var sound = ShortArray(0)
    private var samples = 0
    /** The answer has ended, and in an open reply, its total still has to be sent. */
    private var ended = false
    private var total: ByteArray? = null

    companion object {
        private const val CONFIRM_EVERY = 20
        private const val MOST = 1200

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
        voice.clear()
        heard = null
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
            Message.VOICE -> m.k < 800 && (m.body[2].toInt() and 255) < 89 &&
                (m.body[82].toInt() and 255) < 16
            Message.END -> m.k in 1..800
            else -> false
        }
        if (startsTurn && isNewer(m.turn)) {
            if (turn != 0) {
                endTurn()
                report(Event.CANCELED)
            }
            turn = m.turn
            recent = m.turn
        }
        if (turn == 0 || m.turn != turn) return
        when (m.type) {
            Message.VOICE -> if (heard == null && m.k < 800 && m.n == 0) voice[m.k] = m.body
            Message.END -> if (m.n == 0) control = check(m)
            Message.READY -> when {
                reply.isEmpty() -> {
                    val voice = heard ?: return
                    if (thinking || ended) return
                    thinking = true
                    open = m.body[0].toInt() and 1 == 1
                    stream(voice, Reply(turn))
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

    private fun check(m: Message): ByteArray? {
        if (m.k !in 1..800) return null
        if (heard == null) {
            val lost = (0 until m.k).firstOrNull { it !in voice }
            if (lost != null) return Message.pack(Message.VOICE_MISSING, turn, lost)
            val pcm = ShortArray(m.k * Adpcm.SAMPLES)
            for (k in 0 until m.k) {
                val piece = Adpcm.decode(voice.getValue(k))
                if (piece == null) {
                    voice.remove(k)
                    return Message.pack(Message.VOICE_MISSING, turn, k)
                }
                piece.copyInto(pcm, k * Adpcm.SAMPLES)
            }
            heard = pcm
            voice.clear()
        }
        return Message.pack(Message.ACCEPTED, turn, m.k)
    }

    // A canceled or newer turn never gets an old answer.
    private fun add(more: ShortArray, id: Int) {
        if (!thinking || id != turn || more.isEmpty()) return
        val room = MOST * Adpcm.SAMPLES - samples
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

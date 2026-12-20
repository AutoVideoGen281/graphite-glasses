package com.graphiteglasses.app.link

/**
 * The phone's side of the conversation: messages in, messages out. No Bluetooth here, so tests can run it.
 * Call everything on one thread.
 *
 * The rules come from lukas-kit: one message at a time, and an ended turn never comes back.
 * Confirming every reply piece takes about 33 ms each, so only every 20th and the last one are confirmed.
 * The glasses ask again for any piece that gets lost.
 */
class PhoneLink(
    /** Gets the wearer's voice and returns the sound to play. */
    private val answer: (ShortArray) -> ShortArray,
    /** Sends one message. When the flag is false, the glasses don't have to confirm it. */
    private val write: (ByteArray, Boolean) -> Unit,
    private val report: (Event) -> Unit,
) {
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

    private companion object {
        const val CONFIRM_EVERY = 20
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
        // Keep `waiting`: the last message still has to be confirmed.
    }

    private fun reset() {
        endTurn()
        online = false
        waiting = false
        recent = 0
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
                    reply = Message.reply(answer(heard ?: return), turn)
                    report(Event.REPLYING)
                }
                // The glasses ask again when no piece has reached them.
                next == reply.size && repairs.isEmpty() -> repairs.add(0)
            }
            Message.REPLY_MISSING, Message.REPLY_MISSING_ALT ->
                if (m.n == reply.size && repairs.isEmpty()) repairs.addAll(m.missing.filter { it < next })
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

    private fun isNewer(id: Int) = id != 0 && (recent == 0 || id - recent > 0)

    private fun pump() {
        if (!online || waiting || turn == 0) return
        val urgent = control ?: repairs.firstOrNull()?.let { reply[it] }
        val out = urgent ?: reply.getOrNull(next) ?: return
        when {
            control != null -> control = null
            urgent != null -> repairs.removeFirst()
            else -> next++
        }
        waiting = true
        write(out, urgent != null || next % CONFIRM_EVERY == 0 || next == reply.size)
    }
}

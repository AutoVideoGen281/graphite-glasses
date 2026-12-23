package com.graphiteglasses.phone

/**
 * Cuts a long question into parts at the wearer's pauses, so each part becomes text while they are still talking.
 * A question shorter than [SOON] stays whole. The iPhone app has the same in Parts.swift.
 */
internal class Parts {
    /** Samples already given out in parts. */
    var used = 0
        private set
    private var sound = ShortArray(2 * MOST * STEP)
    private var size = 0
    /** How loud each 10 ms is. */
    private val power = ArrayList<Double>()

    /** The parts that are ready, mostly none or one. [more] is the sound that follows what was added before. */
    fun add(more: ShortArray): List<ShortArray> {
        if (size + more.size > sound.size) sound = sound.copyOf(maxOf(size + more.size, sound.size * 2))
        more.copyInto(sound, size)
        size += more.size
        val before = power.size
        while ((power.size + 1) * STEP <= size) {
            var sum = 0.0
            for (i in power.size * STEP until (power.size + 1) * STEP) sum += sound[i].toDouble() * sound[i]
            power += sum
        }
        // Looking for a pause ten times a second is enough.
        if (power.size / 10 == before / 10) return emptyList()
        return generateSequence(::cut).toList()
    }

    private fun cut(): ShortArray? {
        val n = minOf(power.size, MOST)
        if (n < SOON) return null
        // The quietest 0.3 s after the shortest part.
        var window = 0.0
        for (i in LEAST until LEAST + PAUSE) window += power[i]
        var quietest = window
        var at = LEAST
        for (i in LEAST + PAUSE until n) {
            window += power[i] - power[i - PAUSE]
            if (window < quietest) { quietest = window; at = i - PAUSE + 1 }
        }
        var all = 0.0
        for (i in 0 until n) all += power[i]
        // A pause is at least 17 dB below the part as a whole.
        val isPause = quietest / PAUSE < all / n * 0.02
        if (!isPause && n < MOST) return null
        val steps = at + PAUSE / 2
        val part = sound.copyOf(steps * STEP)
        sound.copyInto(sound, 0, part.size, size)
        size -= part.size
        power.subList(0, steps).clear()
        used += part.size
        return part
    }

    private companion object {
        /** 10 ms of sound. The others count these: the shortest part, when to start looking for a pause, when to cut even without one, and how long a pause is. */
        const val STEP = 160
        const val LEAST = 800
        const val SOON = 1200
        const val MOST = 2500
        const val PAUSE = 30
    }
}

import com.graphiteglasses.app.link.PhoneLink
import java.io.File
import java.util.Base64
import java.nio.ByteBuffer
import java.nio.ByteOrder

fun main(args: Array<String>) {
    val buf = ByteBuffer.wrap(File(args.single()).readBytes()).order(ByteOrder.LITTLE_ENDIAN)
    val clip = ShortArray(buf.remaining() / 2) { buf.short }
    var sent = "-"
    var played = 0
    var canceled = 0
    var samples = 0
    val link = PhoneLink(
        answer = { pcm ->
            check(pcm.isNotEmpty())
            for (i in pcm.indices step 160) check(pcm[i].toInt() == (i % 100) * 20 - 1000)
            samples = pcm.size
            clip
        },
        write = { data, confirmed ->
            check(sent == "-")
            sent = (if (confirmed) "+" else "~") + Base64.getEncoder().encodeToString(data)
        },
        report = {
            when (it) {
                PhoneLink.Event.PLAYED -> played++
                PhoneLink.Event.CANCELED -> canceled++
                PhoneLink.Event.REPLYING -> Unit
            }
        })
    for (line in System.`in`.bufferedReader().lineSequence()) {
        sent = "-"
        when (line) {
            "connect" -> link.connected()
            "disconnect" -> link.disconnected()
            "ack" -> { check(link.waiting); link.confirmed() }
            else -> link.receive(Base64.getDecoder().decode(line))
        }
        println("$sent ${link.turn.toUInt()} $played $canceled $samples")
    }
}

package com.koshtrail.kosh_trail.ble

import kotlin.math.roundToLong

/**
 * Zero-allocation binary codec for the kosh-trail mesh advertisement.
 *
 * Budget: a legacy BLE advertisement is 31 bytes. A non-connectable advert carries no Flags
 * AD, and a 128-bit Service Data AD costs 1 (len) + 1 (type 0x21) + 16 (UUID) = 18 bytes,
 * which leaves exactly 13 bytes of payload:
 *
 * ```
 * byte 0      flags  : bit7-6 version(=1) | bit5 guide | bit4 hasFix | bit3 alert
 *                      | bit2-1 hops (0 = origin, max 3) | bit0 ended (the organiser closed
 *                      the event: phones on that roster leave the group)
 * bytes 1-2   groupId: uint16 big-endian
 * byte 3      member : uint8 (1..254)
 * bytes 4-7   lat    : int32 big-endian, degrees * 1e7  (~1.1 cm resolution)
 * bytes 8-11  lon    : int32 big-endian, degrees * 1e7
 * byte 12     age    : relays (hops > 0): uint8 seconds since the origin broadcast it
 *                      (relays add their hold time), saturates at 255.
 *                      own packet (hops 0): the age is always 0, so bit0 = long range: this
 *                      phone is also sending on Bluetooth long range (LE Coded PHY). Older
 *                      app versions read that as "1 s old", which is harmless.
 * ```
 */
object BlePacket {
    const val SIZE = 13
    const val VERSION = 1

    /** Bytes of the advert this packet produces: AD header (2) + UUID (16) + payload. */
    const val AD_BYTES = 2 + 16 + SIZE

    private const val E7 = 1e7
    const val MIN_MEMBER_ID = 1
    const val MAX_MEMBER_ID = 254
    const val MAX_HOPS = 3

    /** Prefix (flags version bits + groupId) and mask used by the hardware ScanFilter. */
    fun filterPrefix(groupId: Int): ByteArray =
        byteArrayOf((VERSION shl 6).toByte(), (groupId ushr 8).toByte(), groupId.toByte())

    val FILTER_MASK: ByteArray = byteArrayOf(0xC0.toByte(), 0xFF.toByte(), 0xFF.toByte())

    fun encode(
        out: ByteArray,
        groupId: Int,
        memberId: Int,
        isGuide: Boolean,
        hasFix: Boolean,
        alert: Boolean,
        hops: Int,
        lat: Double,
        lon: Double,
        ageSec: Int,
        ended: Boolean = false,
        longRange: Boolean = false,
    ) {
        var f = VERSION shl 6
        if (ended) f = f or 0x01
        if (isGuide) f = f or 0x20
        if (hasFix) f = f or 0x10
        if (alert) f = f or 0x08
        f = f or ((hops.coerceIn(0, MAX_HOPS)) shl 1)
        out[0] = f.toByte()
        out[1] = (groupId ushr 8).toByte()
        out[2] = groupId.toByte()
        out[3] = memberId.toByte()
        writeInt(out, 4, toE7(lat, 90.0))
        writeInt(out, 8, toE7(lon, 180.0))
        out[12] = (if (hops <= 0) (if (longRange) 1 else 0) else ageSec.coerceIn(0, 255)).toByte()
    }

    private fun toE7(deg: Double, limit: Double): Int =
        if (deg.isNaN()) 0 else (deg.coerceIn(-limit, limit) * E7).roundToLong().toInt()

    private fun writeInt(b: ByteArray, off: Int, v: Int) {
        b[off] = (v ushr 24).toByte()
        b[off + 1] = (v ushr 16).toByte()
        b[off + 2] = (v ushr 8).toByte()
        b[off + 3] = v.toByte()
    }

    private fun readInt(b: ByteArray, off: Int): Int =
        ((b[off].toInt() and 0xFF) shl 24) or ((b[off + 1].toInt() and 0xFF) shl 16) or
            ((b[off + 2].toInt() and 0xFF) shl 8) or (b[off + 3].toInt() and 0xFF)

    fun isValid(b: ByteArray?): Boolean = b != null && b.size >= SIZE && version(b) == VERSION
    fun version(b: ByteArray): Int = (b[0].toInt() ushr 6) and 0x3
    fun isGuide(b: ByteArray): Boolean = (b[0].toInt() and 0x20) != 0
    fun hasFix(b: ByteArray): Boolean = (b[0].toInt() and 0x10) != 0
    fun alert(b: ByteArray): Boolean = (b[0].toInt() and 0x08) != 0
    fun hops(b: ByteArray): Int = (b[0].toInt() ushr 1) and 0x3
    fun ended(b: ByteArray): Boolean = (b[0].toInt() and 0x01) != 0
    fun groupId(b: ByteArray): Int = ((b[1].toInt() and 0xFF) shl 8) or (b[2].toInt() and 0xFF)
    fun memberId(b: ByteArray): Int = b[3].toInt() and 0xFF
    fun lat(b: ByteArray): Double = readInt(b, 4) / E7
    fun lon(b: ByteArray): Double = readInt(b, 8) / E7
    /** Seconds since the origin sent it; 0 for a phone's own packet (byte 12 is the flag). */
    fun ageSec(b: ByteArray): Int = if (hops(b) == 0) 0 else b[12].toInt() and 0xFF
    /** A phone's own packet saying it also sends on Bluetooth long range. */
    fun longRange(b: ByteArray): Boolean = hops(b) == 0 && (b[12].toInt() and 0x01) != 0
}

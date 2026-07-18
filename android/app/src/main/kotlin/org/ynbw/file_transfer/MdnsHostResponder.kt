package org.ynbw.file_transfer

import android.content.Context
import android.net.ConnectivityManager
import android.net.wifi.WifiManager
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.net.DatagramPacket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.MulticastSocket
import java.net.NetworkInterface
import java.net.SocketException
import java.net.SocketTimeoutException
import java.nio.charset.StandardCharsets
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

class MdnsHostResponder(context: Context) {
    private val applicationContext = context.applicationContext
    private val running = AtomicBoolean(false)
    private var socket: MulticastSocket? = null
    private var worker: Thread? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var hostName = ""
    private var address: Inet4Address? = null

    @Synchronized
    fun start(requestedHostName: String): Map<String, String> {
        stop()

        var stage = "校验局域网名称"
        var lock: WifiManager.MulticastLock? = null

        try {
            val normalizedHostName = normalizeHostName(requestedHostName)
            stage = "查找局域网 IPv4 地址"
            val localAddress = findLanAddress()
            stage = "查找网络接口"
            val networkInterface = NetworkInterface.getByInetAddress(localAddress)
                ?: throw IllegalStateException("无法找到局域网网络接口")
            Log.i(
                TAG,
                "Starting ${normalizedHostName}.local on " +
                    "${networkInterface.name}/${localAddress.hostAddress}",
            )

            stage = "获取 Wi-Fi 组播锁"
            val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE)
                as? WifiManager ?: throw IllegalStateException("设备不支持 Wi-Fi 组播")
            lock = wifiManager.createMulticastLock("file_transfer_mdns").apply {
                setReferenceCounted(false)
                acquire()
            }

            stage = "绑定 UDP 5353 端口"
            val mdnsSocket = MulticastSocket(null).apply {
                reuseAddress = true
                bind(InetSocketAddress(MDNS_PORT))
                this.networkInterface = networkInterface
                timeToLive = 255
                soTimeout = 1000
                stage = "加入 mDNS 组播组"
                joinGroup(InetSocketAddress(MDNS_GROUP, MDNS_PORT), networkInterface)
            }

            hostName = normalizedHostName
            address = localAddress
            multicastLock = lock
            socket = mdnsSocket
            running.set(true)
            worker = Thread(
                { runResponder(mdnsSocket, networkInterface) },
                "file-transfer-mdns",
            ).apply {
                isDaemon = true
                start()
            }
            Log.i(TAG, "mDNS responder started for ${normalizedHostName}.local")
            return mapOf(
                "hostName" to normalizedHostName,
                "address" to localAddress.hostAddress.orEmpty(),
            )
        } catch (error: Exception) {
            running.set(false)
            socket?.close()
            if (lock?.isHeld == true) lock.release()
            clearState()
            val detail = error.message ?: error.javaClass.simpleName
            Log.e(TAG, "mDNS start failed at stage: $stage", error)
            throw IllegalStateException("mDNS 启动失败（$stage）：$detail", error)
        }
    }

    @Synchronized
    fun stop() {
        running.set(false)
        val currentSocket = socket
        currentSocket?.close()
        worker?.interrupt()
        multicastLock?.let { lock ->
            if (lock.isHeld) lock.release()
        }
        clearState()
        Log.i(TAG, "mDNS responder stopped")
    }

    private fun clearState() {
        socket = null
        worker = null
        multicastLock = null
        hostName = ""
        address = null
    }

    private fun runResponder(
        mdnsSocket: MulticastSocket,
        networkInterface: NetworkInterface,
    ) {
        address?.let { localAddress ->
            runCatching {
                sendRecord(mdnsSocket, localAddress, RECORD_TTL_SECONDS)
            }.onFailure { error ->
                Log.w(TAG, "Initial mDNS announcement failed", error)
            }
        }
        val buffer = ByteArray(MAX_PACKET_SIZE)
        while (running.get()) {
            try {
                val packet = DatagramPacket(buffer, buffer.size)
                mdnsSocket.receive(packet)
                val matchingQuery = findMatchingQuery(packet.data, packet.length)
                if (matchingQuery != null) {
                    address?.let { localAddress ->
                        if (matchingQuery.requestsUnicastResponse) {
                            sendRecord(
                                mdnsSocket,
                                localAddress,
                                RECORD_TTL_SECONDS,
                                packet.address,
                                packet.port,
                            )
                        } else {
                            sendRecord(mdnsSocket, localAddress, RECORD_TTL_SECONDS)
                        }
                    }
                }
            } catch (_: SocketTimeoutException) {
                continue
            } catch (_: SocketException) {
                if (running.get()) stop()
                return
            } catch (_: Exception) {
                if (!running.get()) return
            }
        }
        runCatching {
            mdnsSocket.leaveGroup(
                InetSocketAddress(MDNS_GROUP, MDNS_PORT),
                networkInterface,
            )
        }
    }

    private fun findMatchingQuery(data: ByteArray, length: Int): MatchingQuery? {
        if (length < DNS_HEADER_SIZE) return null
        val questionCount = readUnsignedShort(data, 4)
        var offset = DNS_HEADER_SIZE
        repeat(questionCount) {
            val decodedName = readDnsName(data, length, offset) ?: return null
            offset = decodedName.nextOffset
            if (offset + 4 > length) return null
            val type = readUnsignedShort(data, offset)
            val queryClass = readUnsignedShort(data, offset + 2)
            offset += 4
            if (
                decodedName.name.equals("$hostName.local", ignoreCase = true) &&
                (type == DNS_TYPE_A || type == DNS_TYPE_ANY)
            ) {
                return MatchingQuery(
                    requestsUnicastResponse = queryClass and DNS_UNICAST_RESPONSE_BIT != 0,
                )
            }
        }
        return null
    }

    private fun readDnsName(data: ByteArray, length: Int, startOffset: Int): DecodedName? {
        var offset = startOffset
        var nextOffset = -1
        var jumps = 0
        val labels = mutableListOf<String>()
        while (offset < length && jumps <= MAX_DNS_POINTER_JUMPS) {
            val labelLength = data[offset].toInt() and 0xff
            when {
                labelLength == 0 -> {
                    if (nextOffset < 0) nextOffset = offset + 1
                    return DecodedName(labels.joinToString("."), nextOffset)
                }

                labelLength and 0xc0 == 0xc0 -> {
                    if (offset + 1 >= length) return null
                    val pointer = ((labelLength and 0x3f) shl 8) or
                        (data[offset + 1].toInt() and 0xff)
                    if (pointer >= length) return null
                    if (nextOffset < 0) nextOffset = offset + 2
                    offset = pointer
                    jumps += 1
                }

                labelLength > 63 || offset + 1 + labelLength > length -> return null

                else -> {
                    labels += String(
                        data,
                        offset + 1,
                        labelLength,
                        StandardCharsets.UTF_8,
                    )
                    offset += labelLength + 1
                }
            }
        }
        return null
    }

    private fun sendRecord(
        mdnsSocket: MulticastSocket,
        localAddress: Inet4Address,
        ttlSeconds: Int,
        destination: InetAddress = MDNS_GROUP,
        destinationPort: Int = MDNS_PORT,
    ) {
        val response = buildResponse(localAddress, ttlSeconds)
        mdnsSocket.send(
            DatagramPacket(
                response,
                response.size,
                destination,
                destinationPort,
            ),
        )
    }

    private fun buildResponse(localAddress: Inet4Address, ttlSeconds: Int): ByteArray {
        return ByteArrayOutputStream().use { bytes ->
            DataOutputStream(bytes).use { output ->
                output.writeShort(0)
                output.writeShort(DNS_RESPONSE_FLAGS)
                output.writeShort(0)
                output.writeShort(1)
                output.writeShort(0)
                output.writeShort(0)
                writeDnsName(output, "$hostName.local")
                output.writeShort(DNS_TYPE_A)
                output.writeShort(DNS_CLASS_IN_CACHE_FLUSH)
                output.writeInt(ttlSeconds)
                output.writeShort(4)
                output.write(localAddress.address)
            }
            bytes.toByteArray()
        }
    }

    private fun writeDnsName(output: DataOutputStream, name: String) {
        name.split('.').forEach { label ->
            val bytes = label.toByteArray(StandardCharsets.UTF_8)
            output.writeByte(bytes.size)
            output.write(bytes)
        }
        output.writeByte(0)
    }

    private fun findLanAddress(): Inet4Address {
        val candidates = NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback && it.supportsMulticast() }
            .flatMap { networkInterface ->
                networkInterface.inetAddresses.toList()
                    .filterIsInstance<Inet4Address>()
                    .filter { !it.isLoopbackAddress && it.isSiteLocalAddress }
                    .map { networkInterface.name to it }
            }
        candidates.firstOrNull { (name, _) ->
            name.startsWith("wlan") || name.startsWith("wifi") || name.startsWith("eth")
        }?.second?.let { return it }

        val connectivityManager =
            applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        connectivityManager.activeNetwork?.let { network ->
            connectivityManager.getLinkProperties(network)?.linkAddresses
                ?.map { it.address }
                ?.filterIsInstance<Inet4Address>()
                ?.firstOrNull { !it.isLoopbackAddress && it.isSiteLocalAddress }
                ?.let { return it }
        }

        return candidates.firstOrNull()?.second
            ?: throw IllegalStateException("未找到可用的局域网 IPv4 地址")
    }

    private fun normalizeHostName(value: String): String {
        val normalized = value.trim().lowercase(Locale.ROOT).removeSuffix(".local")
        require(HOST_NAME_PATTERN.matches(normalized)) {
            "局域网名称只能包含小写字母、数字和连字符，且不能以连字符开头或结尾"
        }
        return normalized
    }

    private fun readUnsignedShort(data: ByteArray, offset: Int): Int {
        return ((data[offset].toInt() and 0xff) shl 8) or
            (data[offset + 1].toInt() and 0xff)
    }

    private data class DecodedName(val name: String, val nextOffset: Int)
    private data class MatchingQuery(val requestsUnicastResponse: Boolean)

    private companion object {
        const val MDNS_PORT = 5353
        const val DNS_HEADER_SIZE = 12
        const val MAX_PACKET_SIZE = 9000
        const val MAX_DNS_POINTER_JUMPS = 16
        const val DNS_TYPE_A = 1
        const val DNS_TYPE_ANY = 255
        const val DNS_UNICAST_RESPONSE_BIT = 0x8000
        const val DNS_RESPONSE_FLAGS = 0x8400
        const val DNS_CLASS_IN_CACHE_FLUSH = 0x8001
        const val RECORD_TTL_SECONDS = 120
        const val TAG = "file_transfer.mdns"
        val MDNS_GROUP: InetAddress = InetAddress.getByName("224.0.0.251")
        val HOST_NAME_PATTERN = Regex("^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$")
    }
}

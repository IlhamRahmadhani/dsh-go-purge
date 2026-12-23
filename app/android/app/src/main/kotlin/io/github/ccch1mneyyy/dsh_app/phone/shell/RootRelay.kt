package io.github.ccch1mneyyy.dsh_app.phone.shell

import android.content.Context
import android.util.Log
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.io.PrintWriter
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.SecureRandom
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Keeps a root command relay alive for the Linux environment.
 *
 * The agent's shell in the guest (`~/.dsh/root-relay/rsh`) connects to 127.0.0.1:37121 and runs
 * its commands as uid 0. The relay used to be only the `dsr` binary started through `su`, but a
 * child of `su` does not outlive the su command on every manager (and the bring-up was tried
 * once per process), so the channel often stayed down until the App was reopened (2026-12-17).
 *
 * Now the listener is hosted by the App process itself when the port is free: it speaks the
 * same wire protocol as `dsr` (token line, `READY`, one `__END__ <rc>` per command) and runs
 * each command with `su -c`. `dsr` stays as the fallback for when something else owns the port,
 * and the bring-up retries every 30 s so a denied/timed-out grant heals without a restart.
 */
internal object RootRelay {
    private const val TAG = "dsh-root-relay"
    private const val DIR = "/data/local/tmp/dsh-root"
    private const val PORT = 37121
    private const val ASSET = "rootrelay/dsr"
    private const val PREFS = "dsh_root_relay"
    private const val TOKEN = "token"
    private const val RETRY_MS = 30_000L
    private const val COMMAND_TIMEOUT_S = 120L
    private val started = AtomicBoolean(false)

    @Volatile private var server: ServerSocket? = null
    @Volatile private var serverListening = false

    fun ensure(context: Context) {
        if (!started.compareAndSet(false, true)) return
        val app = context.applicationContext
        Thread({
            while (true) {
                runCatching { bringUp(app) }
                    .onFailure { Log.w(TAG, "root relay unavailable: ${it.message}") }
                try {
                    Thread.sleep(RETRY_MS)
                } catch (_: InterruptedException) {
                    return@Thread
                }
            }
        }, "dsh-root-relay").apply { isDaemon = true }.start()
    }

    private fun bringUp(app: Context) {
        val token = token(app)
        if (!serverListening) {
            if (startServer(token)) {
                Log.i(TAG, "root relay listening on 127.0.0.1:$PORT (in-process)")
            } else {
                startDaemon(app, token)
            }
        }
        if (listening() || serverListening) writeGuest(app, token)
    }

    /** Hosts the relay inside the App: one thread accepts, one short-lived thread per caller. */
    private fun startServer(token: String): Boolean {
        val socket = try {
            ServerSocket().apply {
                reuseAddress = true
                bind(InetSocketAddress(InetAddress.getByName("127.0.0.1"), PORT))
            }
        } catch (e: Exception) {
            Log.i(TAG, "127.0.0.1:$PORT is held by another relay (${e.message}); keeping dsr")
            return false
        }
        server = socket
        serverListening = true
        Thread({
            while (!socket.isClosed) {
                val client = try {
                    socket.accept()
                } catch (_: Exception) {
                    break
                }
                Thread({ serve(client, token) }, "dsh-root-relay-conn").apply { isDaemon = true }.start()
            }
        }, "dsh-root-relay-listen").apply { isDaemon = true }.start()
        return true
    }

    private fun serve(socket: Socket, token: String) {
        try {
            socket.use { s ->
                val reader = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.UTF_8))
                val out = PrintWriter(s.getOutputStream().writer(Charsets.UTF_8), false)
                val first = reader.readLine() ?: return
                if (first != token) {
                    out.print("DENIED\n")
                    out.flush()
                    return
                }
                out.print("READY\n")
                out.flush()
                while (true) {
                    val command = reader.readLine() ?: break
                    val rc = runCommand(command, out)
                    out.print("__END__ $rc\n")
                    out.flush()
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "relay connection ended: ${e.message}")
        }
    }

    private fun runCommand(command: String, out: PrintWriter): Int {
        if (command.isBlank()) return 1
        val process = try {
            ProcessBuilder("su", "-c", command).redirectErrorStream(true).start()
        } catch (e: Exception) {
            out.print("root-relay: su failed: ${e.message}\n")
            return 127
        }
        try {
            process.inputStream.bufferedReader(Charsets.UTF_8).use { reader ->
                while (true) {
                    val line = reader.readLine() ?: break
                    out.print(line)
                    out.print('\n')
                    out.flush()
                }
            }
            if (!process.waitFor(COMMAND_TIMEOUT_S, TimeUnit.SECONDS)) {
                runCatching { process.destroyForcibly() }
                out.print("root-relay: timed out after ${COMMAND_TIMEOUT_S}s\n")
                return 124
            }
            return process.exitValue()
        } catch (e: Exception) {
            runCatching { process.destroyForcibly() }
            out.print("root-relay: ${e.message}\n")
            return 125
        }
    }

    /** The original path: ship `dsr` and start it through `su` (fallback when the port is busy). */
    private fun startDaemon(app: Context, token: String) {
        val binary = materialise(app)
        val script = buildString {
            append("mkdir -p ").append(DIR).append("; chmod 700 ").append(DIR).append('\n')
            append("cp '").append(binary.absolutePath).append("' ").append(DIR).append("/dsr\n")
            append("chmod 700 ").append(DIR).append("/dsr\n")
            append("printf '%s\\n' ").append(token).append(" > ").append(DIR).append("/token\n")
            append("chmod 600 ").append(DIR).append("/token\n")
            append("printf '%s\\n' ").append(PORT).append(" > ").append(DIR).append("/port\n")
            append("pgrep -f '").append(DIR).append("/dsr' >/dev/null 2>&1 || ( setsid nohup ")
                .append(DIR).append("/dsr >/dev/null 2>&1 & )\n")
        }
        val process = ProcessBuilder("su", "-c", script).redirectErrorStream(true).start()
        Thread({ runCatching { process.inputStream.use { it.readBytes() } } }, "dsh-root-relay-dsr").apply {
            isDaemon = true
            start()
        }
        if (!process.waitFor(15, TimeUnit.SECONDS)) {
            runCatching { process.destroyForcibly() }
            Log.w(TAG, "su did not answer within 15 s; the relay was not started")
        }
    }

    private fun writeGuest(app: Context, token: String) {
        val guest = File(app.filesDir, "runtime/rootfs/root/.dsh/root-relay")
        if (guest.isDirectory || guest.mkdirs()) {
            runCatching {
                val t = File(guest, TOKEN)
                t.writeText(token + "\n")
                t.setReadable(false, false); t.setReadable(true, true); t.setWritable(false, false); t.setWritable(true, true)
                val p = File(guest, "port")
                p.writeText(PORT.toString() + "\n")
            }
        }
    }

    private fun materialise(context: Context): File {
        val target = File(context.filesDir, "dsr")
        val declared = runCatching {
            context.assets.openFd(ASSET).use { it.declaredLength }
        }.getOrNull()
        if (target.isFile && (declared == null || target.length() == declared)) return target
        context.assets.open(ASSET).use { input ->
            target.outputStream().use { input.copyTo(it) }
        }
        return target
    }

    private fun token(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.getString(TOKEN, null)?.takeIf { it.length >= 16 }?.let { return it }
        val bytes = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val fresh = bytes.joinToString("") { "%02x".format(it) }
        prefs.edit().putString(TOKEN, fresh).apply()
        return fresh
    }

    private fun listening(): Boolean = runCatching {
        Socket().use { it.connect(InetSocketAddress("127.0.0.1", PORT), 300) }
        true
    }.getOrDefault(false)
}

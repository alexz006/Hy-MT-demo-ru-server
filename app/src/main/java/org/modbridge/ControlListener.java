package org.modbridge;

import android.content.Context;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.widget.Toast;

import java.io.InputStream;

/**
 * Binds the translation server's lifetime to a held ADB connection ("the leash").
 *
 * On app start this opens a passive control socket in the abstract namespace
 * ("modbridge-ctl"). It does NOT start the HTTP server by itself.
 *
 * A PC holds a TCP connection to it through:
 *     adb forward tcp:7777 localabstract:modbridge-ctl
 * The holder runs DETACHED from the start_server.bat window (see _leash.ps1), so
 * closing that window does NOT drop the leash. While >=1 leash is alive the HTTP
 * server (port 8080) runs. The leash drops only when the adb link itself dies:
 * the USB cable is disconnected (adbd tears down the forwarded socket -> EOF here) or
 * the forward is removed (stop_server.bat). When the last leash drops, the HTTP
 * server is stopped and nothing keeps serving.
 */
final class ControlListener {

    private static final String TAG  = "ModBridge";
    static  final String NAME = "modbridge-ctl";   // abstract socket name
    private static final int    HTTP_PORT = 8080;

    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private static Context appCtx;
    private static boolean started;
    private static int     liveConnections;

    private ControlListener() {}

    /** Called once from the host App.onCreate. Opens the control socket only. */
    static synchronized void start(Context ctx) {
        if (started) return;
        started = true;
        appCtx = ctx.getApplicationContext();
        Thread t = new Thread(() -> loop(appCtx), "modbridge-ctl");
        t.setDaemon(true);
        t.start();
    }

    private static void toast(String msg) {
        if (appCtx == null) return;
        MAIN.post(() -> Toast.makeText(appCtx, msg, Toast.LENGTH_SHORT).show());
    }

    private static void loop(Context app) {
        while (true) {
            try (LocalServerSocket server = new LocalServerSocket(NAME)) {
                Log.i(TAG, "control socket ready: localabstract:" + NAME);
                while (true) {
                    LocalSocket conn = server.accept();
                    handleConnection(app, conn);
                }
            } catch (Throwable t) {
                Log.e(TAG, "control socket error, retrying in 2s", t);
                try { Thread.sleep(2000); } catch (InterruptedException ignored) { }
            }
        }
    }

    private static void handleConnection(Context app, LocalSocket conn) {
        new Thread(() -> {
            onConnected(app);
            try (LocalSocket c = conn) {
                InputStream in = c.getInputStream();
                byte[] buf = new byte[64];
                // Block until the peer (PC, via adb) goes away (EOF / reset).
                while (in.read(buf) != -1) { /* ignore any payload */ }
            } catch (Throwable ignored) {
            } finally {
                onDisconnected();
            }
        }, "modbridge-leash").start();
    }

    private static synchronized void onConnected(Context app) {
        liveConnections++;
        Log.i(TAG, "leash connected (" + liveConnections + ") -> starting HTTP server");
        HttpServer.ensureRunning(app, HTTP_PORT);
        toast("ADB подключено — сервер перевода запущен (порт " + HTTP_PORT + ")");
    }

    private static synchronized void onDisconnected() {
        if (liveConnections > 0) liveConnections--;
        Log.i(TAG, "leash disconnected (" + liveConnections + " left)");
        if (liveConnections == 0) {
            HttpServer.stop();
            Log.i(TAG, "no leash left -> HTTP server stopped");
            toast("ADB отключено — сервер перевода остановлен");
        }
    }
}

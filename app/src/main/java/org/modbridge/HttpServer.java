package org.modbridge;

import android.content.Context;
import android.util.Log;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;

/**
 * Tiny dependency-free HTTP server exposing the local translation engine.
 *
 *   GET  /translate?text=...&to=English[&sys=...]
 *   POST /translate            (raw body = text to translate; ?to=&sys= as query)
 *   GET  /health
 *
 * Binds 0.0.0.0 so it is reachable from another machine on the network at
 * http://<device-ip>:8080/translate?text=hello&to=Russian
 */
final class HttpServer implements Runnable {

    private static final String TAG = "ModBridge";

    private static HttpServer INSTANCE;

    private final Context context;
    private final int port;
    private volatile boolean running;
    private ServerSocket serverSocket;
    private Thread thread;

    /** Start the server once (idempotent). Safe to call from anywhere, anytime. */
    static synchronized void ensureRunning(Context ctx, int port) {
        if (INSTANCE != null && INSTANCE.running) return;
        INSTANCE = new HttpServer(ctx, port);
        INSTANCE.startServer();
    }

    /** Stop the server (idempotent). */
    static synchronized void stop() {
        if (INSTANCE != null) {
            INSTANCE.stopServer();
            INSTANCE = null;
        }
    }

    HttpServer(Context context, int port) {
        this.context = context.getApplicationContext();
        this.port = port;
    }

    void startServer() {
        if (running) return;
        running = true;
        thread = new Thread(this, "modbridge-http");
        thread.setDaemon(true);
        thread.start();
    }

    void stopServer() {
        running = false;
        try { if (serverSocket != null) serverSocket.close(); } catch (Exception ignored) { }
    }

    @Override
    public void run() {
        try {
            serverSocket = new ServerSocket();
            serverSocket.setReuseAddress(true);   // allow quick rebind across sessions
            serverSocket.bind(new InetSocketAddress(port));
            Log.i(TAG, "HTTP server listening on 0.0.0.0:" + port);
            while (running) {
                Socket s = serverSocket.accept();
                // One request per connection, handled inline. Translation is
                // serialized inside EngineBridge anyway (single engine).
                new Thread(() -> handle(s)).start();
            }
        } catch (Exception e) {
            if (running) Log.e(TAG, "server loop died", e);
        }
    }

    private void handle(Socket socket) {
        try (Socket s = socket) {
            // Read at the byte level: HTTP headers are ASCII, and the body must be
            // read as exactly Content-Length BYTES (not chars) so multi-byte UTF-8
            // text (Cyrillic, CJK) survives intact, then decoded as UTF-8.
            InputStream in = new BufferedInputStream(s.getInputStream());

            String requestLine = readLine(in);
            if (requestLine == null || requestLine.isEmpty()) return;
            String[] parts = requestLine.split(" ");
            String method = parts.length > 0 ? parts[0] : "GET";
            String rawPath = parts.length > 1 ? parts[1] : "/";

            int contentLength = 0;
            String line;
            while ((line = readLine(in)) != null && !line.isEmpty()) {
                int c = line.indexOf(':');
                if (c > 0 && line.substring(0, c).trim().equalsIgnoreCase("Content-Length")) {
                    try { contentLength = Integer.parseInt(line.substring(c + 1).trim()); } catch (Exception ignored) { }
                }
            }

            String path = rawPath;
            String query = "";
            int q = rawPath.indexOf('?');
            if (q >= 0) { path = rawPath.substring(0, q); query = rawPath.substring(q + 1); }
            Map<String, String> params = parseQuery(query);

            if (path.equals("/health")) {
                respond(s.getOutputStream(), 200, "ok");
                return;
            }
            if (!path.equals("/translate")) {
                respond(s.getOutputStream(), 404, "not found");
                return;
            }

            String text = params.get("text");
            if ("POST".equalsIgnoreCase(method) && contentLength > 0) {
                byte[] body = new byte[contentLength];
                int read = 0;
                while (read < contentLength) {
                    int n = in.read(body, read, contentLength - read);
                    if (n < 0) break;
                    read += n;
                }
                text = new String(body, 0, read, StandardCharsets.UTF_8);
            }
            if (text == null || text.isEmpty()) {
                respond(s.getOutputStream(), 400, "missing 'text'");
                return;
            }

            String result = EngineBridge.translate(context, text, params.get("to"), params.get("sys"));
            int code = result.startsWith("ERROR:") ? 500 : 200;
            respond(s.getOutputStream(), code, result);
        } catch (Exception e) {
            Log.e(TAG, "request failed", e);
        }
    }

    /** Reads one CRLF/LF-terminated line of header bytes, decoded as UTF-8. */
    private static String readLine(InputStream in) throws IOException {
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        int b;
        while ((b = in.read()) != -1) {
            if (b == '\n') break;
            if (b != '\r') buf.write(b);
        }
        if (b == -1 && buf.size() == 0) return null;
        return new String(buf.toByteArray(), StandardCharsets.UTF_8);
    }

    private static Map<String, String> parseQuery(String query) {
        Map<String, String> map = new HashMap<>();
        if (query == null || query.isEmpty()) return map;
        for (String pair : query.split("&")) {
            int eq = pair.indexOf('=');
            try {
                if (eq < 0) {
                    map.put(URLDecoder.decode(pair, "UTF-8"), "");
                } else {
                    map.put(URLDecoder.decode(pair.substring(0, eq), "UTF-8"),
                            URLDecoder.decode(pair.substring(eq + 1), "UTF-8"));
                }
            } catch (Exception ignored) { }
        }
        return map;
    }

    private static void respond(OutputStream os, int code, String body) throws Exception {
        byte[] payload = body.getBytes(StandardCharsets.UTF_8);
        String status = code == 200 ? "OK" : code == 404 ? "Not Found"
                : code == 400 ? "Bad Request" : code == 500 ? "Internal Server Error" : "Status";
        String headers = "HTTP/1.1 " + code + " " + status + "\r\n"
                + "Content-Type: text/plain; charset=utf-8\r\n"
                + "Content-Length: " + payload.length + "\r\n"
                + "Access-Control-Allow-Origin: *\r\n"
                + "Connection: close\r\n\r\n";
        os.write(headers.getBytes(StandardCharsets.UTF_8));
        os.write(payload);
        os.flush();
    }
}

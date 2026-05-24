package org.modbridge;

import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.os.IBinder;
import android.util.Log;

/**
 * Entry point invoked from the host App.onCreate via an injected one-liner:
 *     invoke-static {p0}, Lorg/modbridge/ApiService;->start(Landroid/content/Context;)V
 *
 * It only opens the ADB control socket (ControlListener). The HTTP translation
 * server is NOT started here — it comes up only while an ADB session holds the
 * control connection open, and stops when that connection drops (cable disconnected).
 *
 * Still declared as a <service> in the host manifest, but the service body is
 * unused now; the class is kept so the existing manifest entry resolves.
 */
public final class ApiService extends Service {

    private static final String TAG = "ModBridge";

    /** Called from the host App.onCreate. */
    public static void start(Context ctx) {
        try {
            ControlListener.start(ctx);
        } catch (Throwable t) {
            Log.e(TAG, "control listener start failed", t);
        }
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}

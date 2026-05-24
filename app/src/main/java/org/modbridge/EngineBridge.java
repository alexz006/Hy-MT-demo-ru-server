package org.modbridge;

import android.content.Context;
import android.util.Log;

import java.io.File;
import java.lang.reflect.Field;
import java.lang.reflect.Method;

/**
 * Talks to the host app's on-device translation engine via reflection.
 *
 * Why reflection: the helper is compiled as a standalone pure-Java module and
 * then injected (as smali) into com.tencent.hunyuan.angelslim. It must not carry
 * its own copy of Kotlin/coroutines classes (the host's are R8-renamed, e.g.
 * m3.b == Flow), so it cannot use the suspend/Flow public API. Instead it drives
 * the SYNCHRONOUS native methods of InferenceEngineImpl directly:
 *
 *     load(path):int, prepare():int, processSystemPrompt(String):int,
 *     processUserPrompt(String,int):int, generateNextToken():String
 *
 * Engine instance is obtained from the sanctioned factory so the native library
 * is already loaded and initialized:  AiChat.INSTANCE.getInferenceEngine(ctx)
 *
 * NOTE — values to confirm on-device (left as tunables on purpose):
 *   - MODEL_FILES   : which .gguf the app actually downloaded into files/models
 *   - SYSTEM_PROMPT : the exact prompt format the Hy-MT model expects
 *   - the int arg of processUserPrompt(text, ?)  (passed 0 here)
 *   - end-of-generation signal from generateNextToken() (null/empty assumed)
 */
final class EngineBridge {

    private static final String TAG = "ModBridge";

    // Exactly what the app's own code does (smali n2/n0): no system prompt, the
    // source text is wrapped in this user-prompt template, and sendUserPrompt is
    // called with n=0x400 (1024) — the token budget for generation.
    private static final String PROMPT_TEMPLATE = "Please translate to %s:\n\n%s";
    private static final int    N_PREDICT  = 0x400;   // 1024
    private static final int    MAX_TOKENS = N_PREDICT + 64;

    // Preference order; first one that exists in files/models wins.
    private static final String[] MODEL_FILES = {
            "HY1.8B-MT-2bit.gguf",
            "HY1.8B-MT-1.25bit.gguf"
    };

    private static Object  engine;        // com.arm.aichat.internal.InferenceEngineImpl
    private static boolean modelLoaded;

    private EngineBridge() {}

    /**
     * Thread-safe single-shot translate. Returns the translation or "ERROR: ...".
     * {@code promptOverride} (HTTP ?sys=) lets a caller supply a full custom prompt
     * instead of the default "Please translate to {target}: ..." template.
     */
    static synchronized String translate(Context ctx, String text, String target, String promptOverride) {
        try {
            ensureEngine(ctx);

            if (!modelLoaded) {
                File model = resolveModel(ctx);
                if (model == null) {
                    return "ERROR: model not found in " + new File(ctx.getFilesDir(), "models")
                            + " — open the app once and let it download the model.";
                }
                Log.i(TAG, "loading model: " + model);
                callInt("load", new Class<?>[]{String.class}, model.getAbsolutePath());
                callInt("prepare", new Class<?>[]{});
                modelLoaded = true;
            }

            // No system prompt — the app doesn't use one. Wrap the text exactly
            // like the app does and let the model generate.
            String to = (target == null || target.isEmpty()) ? "English" : target;
            String prompt = (promptOverride != null && !promptOverride.isEmpty())
                    ? promptOverride
                    : String.format(PROMPT_TEMPLATE, to, text);

            callInt("processUserPrompt", new Class<?>[]{String.class, int.class}, prompt, N_PREDICT);

            StringBuilder out = new StringBuilder();
            for (int i = 0; i < MAX_TOKENS; i++) {
                String tok = (String) call("generateNextToken", new Class<?>[]{});
                if (tok == null || tok.isEmpty()) break;
                out.append(tok);
            }
            return out.toString();
        } catch (Throwable t) {
            Log.e(TAG, "translate failed", t);
            return "ERROR: " + t;
        }
    }

    private static void ensureEngine(Context ctx) throws Exception {
        if (engine != null) return;
        Class<?> aiChat = Class.forName("com.arm.aichat.AiChat");
        Field instance = aiChat.getField("INSTANCE");          // Kotlin object singleton
        Object aiChatInst = instance.get(null);
        Method getEngine = aiChat.getMethod("getInferenceEngine", Context.class);
        engine = getEngine.invoke(aiChatInst, ctx.getApplicationContext());
        Log.i(TAG, "engine = " + (engine == null ? "null" : engine.getClass().getName()));
    }

    private static File resolveModel(Context ctx) {
        File dir = new File(ctx.getFilesDir(), "models");
        for (String name : MODEL_FILES) {
            File f = new File(dir, name);
            if (f.isFile()) return f;
        }
        return null;
    }

    // ---- reflection helpers (walk hierarchy, allow private/native) ----------

    private static Object call(String name, Class<?>[] sig, Object... args) throws Exception {
        Method m = find(engine.getClass(), name, sig);
        m.setAccessible(true);
        return m.invoke(engine, args);
    }

    private static int callInt(String name, Class<?>[] sig, Object... args) throws Exception {
        Object r = call(name, sig, args);
        return (r instanceof Integer) ? (Integer) r : 0;
    }

    private static Method find(Class<?> c, String name, Class<?>[] sig) throws NoSuchMethodException {
        for (Class<?> k = c; k != null; k = k.getSuperclass()) {
            try { return k.getDeclaredMethod(name, sig); } catch (NoSuchMethodException ignored) { }
        }
        throw new NoSuchMethodException(name + " not found on " + c.getName());
    }
}

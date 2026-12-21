// Speech to text on the phone with whisper.cpp. English only for now.
#include <jni.h>
#include <string>
#include <thread>
#include "whisper.h"

extern "C" JNIEXPORT jlong JNICALL
Java_com_graphiteglasses_phone_Whisper_load(JNIEnv *env, jclass, jstring path) {
    const char *p = env->GetStringUTFChars(path, nullptr);
    whisper_context_params params = whisper_context_default_params();
    params.use_gpu = false;
    whisper_context *ctx = whisper_init_from_file_with_params(p, params);
    env->ReleaseStringUTFChars(path, p);
    return reinterpret_cast<jlong>(ctx);
}

extern "C" JNIEXPORT void JNICALL
Java_com_graphiteglasses_phone_Whisper_free(JNIEnv *, jclass, jlong ctx) {
    if (ctx) whisper_free(reinterpret_cast<whisper_context *>(ctx));
}

/** 16 kHz mono samples from -1 to 1. Null if it failed. */
extern "C" JNIEXPORT jstring JNICALL
Java_com_graphiteglasses_phone_Whisper_transcribe(JNIEnv *env, jclass, jlong handle, jfloatArray samples, jint threads, jfloat margin, jboolean fallback) {
    auto *ctx = reinterpret_cast<whisper_context *>(handle);
    if (!ctx) return nullptr;
    whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.language = "en";
    params.translate = false;
    params.no_timestamps = true;
    params.single_segment = false;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_special = false;
    params.print_timestamps = false;
    params.suppress_blank = true;
    params.n_threads = threads;
    jsize n = env->GetArrayLength(samples);
    // Whisper looks at 30 s windows (1500 steps). A short question needs only its own length plus a margin,
    // which makes it several times faster.
    // A margin below 0 keeps the full window.
    int ctx_steps = (int) ((n / 16000.0 + margin) * 50.0);
    params.audio_ctx = margin >= 0 && ctx_steps < 1500 ? ((ctx_steps + 63) / 64) * 64 : 0;
    params.no_context = true;
    params.single_segment = true;
    // Limits the words to about what fits in the time spoken, so a loop can't run on.
    params.max_tokens = (int) (n / 16000.0 * 6 + 8);
    if (!fallback) params.temperature_inc = 0.0f;
    jfloat *data = env->GetFloatArrayElements(samples, nullptr);
    int failed = whisper_full(ctx, params, data, n);
    env->ReleaseFloatArrayElements(samples, data, JNI_ABORT);
    if (failed) return nullptr;
    std::string text;
    for (int i = 0; i < whisper_full_n_segments(ctx); i++) text += whisper_full_get_segment_text(ctx, i);
    return env->NewStringUTF(text.c_str());
}

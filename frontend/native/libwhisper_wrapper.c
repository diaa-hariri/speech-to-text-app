// Stable C ABI wrapper around whisper.cpp.
//
// Why a wrapper: whisper.cpp's `whisper_full_params` struct passed by value is
// painful via dart:ffi. This wrapper hides it behind plain pointers + ints
// and exposes only what the Flutter side needs.
//
// Build: link against whisper.cpp's static library. See native/README.md
// for per-platform CMake/Xcode steps.
//
// Thread safety: each `WhisperHandle` owns one whisper context, which is
// not thread-safe internally. The Dart side serializes calls per handle
// by running them on a dedicated isolate.

#include "whisper.h"
#include <stdlib.h>
#include <string.h>

typedef struct {
    struct whisper_context* ctx;
} WhisperHandle;

// Initialize a context from a ggml model file. Returns NULL on failure.
WhisperHandle* wisp_init(const char* model_path) {
    WhisperHandle* h = (WhisperHandle*)malloc(sizeof(WhisperHandle));
    if (!h) return NULL;

    struct whisper_context_params cparams = whisper_context_default_params();
    // GPU off by default — phone GPUs are inconsistent across vendors and
    // CPU on `base.en` is fast enough for ≤30s clips.
    cparams.use_gpu = false;

    h->ctx = whisper_init_from_file_with_params(model_path, cparams);
    if (!h->ctx) {
        free(h);
        return NULL;
    }
    return h;
}

// Run inference on a 16kHz mono float32 buffer. Writes UTF-8 text into
// `output` (NUL-terminated) up to `output_size - 1` bytes. Returns:
//   0  on success
//   <0 on whisper.cpp error (rc passed through)
//   1  if the output buffer was too small (text truncated)
int wisp_transcribe(
    WhisperHandle* h,
    const float* samples,
    int n_samples,
    const char* language,   // ISO-639-1 like "en"; NULL = auto-detect
    int n_threads,
    char* output,
    int output_size
) {
    if (!h || !h->ctx || !samples || !output || output_size <= 0) return -1;

    struct whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.print_progress   = false;
    params.print_realtime   = false;
    params.print_timestamps = false;
    params.print_special    = false;
    params.translate        = false;        // transcribe only
    params.single_segment   = false;
    params.suppress_blank   = true;
    params.suppress_nst     = true;
    params.no_context       = true;         // each call is independent
    params.language         = language;     // NULL → auto
    params.n_threads        = n_threads > 0 ? n_threads : 4;

    int rc = whisper_full(h->ctx, params, samples, n_samples);
    if (rc != 0) return rc;

    int n_seg = whisper_full_n_segments(h->ctx);
    int written = 0;
    output[0] = '\0';
    int truncated = 0;
    for (int i = 0; i < n_seg; i++) {
        const char* seg = whisper_full_get_segment_text(h->ctx, i);
        if (!seg) continue;
        int len = (int)strlen(seg);
        // Reserve 1 byte for NUL terminator.
        if (written + len >= output_size - 1) {
            int can_copy = output_size - 1 - written;
            if (can_copy > 0) {
                memcpy(output + written, seg, can_copy);
                written += can_copy;
            }
            truncated = 1;
            break;
        }
        memcpy(output + written, seg, len);
        written += len;
    }
    output[written] = '\0';
    return truncated;
}

void wisp_free(WhisperHandle* h) {
    if (!h) return;
    if (h->ctx) whisper_free(h->ctx);
    free(h);
}

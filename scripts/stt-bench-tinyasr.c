// The tinyasr engine of scripts/stt-bench.py: prints the transcript of 16 kHz
// mono float32 audio read from stdin, one word per line.
//   tinyasr-cli <models-dir> <language|auto> <candidates> [beam]
// With auto, tinyasr's own detector (tinylid) picks one of the candidates;
// tinyasr takes one language per recognition. stderr: the language used and
// the seconds spent loading and decoding. Built by scripts/stt-bench-setup.sh
// against github.com/dkaraush/tinyasr; knows the models that script unpacks.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include "tinyasr.h"
#include "tinylid.h"

static double now(void) { struct timeval t; gettimeofday(&t, NULL); return t.tv_sec + t.tv_usec / 1e6; }

static unsigned char *slurp(const char *path, size_t *len) {
    FILE *f = fopen(path, "rb"); if (!f) return NULL;
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    unsigned char *b = malloc(n); *len = fread(b, 1, n, f); fclose(f); return b;
}

static const char *model_for(const char *lang) {
    static const char *map[][2] = {
        {"en", "en-es-it-pt"}, {"es", "en-es-it-pt"}, {"it", "en-es-it-pt"}, {"pt", "en-es-it-pt"},
        {"ar", "ar"}, {"sv", "nl-sv-no-da-is-af"}, {"nl", "nl-sv-no-da-is-af"}, {"no", "nl-sv-no-da-is-af"},
        {"da", "nl-sv-no-da-is-af"}, {"is", "nl-sv-no-da-is-af"}, {"af", "nl-sv-no-da-is-af"}};
    for (size_t i = 0; i < sizeof map / sizeof map[0]; i++) if (!strcmp(map[i][0], lang)) return map[i][1];
    return NULL;
}

static void put_utf8(unsigned cp) {
    if (cp < 0x80) putchar(cp);
    else if (cp < 0x800) { putchar(0xC0 | cp >> 6); putchar(0x80 | (cp & 63)); }
    else if (cp < 0x10000) { putchar(0xE0 | cp >> 12); putchar(0x80 | ((cp >> 6) & 63)); putchar(0x80 | (cp & 63)); }
    else { putchar(0xF0 | cp >> 18); putchar(0x80 | ((cp >> 12) & 63)); putchar(0x80 | ((cp >> 6) & 63)); putchar(0x80 | (cp & 63)); }
}

// Every "text":"…" value of a JSON array, one per line.
static void print_texts(const char *json) {
    const char *p = json;
    while ((p = strstr(p, "\"text\":\"")) != NULL) {
        p += 8;
        for (; *p && *p != '"'; p++) {
            if (*p != '\\') { putchar(*p); continue; }
            p++;
            if (*p == 'n' || *p == 't' || *p == 'r') putchar(' ');
            else if (*p == 'u') {
                unsigned cp = strtoul((char[]){p[1], p[2], p[3], p[4], 0}, NULL, 16); p += 4;
                if (cp >= 0xD800 && cp < 0xDC00 && p[1] == '\\' && p[2] == 'u') {
                    unsigned lo = strtoul((char[]){p[3], p[4], p[5], p[6], 0}, NULL, 16); p += 6;
                    cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                }
                put_utf8(cp);
            } else putchar(*p);
        }
        putchar('\n');
    }
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: tinyasr-cli <models-dir> <language|auto> <candidates> [beam]\n"); return 64; }
    const char *dir = argv[1]; char lang[32]; snprintf(lang, sizeof lang, "%s", argv[2]);
    uint32_t beam = argc > 4 ? atoi(argv[4]) : 0;

    size_t cap = 1 << 22, n = 0; float *pcm = malloc(cap * sizeof(float)); size_t got;
    while ((got = fread(pcm + n, sizeof(float), cap - n, stdin)) > 0) { n += got; if (n == cap) { cap *= 2; pcm = realloc(pcm, cap * sizeof(float)); } }
    if (n == 0) { fprintf(stderr, "no audio\n"); return 65; }

    int cores = 4; size_t sz = sizeof cores; sysctlbyname("hw.perflevel0.physicalcpu", &cores, &sz, NULL, 0);
    char path[2048], vad[2048], err[512] = "";
    snprintf(vad, sizeof vad, "%s/silero_vad.onnx", dir);
    double t0 = now();
    if (!strcmp(lang, "auto")) {
        size_t len, vlen; snprintf(path, sizeof path, "%s/tinylid.bin", dir);
        unsigned char *b = slurp(path, &len), *v = slurp(vad, &vlen);
        TinylidModel *lid = b ? tinylid_load(b, len) : NULL;
        if (!lid) { fprintf(stderr, "tinylid: cannot load\n"); return 69; }
        if (v) tinylid_set_vad(lid, v, vlen);
        tinylid_set_threads(lid, cores);
        float p = 0;
        if (tinylid_detect(lid, pcm, n, argv[3], lang, sizeof lang, &p) != 1) {
            snprintf(lang, sizeof lang, "%.*s", (int)strcspn(argv[3], ","), argv[3]);
            fprintf(stderr, "language: no speech found, using %s\n", lang);
        } else fprintf(stderr, "language: %s (p %.2f)\n", lang, p);
        tinylid_free(lid);
    }
    const char *model = model_for(lang);
    if (!model) { fprintf(stderr, "no model here for %s\n", lang); return 69; }
    snprintf(path, sizeof path, "%s/%s.tzf", dir, model);
    tinyasr_models *m = tinyasr_load_file(path, vad, err, sizeof err);
    if (!m) { fprintf(stderr, "load: %s\n", err); return 69; }
    tinyasr_set_threads(m, cores);
    tinyasr_file *f = tinyasr_file_new(m, lang, beam, err, sizeof err);
    if (!f) { fprintf(stderr, "file: %s\n", err); return 70; }
    double t1 = now();
    const size_t step = 16000 * 10; const char *json;
    for (size_t at = 0; at < n; at += step) {
        tinyasr_file_push(f, pcm + at, n - at < step ? n - at : step);
        while ((json = tinyasr_file_next(f)) != NULL) print_texts(json);
    }
    tinyasr_file_finish(f);
    while ((json = tinyasr_file_next(f)) != NULL) print_texts(json);
    double t2 = now();
    fprintf(stderr, "audio %.1f s, load %.2f s, decode %.2f s (%.0fx realtime), threads %d, model %s, lang %s\n",
            n / 16000.0, t1 - t0, t2 - t1, n / 16000.0 / (t2 - t1), cores, model, lang);
    tinyasr_file_free(f); tinyasr_free(m);
    return 0;
}

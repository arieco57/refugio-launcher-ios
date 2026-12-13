#include "diag.h"
// The Unity games compile their Metal shaders from text while they load, on a thread the main one waits for: a game
// that looks frozen may only be slow there. Each compile goes to the log with its time, and the source of the one in
// hand stays in a file, so if the app is closed in the middle the culprit is known.
#include <objc/message.h>
#include <objc/runtime.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

extern void* MTLCreateSystemDefaultDevice(void);

typedef id (*NewLibrary)(id, SEL, id, id, id*);
static NewLibrary s_original;
static char s_current[1024];
static atomic_int s_count;
static _Atomic long long s_total_us;

static long long now_us(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000000LL + t.tv_nsec / 1000;
}

static id compile(id device, SEL selector, id source, id options, id* error)
{
    const char* text = source ? ((const char* (*)(id, SEL))objc_msgSend)(source, sel_registerName("UTF8String")) : NULL;
    size_t length = text ? strlen(text) : 0;
    int number = atomic_fetch_add(&s_count, 1) + 1;
    FILE* f = text ? fopen(s_current, "w") : NULL;
    if (f) { fwrite(text, 1, length, f); fclose(f); }
    fprintf(stderr, "[shader] %d: %zu bytes...\n", number, length);
    long long start = now_us();
    id library = s_original(device, selector, source, options, error);
    long long us = now_us() - start;
    long long total = atomic_fetch_add(&s_total_us, us) + us;
    fprintf(stderr, "[shader] %d: %lld ms (total %lld s)%s\n", number, us / 1000, total / 1000000, library ? "" : " ERROR");
    return library;
}

void shader_log_start(const char* current_source_path)
{
    if (s_original) return;
    void* device = MTLCreateSystemDefaultDevice();
    if (!device) return;
    SEL selector = sel_registerName("newLibraryWithSource:options:error:");
    Method method = class_getInstanceMethod(object_getClass((id)device), selector);
    if (!method) return;
    snprintf(s_current, sizeof(s_current), "%s", current_source_path);
    s_original = (NewLibrary)method_getImplementation(method);
    method_setImplementation(method, (IMP)compile);
}

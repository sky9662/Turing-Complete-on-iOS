// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
// Synthetic, silent OpenAL lifecycle probe. No game bytes or API interposition.
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#include <dlfcn.h>
#include <unistd.h>
#include <stdatomic.h>
#include <stdbool.h>

typedef unsigned int ALName;
typedef int ALInt;
typedef char ALBool;
typedef void ALDevice;
typedef void ALContext;
static atomic_bool probeRunning;
static void *alLibrary;
#define FN(result, name, args) static result (*p_##name) args
FN(ALDevice *, alcOpenDevice, (const char *));
FN(ALContext *, alcCreateContext, (ALDevice *, const ALInt *));
FN(ALContext *, alcGetCurrentContext, (void));
FN(ALBool, alcMakeContextCurrent, (ALContext *));
FN(void, alcDestroyContext, (ALContext *));
FN(ALBool, alcCloseDevice, (ALDevice *));
FN(void, alGenSources, (ALInt, ALName *));
FN(void, alDeleteSources, (ALInt, const ALName *));
FN(void, alGenBuffers, (ALInt, ALName *));
FN(void, alDeleteBuffers, (ALInt, const ALName *));
FN(void, alBufferData, (ALName, ALInt, const void *, ALInt, ALInt));
FN(void, alSourceQueueBuffers, (ALName, ALInt, const ALName *));
FN(void, alSourceUnqueueBuffers, (ALName, ALInt, ALName *));
FN(void, alSourcePlay, (ALName));
FN(void, alSourceStop, (ALName));
FN(void, alSourcei, (ALName, ALInt, ALInt));
FN(void, alGetSourcei, (ALName, ALInt, ALInt *));
FN(ALInt, alGetError, (void));
#undef FN

static BOOL loadAPI(void) {
    alLibrary = dlopen("/System/Library/Frameworks/OpenAL.framework/OpenAL", RTLD_NOW | RTLD_LOCAL);
    if (!alLibrary) return NO;
#define LOAD(name) p_##name = dlsym(alLibrary, #name); if (!p_##name) return NO
    LOAD(alcOpenDevice); LOAD(alcCreateContext); LOAD(alcGetCurrentContext);
    LOAD(alcMakeContextCurrent); LOAD(alcDestroyContext); LOAD(alcCloseDevice);
    LOAD(alGenSources); LOAD(alDeleteSources); LOAD(alGenBuffers); LOAD(alDeleteBuffers);
    LOAD(alBufferData); LOAD(alSourceQueueBuffers); LOAD(alSourceUnqueueBuffers);
    LOAD(alSourcePlay); LOAD(alSourceStop); LOAD(alSourcei); LOAD(alGetSourcei); LOAD(alGetError);
#undef LOAD
    return YES;
}
static void saveProbe(NSMutableDictionary *report, NSString *phase) {
    report[@"phase"] = phase;
    NSString *home = NSProcessInfo.processInfo.environment[@"HOME"] ?: NSHomeDirectory();
    NSData *data = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:NULL];
    [data writeToFile:[home stringByAppendingPathComponent:@"Documents/TCI-audio-probe.json"] options:NSDataWritingAtomic error:NULL];
}
static void runProbe(void) {
    NSMutableDictionary *report = [@{@"schema":@1, @"run_id":[NSUUID UUID].UUIDString, @"synthetic_silent_pcm":@YES, @"completed":@NO,
        @"changes_game_audio_api":@NO} mutableCopy];
    saveProbe(report, @"load-api");
    if (!loadAPI()) { saveProbe(report, @"unavailable"); atomic_store(&probeRunning, false); return; }
    ALContext *previous = p_alcGetCurrentContext();
    ALDevice *device = p_alcOpenDevice(NULL);
    if (!device) { saveProbe(report, @"open-device-failed"); atomic_store(&probeRunning, false); return; }
    ALContext *context = p_alcCreateContext(device, NULL);
    if (!context || !p_alcMakeContextCurrent(context)) {
        saveProbe(report, @"make-context-failed");
        p_alcMakeContextCurrent(previous);
        if (context) p_alcDestroyContext(context);
        p_alcCloseDevice(device); atomic_store(&probeRunning, false); return;
    }
    NSMutableArray *cases = [NSMutableArray new]; report[@"cases"] = cases;
    NSData *silence = [NSData dataWithBytes:(short[2]){0,0} length:4];
    NSData *pcm = [NSMutableData dataWithLength:100096];
    for (int mode = 0; mode < 3; mode++) {
        ALName source = 0, buffer = 0;
        NSMutableDictionary *test = [@{@"mode":@(mode)} mutableCopy]; [cases addObject:test];
        p_alGenSources(1, &source); p_alGenBuffers(1, &buffer);
        test[@"allocation_error"] = @(p_alGetError());
        if (!source || !buffer) { saveProbe(report, @"allocation-failed"); break; }
        BOOL mono = mode != 1;
        p_alBufferData(buffer, mono ? 0x1101 : 0x1103, mono ? silence.bytes : pcm.bytes,
                       mono ? (int)silence.length : (int)pcm.length, mono ? 22050 : 48000);
        test[@"initial_fill_error"] = @(p_alGetError());
        if (mode > 0) {
            p_alSourceQueueBuffers(source, 1, &buffer); test[@"queue_error"] = @(p_alGetError());
            p_alSourcePlay(source); test[@"play_error"] = @(p_alGetError()); usleep(20000);
            p_alSourceStop(source); test[@"stop_error"] = @(p_alGetError());
            ALInt queued = -1, processed = -1;
            p_alGetSourcei(source, 0x1015, &queued); p_alGetSourcei(source, 0x1016, &processed);
            test[@"queued_before"] = @(queued); test[@"processed_before"] = @(processed);
            ALName returned = 0; p_alSourceUnqueueBuffers(source, 1, &returned);
            test[@"unqueue_error"] = @(p_alGetError()); test[@"returned_expected_buffer"] = @(returned == buffer);
            p_alGetSourcei(source, 0x1015, &queued); test[@"queued_after"] = @(queued);
        }
        saveProbe(report, @"refill");
        p_alBufferData(buffer, 0x1103, pcm.bytes, (int)pcm.length, 48000);
        ALInt refill = p_alGetError(); test[@"refill_error"] = @(refill);
        // A legal, explicit detach on a stopped/initial source. Observe whether
        // it changes a failure; never suppress the original error or fake success.
        p_alSourcei(source, 0x1009, 0); test[@"detach_error"] = @(p_alGetError());
        p_alBufferData(buffer, 0x1103, pcm.bytes, (int)pcm.length, 48000);
        test[@"refill_after_detach_error"] = @(p_alGetError());
        saveProbe(report, @"delete-test-resources");
        p_alDeleteSources(1, &source); p_alDeleteBuffers(1, &buffer);
        test[@"delete_error"] = @(p_alGetError());
    }
    // Restore the game's original context before potentially blocking teardown.
    report[@"original_context_restored"] = @(p_alcMakeContextCurrent(previous) != 0);
    // The context-sensitive test runs synchronously on the game/UI thread, so
    // no game audio call can interleave with our temporary current context.
    // Only teardown moves to a worker after restoring the original context.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            saveProbe(report, @"destroy-test-context"); p_alcDestroyContext(context);
            saveProbe(report, @"close-test-device"); report[@"device_closed"] = @(p_alcCloseDevice(device) != 0);
            report[@"completed"] = @YES; saveProbe(report, @"complete");
            atomic_store(&probeRunning, false);
        }
    });
}
int TCAudioProbeStart(void) {
    if (!NSThread.isMainThread || ![NSProcessInfo.processInfo.environment[@"TCI_AUDIO_PROBE"] isEqualToString:@"1"] ||
        atomic_exchange(&probeRunning, true)) return 0;
    @autoreleasepool { runProbe(); }
    return 1;
}

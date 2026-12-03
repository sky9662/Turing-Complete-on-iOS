// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
// Synthetic, silent OpenAL lifecycle probe. No game bytes or API interposition.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <unistd.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <string.h>
#include <mach/mach.h>
#include <os/proc.h>
#include <TargetConditionals.h>

typedef unsigned int ALName;
typedef int ALInt;
typedef void ALContext;
static atomic_bool probeRunning;
static void *alLibrary;
#define FN(result, name, args) static result (*p_##name) args
FN(ALContext *, alcGetCurrentContext, (void));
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
    LOAD(alcGetCurrentContext);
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
static void runProbe(int selected) {
    NSMutableDictionary *report = [@{@"schema":@1, @"fixture_revision":@4, @"selected_case":@(selected), @"run_id":[NSUUID UUID].UUIDString, @"synthetic_silent_pcm":@YES, @"completed":@NO,
        @"changes_game_audio_api":@NO} mutableCopy];
    saveProbe(report, @"load-api");
    if (!loadAPI()) { saveProbe(report, @"unavailable"); atomic_store(&probeRunning, false); return; }
    ALContext *previous = p_alcGetCurrentContext();
    report[@"uses_existing_context"] = @YES;
    report[@"changes_current_context"] = @NO;
    if (!previous) { saveProbe(report, @"no-current-context"); atomic_store(&probeRunning, false); return; }
    ALInt priorError = p_alGetError(); report[@"preexisting_error"] = @(priorError);
    if (priorError) { saveProbe(report, @"preexisting-error"); atomic_store(&probeRunning, false); return; }
    NSMutableArray *cases = [NSMutableArray new]; report[@"cases"] = cases;
    NSData *silence = [NSData dataWithBytes:(short[2]){0,0} length:4];
    NSData *pcm = [NSMutableData dataWithLength:100096];
    // Observe a 1 Hz source past its nominal duration before warming any fixture
    // source at an ordinary sample rate. A single case can be isolated after
    // a normal relaunch if a native API blocks.
    const int order[] = {10, 11, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12};
    for (unsigned index = 0; index < sizeof(order) / sizeof(order[0]); index++) {
        const int mode = order[index];
        if (selected >= 0 && mode != selected) continue;
        ALName source = 0, buffer = 0;
        NSMutableDictionary *test = [@{@"mode":@(mode)} mutableCopy]; [cases addObject:test];
        p_alGenSources(1, &source); p_alGenBuffers(1, &buffer);
        test[@"allocation_error"] = @(p_alGetError());
        if (!source || !buffer) { saveProbe(report, @"allocation-failed"); break; }
        BOOL mono = mode == 0 || mode == 2 || mode == 3;
        test[@"empty_before_queue"] = @(mode == 5 || mode == 6);
        test[@"single_sample_at_one_hz"] = @(mode == 7 || mode == 8 || mode == 10);
        test[@"one_second_at_48000hz"] = @(mode == 9 || mode == 11);
        if (mode < 5 || mode >= 7) {
            saveProbe(report, [NSString stringWithFormat:@"mode-%d-initial-fill", mode]);
            if (mode >= 7 && mode <= 11) {
                // Independently generated unsigned 8-bit silence. Compare a
                // one-second, 1 Hz placeholder to the same silence at 48 kHz.
                const BOOL normalRate = mode == 9 || mode == 11;
                NSMutableData *placeholder = [NSMutableData dataWithLength:normalRate ? 48000 : 1];
                memset(placeholder.mutableBytes, 128, placeholder.length);
                p_alBufferData(buffer, 0x1100, placeholder.bytes, (int)placeholder.length, normalRate ? 48000 : 1);
            } else {
                p_alBufferData(buffer, mono ? 0x1101 : 0x1103, mono ? silence.bytes : pcm.bytes,
                               mono ? (int)silence.length : (int)pcm.length, mono ? 22050 : 48000);
            }
            test[@"initial_fill_error"] = @(p_alGetError());
        }
        if (mode > 0) {
            saveProbe(report, [NSString stringWithFormat:@"mode-%d-queue", mode]);
            p_alSourceQueueBuffers(source, 1, &buffer); test[@"queue_error"] = @(p_alGetError());
            // The game's first effect may reuse an initial queue that has never
            // played. Cover that separately from an already-rendering source.
            test[@"play_skipped"] = @(mode == 3 || mode == 4 || mode == 6 || mode == 8);
            if (mode < 3 || mode == 5 || mode == 7 || mode == 9 || mode >= 10) {
                saveProbe(report, [NSString stringWithFormat:@"mode-%d-play", mode]);
                p_alSourcePlay(source); test[@"play_error"] = @(p_alGetError());
                unsigned waitMicros = mode == 10 || mode == 11 ? 1250000 : mode == 12 ? 600000 : 20000;
                test[@"wait_microseconds"] = @(waitMicros);
                for (unsigned remaining = waitMicros; remaining > 0;) {
                    const unsigned part = remaining > 500000 ? 500000 : remaining;
                    usleep(part); remaining -= part;
                }
            }
            ALInt beforeStop = -1;
            p_alGetSourcei(source, 0x1010, &beforeStop); test[@"state_before_stop"] = @(beforeStop);
            saveProbe(report, [NSString stringWithFormat:@"mode-%d-stop", mode]);
            p_alSourceStop(source); test[@"stop_error"] = @(p_alGetError());
            ALInt queued = -1, processed = -1;
            p_alGetSourcei(source, 0x1015, &queued); p_alGetSourcei(source, 0x1016, &processed);
            test[@"queued_before"] = @(queued); test[@"processed_before"] = @(processed);
            ALName returned = 0;
            saveProbe(report, [NSString stringWithFormat:@"mode-%d-unqueue", mode]);
            p_alSourceUnqueueBuffers(source, 1, &returned);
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
    // All source/buffer objects above belong only to this fixture. The current
    // context and its device are never replaced or closed (iOS may support only
    // one output device). No game audio call interleaves on the UI thread.
    report[@"original_context_unchanged"] = @(p_alcGetCurrentContext() == previous);
    report[@"completed"] = @YES; saveProbe(report, @"complete");
    atomic_store(&probeRunning, false);
}
int TCAudioProbeStartCase(int selected) {
    if (selected < -1 || selected > 12 || !NSThread.isMainThread || ![NSProcessInfo.processInfo.environment[@"TCI_AUDIO_PROBE"] isEqualToString:@"1"] ||
        atomic_exchange(&probeRunning, true)) return 0;
    @autoreleasepool { runProbe(selected); }
    return 1;
}
int TCAudioProbeStart(void) { return TCAudioProbeStartCase(-1); }

// One explicit own-process snapshot for level regression tests. This does not
// reserve address space, change memory limits or inspect another process.
int TCMemoryProbeWrite(void) {
    if (!NSThread.isMainThread || ![NSProcessInfo.processInfo.environment[@"TCI_LOCAL_CONTROL"] isEqualToString:@"1"]) return 0;
    task_vm_info_data_t info = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t status = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    if (status != KERN_SUCCESS || count < TASK_VM_INFO_REV1_COUNT) return 0;
    uint64_t available = 0;
#if TARGET_OS_IPHONE
    available = os_proc_available_memory();
#endif
    NSDictionary *report = @{@"schema":@1, @"run_id":[NSUUID UUID].UUIDString,
        @"uptime_seconds":@(NSProcessInfo.processInfo.systemUptime),
        @"physical_footprint":@(info.phys_footprint), @"resident_bytes":@(info.resident_size),
        @"virtual_bytes":@(info.virtual_size), @"compressed_bytes":@(info.compressed),
        @"available_query_supported":@(TARGET_OS_IPHONE), @"available_to_app_advisory":@(available)};
    NSData *data = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:NULL];
    NSString *home = NSProcessInfo.processInfo.environment[@"HOME"] ?: NSHomeDirectory();
    return data && [data writeToFile:[home stringByAppendingPathComponent:@"Documents/TCI-memory.json"] options:NSDataWritingAtomic error:NULL];
}

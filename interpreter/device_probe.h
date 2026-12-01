#ifndef TC_DEVICE_PROBE_H
#define TC_DEVICE_PROBE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    TCProbeDecoder,
    TCProbeStack,
    TCProbeSimulator,
    TCProbeSingleInstruction,
    TCProbeFixtures,
    TCProbeBenchmark,
    TCProbeWorkload,
    TCProbeWorkloadBenchmark,
    TCProbeDispatch,
    TCProbeStageCount
} TCProbeStage;

// Return zero if the checkpoint could not be persisted. The probe stops
// before starting the operation described by that checkpoint.
typedef int (*TCProbeCheckpoint)(void *context, const char *message);

const char *tc_vixl_stage_title(TCProbeStage stage);
const char *tc_vixl_run_stage(TCProbeStage stage, TCProbeCheckpoint checkpoint,
                              void *context, double *seconds);

#ifdef __cplusplus
}
#endif

#endif

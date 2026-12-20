#ifndef ODIN_H
#define ODIN_H
#include <linux/ioctl.h>
#include <linux/types.h>

#define ODIN_ID 0x4f444e03u
#define ODIN_BASE 0xa0000000u
#define ODIN_SIZE 65536u

enum odin_offset {
    ID = 0, RESET = 4, STATUS = 8, CONFIG = 12,
    PUSH = 16, POP = 20, ERRORS = 24, DMA_BASE = 32, DMA_COUNT = 36,
    DMA_CMD = 40, DMA_STATUS = 44, DMA_RESULT = 48, NEURONS = 0x1000, SYNAPSES = 0x8000
};
enum odin_status {
    IDLE = 1, CAN_PUSH = 2, SCHED_FULL = 4, OUTPUTS = 31u << 16
};
enum odin_event {
    ROW = 0, LEAK = 0x1000, DIRECT = 0x2000, LEAK_ALL = 0x3000
};
enum odin_op { LOAD_NEURONS = 1, LOAD_SYNAPSES, RUN_BATCH, SAVE_NEURONS };
struct odin_job {
    __u32 op, config, count, produced;
    __aligned_u64 input, output;
};
#define ODIN_SUBMIT _IOWR('O', 1, struct odin_job)
#define ODIN_WORDS 8192u
#endif

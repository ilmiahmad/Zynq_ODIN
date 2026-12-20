#include <err.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include "../driver/odin.h"

static uint32_t neurons[256], words[ODIN_WORDS], result[ODIN_WORDS];

static void submit(int fd, unsigned op, unsigned config, const uint32_t *input,
                   unsigned count, unsigned expected)
{
    struct odin_job job = {
        .op = op, .config = config, .count = count,
        .input = (uintptr_t)input, .output = (uintptr_t)result,
    };
    if (ioctl(fd, ODIN_SUBMIT, &job)) err(1, "DMA operation %u", op);
    if (job.produced != expected)
        errx(1, "operation %u: expected %u words, got %u", op, expected, job.produced);
}

int main(void)
{
    const unsigned closed = 200u << 8, open_loop = closed | 1;
    const uint32_t expected[] = {3, 0, 1, 0};
    int fd = open("/dev/odin", O_RDWR);
    if (fd < 0) err(1, "/dev/odin");
    for (unsigned i = 0; i < 256; ++i) neurons[i] = 0x80000000;
    neurons[194] = neurons[248] = neurons[250] = neurons[255] = 0x007ff000;
    for (unsigned i = 0; i < 16 * 32; ++i) words[i] = (i >> 5) * 0x11111111u;
    submit(fd, LOAD_SYNAPSES, open_loop, words, ODIN_WORDS, 0);
    submit(fd, LOAD_NEURONS, open_loop, neurons, 256, 0);
    submit(fd, SAVE_NEURONS, open_loop, NULL, 0, 256);
    if (memcmp(neurons, result, sizeof(neurons))) errx(1, "neuron readback mismatch");
    puts("Neuron readback PASS");
    for (unsigned i = 0; i < 300; ++i) words[i] = 7;
    submit(fd, RUN_BATCH, open_loop, words, 300, 1);
    if (result[0] != 194) errx(1, "unexpected spike %u", result[0]);
    puts("Open loop: 194 PASS");
    neurons[0] = 0x0a001000;
    neurons[1] = 0x0a003000;
    neurons[3] = 0x0a00a000;
    submit(fd, LOAD_NEURONS, closed, neurons, 256, 0);
    words[0] = words[1] = DIRECT | (5 << 8) | 3;
    submit(fd, RUN_BATCH, closed, words, 2, 4);
    if (memcmp(expected, result, sizeof(expected))) errx(1, "closed-loop sequence mismatch");
    puts("Closed loop: 3 0 1 0 PASS");
    close(fd);
    return 0;
}

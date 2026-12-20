#define _POSIX_C_SOURCE 200809L
#include <err.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>
#include "../driver/odin.h"

static uint32_t neurons[256], weights[ODIN_WORDS], events[ODIN_WORDS], out[ODIN_WORDS];
static int fd;
static const unsigned open_loop = 0xff01, closed = 200 << 8;

static uint64_t now(void)
{
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC_RAW, &t)) err(1, "clock");
    return t.tv_sec * 1000000000ULL + t.tv_nsec;
}

static uint64_t run(unsigned op, unsigned config, uint32_t *input, unsigned n, unsigned expected)
{
    struct odin_job j = {.op=op, .config=config, .input=(uintptr_t)input,
                        .output=(uintptr_t)out, .count=n};
    uint64_t start = now();
    if (ioctl(fd, ODIN_SUBMIT, &j)) err(1, "submit op %u", op);
    uint64_t elapsed = now() - start;
    if (j.produced != expected) errx(1, "op %u: expected %u, got %u", op, expected, j.produced);
    if (op == SAVE_NEURONS && memcmp(out, neurons, sizeof neurons)) errx(1, "snapshot");
    if (op == RUN_BATCH && config == closed) {
        const uint32_t reference[] = {3,0,1,0};
        if (memcmp(out, reference, sizeof reference)) errx(1, "recurrent sequence");
    } else if (op == RUN_BATCH) {
        for (unsigned i=0; i<expected; i++) if (out[i] != 7) errx(1, "spike %u: %u", i, out[i]);
    }
    return elapsed;
}

static int compare(const void *a, const void *b)
{
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

static void measure(const char *label, unsigned op, unsigned config, uint32_t *data,
                    unsigned n, unsigned expected, unsigned reps)
{
    uint64_t *samples = calloc(reps, sizeof *samples);
    if (!samples) err(1, "samples");
    double total = 0;
    for (unsigned i=0; i<reps+10; i++) {
        // Start each recurrent inference at the same state; exclude its reload.
        if (config == closed) run(LOAD_NEURONS, closed, neurons, 256, 0);
        uint64_t ns = run(op, config, data, n, expected);
        if (i >= 10) { samples[i-10] = ns; total += ns; }
    }
    qsort(samples, reps, sizeof *samples, compare);
    double rate = reps * 1e9 / total;
    printf("%s,%u,%u,%u,%.3f,%.3f,%.3f,%.2f,%.3f\n", label,n,expected,reps,
           total/reps/1000, samples[(reps-1)/2]/1000., samples[(95*reps-1)/100]/1000.,
           op == RUN_BATCH ? rate*n : 0., rate*4*(n+expected)/1e6);
    free(samples);
}

static double power(int sensor, int active)
{
    uint64_t start = now(), next = start, sum = 0;
    unsigned count = 0, batches = 0;
    while (now()-start < 3000000000ULL) {
        if (active) {
            run(RUN_BATCH, open_loop, events, ODIN_WORDS, ODIN_WORDS);
            batches++;
        } else nanosleep(&(struct timespec){.tv_nsec=5000000}, NULL);
        if (now() < next) continue;
        char buf[32];
        ssize_t len = pread(sensor, buf, sizeof buf-1, 0);
        if (len <= 0) err(1, "INA260 read");
        buf[len] = 0;
        unsigned long uw = strtoul(buf, NULL, 10);
        if (!uw) errx(1, "invalid INA260 reading");
        sum += uw;
        count++;
        next += 50000000ULL;
    }
    double watts = sum / (count * 1e6);
    printf("# %s samples=%u watts=%.4f events/s=%.1f\n",active ? "row" : "idle",count,
           watts, batches*ODIN_WORDS*1e9/(now()-start));
    return watts;
}

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IOLBF, 0);
    fd = open("/dev/odin", O_RDWR);
    if (fd < 0) err(1, "/dev/odin");
    puts("workload,input_words,output_words,reps,mean_us,p50_us,p95_us,events_s,payload_MB_s");
    for (unsigned i=0;i<256;i++) neurons[i] = 0x007ff000;
    neurons[7] = 0x00001000;
    // Alternating +1/-1 rows keep all non-spiking membrane states bounded.
    for (unsigned i=0;i<32;i++) { weights[i]=0x11111111; weights[32+i]=0xffffffff; }
    weights[32]=0x1fffffff;
    measure("load_synapses",LOAD_SYNAPSES,open_loop,weights,8192,0,1000);
    measure("load_neurons",LOAD_NEURONS,open_loop,neurons,256,0,1000);
    measure("save_neurons",SAVE_NEURONS,open_loop,NULL,0,256,1000);
    for (unsigned i=0;i<ODIN_WORDS;i++) events[i]=DIRECT | (1<<8) | 7;
    measure("direct",RUN_BATCH,open_loop,events,1,1,1000);
    measure("direct",RUN_BATCH,open_loop,events,8192,8192,500);
    for (unsigned i=0;i<ODIN_WORDS;i++) events[i]=i%2;
    measure("row256",RUN_BATCH,open_loop,events,1,1,1000);
    run(LOAD_NEURONS,open_loop,neurons,256,0);
    measure("row256",RUN_BATCH,open_loop,events,256,256,500);
    measure("row256",RUN_BATCH,open_loop,events,8192,8192,100);
    if (argc == 2) {
        int sensor = open(argv[1], O_RDONLY);
        if (sensor < 0) err(1, "power sensor");
        double idle = 0, active = 0;
        for (int i=0;i<3;i++) { idle += power(sensor,0); active += power(sensor,1); }
        printf("# idle_W=%.4f active_W=%.4f delta_W=%.4f\n",idle/3,active/3,(active-idle)/3);
        close(sensor);
    }
    for (unsigned i=0;i<256;i++) neurons[i]=0x80000000;
    neurons[0]=0x0a001000; neurons[1]=0x0a003000; neurons[3]=0x0a00a000;
    for (unsigned i=0;i<16*32;i++) weights[i]=(i>>5)*0x11111111u;
    run(LOAD_SYNAPSES,closed,weights,8192,0);
    events[0]=events[1]=DIRECT | (5<<8) | 3;
    measure("closed_loop",RUN_BATCH,closed,events,2,4,1000);
    close(fd);
    return 0;
}

# KV260 hardware results

The 150 MHz tinyODIN build processed **289,257 full-row events/s**, or **74.05 million neuron updates/s**, on a Kria KV260 revB. Each event applied 256 weights and produced one spike. Direct events bypass the synapse row and are reported separately.

[Architecture and ABI](../fpga/README.md) | [Board log](kv260-perf.txt) | [Benchmark source](../software/runtime/perf.c)

## Board and checks

- AMD K26, Ubuntu 22.04.5 LTS, AArch64 kernel `5.15.0-1080-xilinx-zynqmp`, ABI `0x4f444e03`.
- Vivado 2025.2, build `bit_1797781295`, design revision `08bb1df`. PL0 measured 99,999,999 Hz in Linux; the MMCM ratio is 12/8.
- The Linux driver uses an exclusive `/dev/odin` handle and a coherent DMA buffer below 2 GiB. The bitstream and overlay were loaded through configfs, not `xmutil`.
- The board passed a 256-word neuron readback, the open-loop test (only spike 194), and the closed-loop test (exactly 3, 0, 1, 0). The checks passed again after benchmarking.

## End-to-end latency and throughput

Each sample times one synchronous `ODIN_SUBMIT` ioctl with `CLOCK_MONOTONIC_RAW`. This includes kernel copies, DDR transfers, local staging, execution where applicable, and completion polling. It excludes validation of the returned words. Each workload has 10 unmeasured warm-ups. Rates use total timed duration, not the reciprocal of the median.

| Operation | Repetitions | Mean (us) | Median (us) | p95 (us) | Useful payload (MB/s) |
|---|---:|---:|---:|---:|---:|
| Load 32 KiB synapses | 1,000 | 99.899 | 95.551 | 107.531 | 328.011 |
| Load 1 KiB neurons | 1,000 | 26.714 | 26.390 | 27.860 | 38.332 |
| Save 1 KiB neurons | 1,000 | 33.842 | 33.401 | 35.040 | 30.259 |

Payload rates count useful bytes, not AXI bus traffic or peak iDMA bandwidth. The 32 KiB load includes writing all 8,192 synapse words to local RAM.

| Workload | Inputs / outputs | Repetitions | Mean (us) | Median (us) | p95 (us) | Inputs/s |
|---|---:|---:|---:|---:|---:|---:|
| Direct | 1 / 1 | 1,000 | 26.528 | 26.531 | 27.281 | 37,697 |
| Direct | 8,192 / 8,192 | 500 | 456.627 | 451.694 | 476.275 | 17,940,230 |
| Full row | 1 / 1 | 1,000 | 26.459 | 26.490 | 27.190 | 37,795 |
| Full row | 256 / 256 | 500 | 904.984 | 906.300 | 909.219 | 282,878 |
| Full row | 8,192 / 8,192 | 100 | 28,320.794 | 28,314.843 | 28,352.333 | 289,257 |
| Closed loop | 2 / 4 | 1,000 | 26.119 | 26.320 | 26.681 | 76,571 |

**Direct** adds +1 to neuron 7. **Full row** sweeps targets 0 through 255. Multi-event batches alternate rows 0 and 1 so the other 255 neurons receive alternating +1 and -1. Only neuron 7 fires. **Closed loop** injects two +5 events into neuron 3 and verifies the four-spike sequence. Neuron state is reloaded before each timed closed-loop call, outside the timer. This is a small recurrent fixture, not end-to-end application or classification latency.

The scheduler takes one dispatch cycle plus two cycles per target (`FETCH`, `UPDATE`). Without stalls, a full row takes 513 cycles, or 292,398 rows/s at 150 MHz. The largest batch reached 98.9% of this limit. The similar single-event latencies reflect the cost of submitting and polling a small job; they are not the latency of one LIF update.

## Measured power

The on-board INA260 U14 reports the shared SOM supply. Each pair consists of three seconds idle with ODIN configured and three seconds running full-row batches of 8,192 events. The benchmark reads `power1_input` roughly every 50 ms, 61 readings per window. These are window averages, not independent per-event readings.

| Pair | Idle (W) | Active (W) | Active rows/s |
|---|---:|---:|---:|
| 1 | 3.3154 | 3.4654 | 287,628.4 |
| 2 | 3.3051 | 3.4643 | 287,631.7 |
| 3 | 3.3089 | 3.4708 | 287,752.0 |

Mean active power was **3.4668 W** versus **3.3098 W** idle. Using throughput from these same power windows gives `(3.4668 - 3.3098) / (287670.7 * 256)` = **2.13 nJ per target update**. This incremental estimate includes changes in CPU, DDR and programmable logic activity. It is neither isolated FPGA power nor total wall energy. The power windows include result checking, unlike the latency samples.

## Routed implementation

Vivado reported +0.300 ns worst setup slack, +0.007 ns worst hold slack and zero total negative slack. No internal endpoints were unconstrained. All 12,500 routed nets had zero routing errors, and the default DRC reported no violations.

| Scope | LUTs | Flip-flops | RAMB36 | RAMB18 |
|---|---:|---:|---:|---:|
| Full design | 6,933 | 4,690 | 40 | 1 |
| ODIN core | 571 | 99 | 8 | 1 |
| Scratchpad | 609 | 5 | 32 | 0 |
| PULP iDMA backend | 2,984 | 1,137 | 0 | 0 |

The last three rows are selected submodules, not a complete breakdown. The design uses no DSPs or URAM. The four-bank scratchpad accounts for 32 of 40 RAMB36 blocks even though the sequencer selects only one input/output bank pair. To verify a new run, inspect `timing.rpt`, `route_status.rpt`, `drc.rpt` and `util.rpt` under its `build/kv260/bit_TIMESTAMP/` directory.

## Repeat on a board

Follow the [bring-up guide](../fpga/README.md#kria-ubuntu-bring-up) first. Run from the repository root on the board with exclusive access to ODIN. The benchmark replaces the current neuron and weight contents.

```sh
make runtime perf
sudo ./build/linux/bench
sensor=$(grep -l '^ina260_u14$' /sys/class/hwmon/hwmon*/name | head -n 1)
test -n "$sensor" && sudo ./build/linux/perf "${sensor%/name}/power1_input" | tee kv260-perf.txt
sudo ./build/linux/bench
```

If the sensor is unavailable, run `sudo ./build/linux/perf` without an argument for timing only. The saved [board log](kv260-perf.txt) includes the functional checks after the timed run. Keep workload, configuration, kernel polling policy and other board activity comparable when comparing runs.

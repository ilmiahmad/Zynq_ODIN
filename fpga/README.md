# tinyODIN on KV260

`rtl/files.f` selects the native design. `fpga/kv260_accel.v` exposes one AXI4-Lite slave to HPM0_FPD via SmartConnect. PL0 at 100 MHz feeds a 12/8 MMCM for a target of 150 MHz. All event queues, registers and memory use this clock. The FPGA build reuses `lif_neuron.v` but not the original controller, SPI, AER or scheduler. A single PULP iDMA rw_axi backend connects through an AXI register slice and SmartConnect to 128-bit HP0_FPD. Only the low 2 GiB of DDR is mapped.

## Register ABI v3

Base `0xA0000000`, size 64 KiB. Use aligned 32-bit accesses. Memory writes support byte strobes. Old 4 KiB images are incompatible.

| Offset | Access | Meaning |
|---|---|---|
| 0x00 | R | ID `0x4f444e03` |
| 0x04 | RW | Bit 0 holds engine and queues in reset (initially 1). RAM, config and errors survive this reset. |
| 0x08 | R | Bit 0 idle, 1 input space and running, 2 feedback full, 12:8 input count, 20:16 output count |
| 0x0c | RW | Bit 0 open loop, 15:8 inclusive last neuron for sweeps; defaults to `0xff01` |
| 0x10 | W | Submit one command; both low byte strobes required |
| 0x14 | R | Consume one spike ID in bits 7:0. Empty reads return `0xffffffff`. |
| 0x18 | RW1C | Bit 0 rejected write, 1 rejected read, 2 recurrent queue overflow |
| 0x20 | RW | Kernel DMA base, 16-byte aligned, <= `0x7fff0000` |
| 0x24 | RW | Batch input word count, 1-8192 |
| 0x28 | W | Submit: 1 load neurons, 2 load synapses, 3 execute batch, 4 save neurons |
| 0x2c | R | Bit 0 busy, 1 done, 2 failed. Done and failed clear on the next accepted submission. |
| 0x30 | R | Actual returned word count; valid only after successful completion |
| 0x1000-0x13ff | RW | 256 neuron words: disable spike bit 31, leak 30:24, threshold 23:12, potential 11:0 |
| 0x8000-0xffff | RW | 8192 synapse words. Word `32*source + target/8`, signed four-bit weight at `4*(target%8)` |

Command bits 13:12 select row (0), single-neuron leak (1), direct signed weight (2), or global leak (3). Bits 7:0 select the source row or individual target. Direct weight is in bits 11:8. For example, `0x2503` adds 5 to neuron 3. Direct targets can address all 256 neurons.

Initialize both arrays before submitting commands. Memory and config writes require idle; memory reads while active are rejected as well. Check errors after accesses. Idle excludes unread output spikes. Drain outputs while feeding long workloads: a full 16-entry output FIFO stalls writeback, so waiting exclusively on idle can deadlock. The 16-entry host FIFO is independent of the 128-entry feedback FIFO. At event boundaries feedback takes priority over host commands. In closed loop, feedback that cannot fit is dropped and sets error bit 2; reset and reinitialize before retrying. Open loop never enqueues feedback.

## DMA ownership

The original SLAM-VX transport is in `rtl/dma/` and `rtl/memory/`. `rtl/odin_dma.sv` owns its vector port. The driver allocates 64 KiB of coherent DMA memory with a 32-bit mask and checks the entire allocation fits below 2 GiB. The lower 32 KiB holds input and the upper 32 KiB receives output. The device accepts one job at a time while idle, released from reset and with an empty output FIFO. During a job, do not access memory, config, queues or reset via MMIO.

The accelerator stages a complete input in scratchpad before modifying state. Batch execution feeds the input FIFO and drains spikes concurrently, then stores the captured output, rounded up to 16 bytes with zero padding. Each event or spike uses one 32-bit word. No store is issued for empty output. More than 8192 spikes or feedback overflow fails the job; updated neuron state is not rolled back. A failed DDR store can leave partial data. Reinitialize both memories after errors. A neuron transfer is 256 words and a synapse load is 8192 words.

Linux uses `ODIN_SUBMIT` on `/dev/odin`, not UIO. Only the kernel programs the DMA address. Use one exclusive descriptor for the full session. `input` and `output` in `software/driver/odin.h` are userspace pointers. Provide room for 8192 output words for batches or 256 for snapshots. Set `count` to zero for snapshots. The driver polls completion for up to two seconds. Never unload a busy accelerator or reset just one side of the DDR link.

## Verification and build

```sh
make setup-idma  # Bender 0.32.0 checkout, not update; pinned PULP iDMA v0.7.4
make lint idma-smoke  # Verilator 5; includes the real backend and stalled DDR model
make test  # also runs the original standalone reference in XSim
make runtime CROSS_COMPILE=aarch64-linux-gnu-
make overlay  # dtc on PATH
```

`build/idma.f` contains local paths generated from the Bender lock. The pinned AXI revision may cause an untagged commit warning. For future Vivado 2025.2 builds use `make validate`, `make route` and `make bit` after architecture review. Check HP0 and HPM0 mappings, clocks, timing, utilization, CDC and DRC before packaging. Do not reuse pre-DMA bitstreams.

## Kria Ubuntu bring-up

Verified on KV260 revB with Ubuntu 22.04.5, kernel `5.15.0-1080-xilinx-zynqmp` and the configfs overlay path. With the previous accelerator unloaded, run the following on the board from the extracted bundle. Use an unused firmware filename and overlay directory. Do not combine this with xmutil loading.

```sh
make driver runtime
sudo install -m 644 build/linux/odin/odin.bit.bin /lib/firmware/odin.bit.bin
sudo mkdir /sys/kernel/config/device-tree/overlays/odin
sudo tee /sys/kernel/config/device-tree/overlays/odin/dtbo <build/linux/odin/odin.dtbo >/dev/null
sudo insmod build/driver/odin.ko
sudo build/linux/bench
```

After clients exit and DMA is idle, unload with `sudo rmmod odin` followed by `sudo rmdir /sys/kernel/config/device-tree/overlays/odin`. The kernel warned about potential overlay property leaks on removal. Avoid repeated hot swaps.

### Alternative xmutil flow (unverified)

Confirm the platform enables HP0 at 128 bits, HPM0, PL0 at 100 MHz and the overlay's AFI/reset configuration. Verify that `xmutil` supports the `XRT_FLAT` package, `odin.bit.bin` resolves and the running kernel has matching build headers.

1. Package a reviewed build with `make package BIT=build/kv260/bit_TIMESTAMP/odin.bit`. Install `build/linux/odin/` under `/lib/firmware/xilinx/odin/` on the KV260. Build `make driver runtime` on the board with its kernel headers.
2. Record `sudo xmutil listapps`. Stop existing clients, unload the old application, then run `sudo xmutil loadapp odin` and `sudo insmod build/driver/odin.ko`.
3. Run `sudo build/linux/bench` twice. Expect neuron readback, open-loop 194 and closed-loop 3, 0, 1, 0.
4. After clients exit and DMA is idle, run `sudo rmmod odin`, `sudo xmutil unloadapp` and restore the previous application. Reboot rather than unload if DMA is stuck.

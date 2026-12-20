# tinyODIN on Kria KV260

This port runs a 256-neuron spiking neural network on the Kria KV260. One leaky integrate-and-fire (LIF) datapath updates 12-bit neuron states using 65,536 signed 4-bit weights. Linux submits batches through `/dev/odin`. PULP iDMA moves events and spikes between DDR and the accelerator; AXI4-Lite carries control and status. The FPGA design needs no external SPI or AER wiring.

[Build and run](fpga/README.md) | [Hardware results](doc/kv260-results.md) | [Original tinyODIN reference](doc/README.md)

## Architecture

![KV260 architecture: the Cortex-A53 controls the sequencer over AXI4-Lite. PULP iDMA transfers DDR data through the scratchpad to the neuron engine and event FIFOs.](doc/figs/kv260.png)

[Vector PDF](doc/figs/kv260.pdf) | [TikZ source](doc/figs/kv260.tex) | [Register map](fpga/README.md#register-abi-v3)

## Measured on hardware

The 150 MHz build passed neuron readback, open-loop spike 194 and the closed-loop sequence 3, 0, 1, 0 on a KV260 revB running Ubuntu 22.04.5.

| Measurement | Result | Workload |
|---|---:|---|
| Full-row throughput | 74.05 million updates/s | 289,257 rows/s, 256 targets per row |
| Direct throughput | 17.94 million events/s | One target per event, 8,192 events per batch |
| Closed-loop latency | 26.32 us median | Linux ioctl, two inputs and four spikes |
| Synapse load | 328.01 MB/s | 32 KiB payload, including staging |
| Incremental SOM power | 157 mW | Full-row workload minus idle, not FPGA-only power |

See the [results and methodology](doc/kv260-results.md) for latency distributions, power measurements, resource usage and reproduction steps.

## Quick start

From the repository root with Bender 0.32.0, Python 3 and Verilator 5:

```sh
make setup-idma
make lint idma-smoke
```

The simulation uses the PULP backend with an AXI DDR model. `make test` also runs the original standalone design in XSim. For Vivado 2025.2, Linux driver and board commands, see the [KV260 guide](fpga/README.md#verification-and-build).

## Original design

tinyODIN is a low-cost spiking neural network (SNN) processor that was reduced to the simplest form of a crossbar array. It is adapted from the open-source ODIN SNN processor, which was published in 2019 in the [*IEEE Transactions on Biomedical Circuits and Systems* journal](#citation). tinyODIN embeds 256 12-bit leaky integrate-and-fire (LIF) neurons and 64k 4-bit synapses. As opposed to ODIN, there is no phenomenological Izhikevich neuron model nor online-learning synapses in tinyODIN.

In case you decide to use the tinyODIN HDL source code for academic or commercial use, we would appreciate it if you let us know; **feedback is welcome**.

> **Disclaimer --** Both the HDL code and the documentation of tinyODIN are derived from the [open-source repository of ODIN](https://github.com/ChFrenkel/ODIN).


## Citation

Upon usage of the HDL source code of tinyODIN, please cite the associated ODIN paper:

> [C. Frenkel, M. Lefebvre, J.-D. Legat and D. Bol, "A 0.086-mm² 12.7-pJ/SOP 64k-Synapse 256-Neuron Online-Learning Digital Spiking Neuromorphic Processor in 28-nm CMOS," *IEEE Transactions on Biomedical Circuits and Systems*, vol. 13, no. 1, pp. 145-158, 2019.]


## Licenses

> *Copyright (C) 2019-2022, Université catholique de Louvain (UCLouvain, Belgium), University of Zürich (UZH, Switzerland), Katholieke Universiteit Leuven (KU Leuven, Belgium), and Delft University of Technology (TU Delft, Netherlands)*

> *The HDL source code of tinyODIN is under a Solderpad Hardware License v2.1 (see [LICENSE](LICENSE) file or https://solderpad.org/licenses/SHL-2.1/).*

> *The documentation of tinyODIN is under a Creative Commons Attribution 4.0 International License (see [doc/LICENSE](doc/LICENSE) file or http://creativecommons.org/licenses/by/4.0/).*

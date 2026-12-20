.PHONY: test axi synth validate route bit runtime overlay package
.DEFAULT_GOAL := lint
VIVADO ?= vivado
CROSS_COMPILE ?=
CC = gcc

.PHONY: setup-idma idma-sources lint idma-smoke
setup-idma:
	bender checkout
	$(MAKE) idma-sources
idma-sources:
	mkdir -p build
	python3 scripts/idma_sources.py
RTL = verification/idma.vlt -f build/idma.f -f rtl/dma.f -f rtl/files.f fpga/kv260_accel.v
lint: idma-sources
	verilator --lint-only $(RTL) --top-module kv260_accel
test: axi
	bash verification/run.sh
idma-smoke: axi
axi: idma-sources
	verilator --binary --timing --assert -j 3 -Wno-TIMESCALEMOD --Mdir build/sim $(RTL) verification/tb_odin_axi.sv --top-module tb_odin_axi
	build/sim/Vtb_odin_axi
synth: idma-sources
	$(VIVADO) -mode batch -source fpga/build.tcl -tclargs kv260_accel synth
validate route bit: idma-sources
	$(VIVADO) -mode batch -source fpga/kv260.tcl -tclargs $@
.PHONY: perf
runtime: build/linux/bench
perf: build/linux/perf
build/linux/%: software/runtime/%.c software/driver/odin.h
	mkdir -p build/linux
	$(CROSS_COMPILE)$(CC) -std=c11 -O2 -Wall -Wextra -Werror $< -o $@
overlay:
	mkdir -p build/linux/odin
	dtc -@ -I dts -O dtb -o build/linux/odin/odin.dtbo software/driver/odin.dts
package: overlay
	bash software/driver/package.sh "$(BIT)"

.PHONY: driver
KDIR ?= /lib/modules/$(shell uname -r)/build
driver:
	mkdir -p build/driver
	cp software/driver/Makefile software/driver/odin.[ch] build/driver/
	$(MAKE) -C $(KDIR) M=$(CURDIR)/build/driver modules

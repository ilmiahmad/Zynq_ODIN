module odin_axi (
    input wire s_axi_aclk, input wire s_axi_aresetn,
    input wire [15:0] s_axi_awaddr, input wire [2:0] s_axi_awprot,
    input wire s_axi_awvalid, output wire s_axi_awready,
    input wire [31:0] s_axi_wdata, input wire [3:0] s_axi_wstrb,
    input wire s_axi_wvalid, output wire s_axi_wready,
    output reg [1:0] s_axi_bresp, output reg s_axi_bvalid, input wire s_axi_bready,
    input wire [15:0] s_axi_araddr, input wire [2:0] s_axi_arprot,
    input wire s_axi_arvalid, output wire s_axi_arready,
    output reg [31:0] s_axi_rdata, output reg [1:0] s_axi_rresp,
    output reg s_axi_rvalid, input wire s_axi_rready,
    input logic m_rid, m_bid,
    output logic m_arid, m_awid,
    output logic [31:0] m_araddr, m_awaddr,
    output logic [7:0] m_arlen, m_awlen,
    output logic [2:0] m_arsize, m_awsize,
    output logic [1:0] m_arburst, m_awburst,
    output logic m_arvalid, m_rready, m_awvalid, m_wvalid, m_wlast, m_bready,
    output logic [127:0] m_wdata,
    output logic [15:0] m_wstrb,
    input logic m_arready, m_rvalid, m_rlast, m_awready, m_wready, m_bvalid,
    input logic [127:0] m_rdata,
    input logic [1:0] m_rresp, m_bresp

);
    localparam logic [15:0] ID=0, RESET=4, STATUS=8, CONFIG_REG=12,
                            PUSH=16, POP=20, ERRORS=24, DMA_BASE=32, DMA_COUNT=36,
                            DMA_CMD=40, DMA_STATUS=44, DMA_RESULT=48;
    wire clk = s_axi_aclk;
    logic soft_reset, open_loop, aw_pending, w_pending, mem_pending;
    logic [7:0] max_neuron, spike;
    logic [15:0] addr;
    logic [31:0] data, mem_data;
    logic [3:0] strb;
    logic [2:0] errors;
    logic [4:0] inputs, outputs;
    logic idle, sched_full, overflow;
    logic [31:0] base, count, length, word;
    logic [63:0] src_addr, dst_addr;
    logic [255:0] vec_rdata, vec_wdata;
    logic [9:0] vec_addr;
    logic vec_re, vec_we, req_valid_i, req_ready_o, rsp_valid_o, error;
    logic busy, done, failed, dma_push, dma_pop, access_mem, write_mem, abort_core;
    logic [15:0] dma_address;
    logic [13:0] produced;
    wire rst_n = s_axi_aresetn;
    wire reset = soft_reset || !rst_n || abort_core;
    wire can_push = !reset && inputs < 16;
    wire wr = aw_pending && w_pending;
    // Serialize simultaneous accesses to the single-port memory windows.
    assign s_axi_awready = !aw_pending && !s_axi_bvalid;
    assign s_axi_wready = !w_pending && !s_axi_bvalid;
    assign s_axi_arready = !s_axi_rvalid && !mem_pending && !wr;
    wire rd = s_axi_arvalid && s_axi_arready;
    wire [15:0] address = wr ? addr : s_axi_araddr;
    wire memory_window = (address[15] || address[15:10] == 6'd4) && address[1:0] == 0;
    wire host_access = memory_window && !busy && idle && (rd || wr);
    wire push = wr && !busy && addr == PUSH && &strb[1:0] && can_push;
    wire pop = rd && !busy && address == POP && outputs != 0 && !reset;

    wire start = wr && addr == DMA_CMD && &strb && !busy && idle && outputs == 0 && !reset;
    dma_port transport (.tag(8'd0),.rsp_ready_i(1'b1),.rsp_tag(),.vec_bank(1'b0),.*);
    odin_dma sequencer (.opcode(|data[31:3] ? 3'd0 : data[2:0]),.available(outputs != 0),
        .address(dma_address),.push(dma_push),.pop(dma_pop),.*);
    odin_core core (.clk,.reset,.open_loop,.max_neuron,.push(push || dma_push),.pop(pop || dma_pop),
        .command(busy ? word[13:0] : data[13:0]),.spike,.inputs,.outputs,.idle,.sched_full,.overflow,
        .host_access(host_access || access_mem),.address(busy ? dma_address : address),
        .we(busy ? {4{write_mem}} : (wr ? strb : 4'b0)),.wdata(busy ? word : data),.rdata(mem_data));

    always_ff @(posedge clk) begin
        if (!s_axi_aresetn) begin
            base <= 0;
            count <= 0;
            soft_reset <= 1;
            open_loop <= 1;
            max_neuron <= 255;
            aw_pending <= 0;
            w_pending <= 0;
            mem_pending <= 0;
            s_axi_bvalid <= 0;
            s_axi_rvalid <= 0;
            errors <= 0;
        end else begin
            if (s_axi_awvalid && s_axi_awready) begin
                addr <= s_axi_awaddr;
                aw_pending <= 1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                data <= s_axi_wdata;
                strb <= s_axi_wstrb;
                w_pending <= 1;
            end
            if (s_axi_bready) s_axi_bvalid <= 0;
            if (s_axi_rready) s_axi_rvalid <= 0;
            if (wr) begin
                aw_pending <= 0;
                w_pending <= 0;
                s_axi_bvalid <= 1;
                s_axi_bresp <= 0;
                if (|strb) case (addr)
                    RESET: if (busy) errors[0] <= 1;
                           else if (strb[0]) soft_reset <= data[0];
                    DMA_BASE: if (!busy && &strb) base <= data; else errors[0] <= 1;
                    DMA_COUNT: if (!busy && &strb) count <= data; else errors[0] <= 1;
                    DMA_CMD: if (!start) errors[0] <= 1;
                    CONFIG_REG: if (idle && !busy) begin
                        if (strb[0]) open_loop <= data[0];
                        if (strb[1]) max_neuron <= data[15:8];
                    end else errors[0] <= 1;
                    PUSH: if (!push) errors[0] <= 1;
                    ERRORS: if (strb[0]) errors <= errors & ~data[2:0];
                    default: if (!host_access) begin
                        errors[0] <= 1;
                        if (!memory_window) s_axi_bresp <= 2;
                    end
                endcase
            end
            if (overflow) errors[2] <= 1;
            mem_pending <= rd && host_access;
            if (mem_pending) begin
                s_axi_rvalid <= 1;
                s_axi_rdata <= mem_data;
            end
            if (rd) begin
                s_axi_rvalid <= !host_access;
                s_axi_rresp <= 0;
                case (address)
                    ID: s_axi_rdata <= 32'h4f444e03;
                    DMA_BASE: s_axi_rdata <= base;
                    DMA_COUNT: s_axi_rdata <= count;
                    DMA_STATUS: s_axi_rdata <= {29'b0,failed,done,busy};
                    DMA_RESULT: s_axi_rdata <= {18'b0,produced};
                    RESET: s_axi_rdata <= {31'b0,soft_reset};
                    STATUS: s_axi_rdata <= {11'b0,outputs,3'b0,inputs,5'b0,sched_full,can_push && !busy,idle && !busy};
                    CONFIG_REG: s_axi_rdata <= {16'b0,max_neuron,7'b0,open_loop};
                    POP: begin
                        s_axi_rdata <= pop ? {24'b0,spike} : 32'hffffffff;
                        if (!pop) errors[1] <= 1;
                    end
                    ERRORS: s_axi_rdata <= {29'b0,errors};
                    default: if (!host_access) begin
                        errors[1] <= 1;
                        s_axi_rdata <= 32'hffffffff;
                        if (!memory_window) s_axi_rresp <= 2;
                    end
                endcase
            end
        end
    end
endmodule

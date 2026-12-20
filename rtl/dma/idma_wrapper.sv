module idma_wrapper import dma_pkg::*; (
    input logic clk, rst_n,
    input dma_req_t req_i,
    input logic req_valid_i,
    output logic req_ready_o,
    output dma_rsp_t rsp_o,
    output logic rsp_valid_o,
    input logic rsp_ready_i,
    output axi_req_t ddr_req, local_req,
    input axi_resp_t ddr_rsp, local_rsp
);
    typedef enum logic [2:0] {IDLE, ISSUE, ACTIVE, ABORTING, DRAIN, RESPONSE} state_t;
    state_t state;
    dma_req_t cmd;
    idma_req_t req;
    // Only error status is exported; the external tag comes from cmd.
    /* verilator lint_off UNUSEDSIGNAL */
    idma_rsp_t rsp;
    /* verilator lint_on UNUSEDSIGNAL */
    idma_pkg::idma_busy_t busy;
    wire store = cmd.src_addr >= LOCAL;
    axi_req_t rd, wr, raw_wr;
    axi_w_chan_t held_beat;
    logic stalled;
    // Abort may poison later strobes, but cannot change an offered beat.
    // Preserve the backend handshake timing even on the last beat of a burst.
    wire w_ready = store ? ddr_rsp.w_ready : local_rsp.w_ready;
    always_comb begin
        wr = raw_wr;
        if (stalled) wr.w = held_beat;
    end
    always_ff @(posedge clk) begin
        if (!rst_n) stalled <= 0;
        else begin
            if (stalled) assert (raw_wr.w_valid);
            stalled <= raw_wr.w_valid && !w_ready;
            if (!stalled && raw_wr.w_valid && !w_ready) held_beat <= raw_wr.w;
        end
    end
    logic accepted, responded, aborted, failed;
    wire [63:0] local_addr = req_i.src_addr >= LOCAL ? req_i.src_addr : req_i.dst_addr;
    wire [63:0] external = req_i.src_addr >= LOCAL ? req_i.dst_addr : req_i.src_addr;
    wire illegal = req_i.length == 0 || |{req_i.length[3:0],local_addr[3:0],external[3:0]} ||
                   local_addr < LOCAL || local_addr >= LOCAL+131072 ||
                   33'(local_addr[14:0]) + 33'(req_i.length) > 32768 ||
                   external >= LOCAL || external + 64'(req_i.length) > LOCAL;
    assign req_ready_o = state == IDLE;
    assign rsp_valid_o = state == RESPONSE;
    assign rsp_o = '{id:cmd.id, error:failed};
    assign local_req = store ? rd : wr;
    assign ddr_req = store ? wr : rd;
    always_comb begin
        req = '0;
        req.src_addr = cmd.src_addr;
        req.dst_addr = cmd.dst_addr;
        req.length = cmd.length;
        req.opt.src_protocol = idma_pkg::AXI;
        req.opt.dst_protocol = idma_pkg::AXI;
        req.opt.src.burst = axi_pkg::BURST_INCR;
        req.opt.dst.burst = axi_pkg::BURST_INCR;
        req.opt.last = 1;
    end
    idma_backend_rw_axi #(
        .DataWidth(128), .AddrWidth(64), .TFLenWidth(32), .AxiIdWidth(1), .UserWidth(1),
        .NumAxInFlight(4), .BufferDepth(4), .BurstLen(4), .HardwareLegalizer(1),
        .ErrorCap(idma_pkg::ERROR_HANDLING), .EnableCompute(0),
        .idma_req_t(idma_req_t), .idma_rsp_t(idma_rsp_t),
        .idma_eh_req_t(idma_pkg::idma_eh_req_t), .idma_busy_t(idma_pkg::idma_busy_t),
        .axi_req_t(axi_req_t), .axi_rsp_t(axi_resp_t),
        .read_meta_channel_t(read_meta_t), .write_meta_channel_t(write_meta_t)
    ) backend (
        .clk_i(clk), .rst_ni(rst_n), .idma_req_i(req),
        .req_valid_i(state == ISSUE), .req_ready_o(accepted),
        .idma_rsp_o(rsp), .rsp_valid_o(responded), .rsp_ready_i(1'b1),
        .idma_eh_req_i(idma_pkg::ABORT), .eh_req_valid_i(state == ABORTING),
        .eh_req_ready_o(aborted), .busy_o(busy),
        .axi_read_req_o(rd), .axi_read_rsp_i(store ? local_rsp : ddr_rsp),
        .axi_write_req_o(raw_wr), .axi_write_rsp_i(store ? ddr_rsp : local_rsp)
    );
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            cmd <= '0;
            failed <= 0;
        end else case (state)
            IDLE: if (req_valid_i) begin
                cmd <= req_i;
                failed <= illegal;
                state <= illegal ? RESPONSE : ISSUE;
            end
            ISSUE: if (accepted) state <= ACTIVE;
            ACTIVE: if (responded) begin
                if (rsp.error) begin
                    failed <= 1;
                    state <= ABORTING;
                end else state <= DRAIN;
            end
            ABORTING: if (aborted) state <= DRAIN;
            DRAIN: if (!(|busy) && !responded && !stalled) state <= RESPONSE;
            RESPONSE: if (rsp_ready_i) state <= IDLE;
            default: state <= IDLE;
        endcase
    end
endmodule

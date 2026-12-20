// Private single-ID port. Only the checked, aligned iDMA endpoint can access it.
module scratchpad_axi_slave import dma_pkg::*; (
    input logic clk, rst_n,
    input axi_req_t req,
    output axi_resp_t rsp,
    input logic vec_re, vec_we, vec_bank,
    input logic [9:0] vec_addr,
    input logic [255:0] vec_wdata,
    output logic [255:0] vec_rdata
);
    typedef enum logic [2:0] {IDLE, WRITE, RESP, FETCH, READ} state_t;
    state_t state;
    logic [16:0] addr;
    logic [7:0] left;
    logic [127:0] rdata;
    wire wr = state == WRITE && req.w_valid;
    scratchpad mem (.dma_en(wr || state == FETCH), .strb(wr ? req.w.strb : '0),
                    .addr(addr[16:4]), .wdata(req.w.data), .*);
    always_comb begin
        rsp = '0;
        rsp.aw_ready = state == IDLE;
        rsp.ar_ready = state == IDLE && !req.aw_valid;
        rsp.w_ready = state == WRITE;
        rsp.b_valid = state == RESP;
        rsp.r_valid = state == READ;
        rsp.r.last = left == 0;
        rsp.r.data = rdata;
    end
    always_ff @(posedge clk) begin
        if (!rst_n) state <= IDLE;
        else case (state)
            IDLE: if (req.aw_valid) begin
                addr <= req.aw.addr[16:0];
                left <= req.aw.len;
                state <= WRITE;
            end else if (req.ar_valid) begin
                addr <= req.ar.addr[16:0];
                left <= req.ar.len;
                state <= FETCH;
            end
            WRITE: if (wr) begin
                assert (req.w.last == (left == 0));
                addr <= addr + 16;
                left <= left - 1'b1;
                if (left == 0) state <= RESP;
            end
            RESP: if (req.b_ready) state <= IDLE;
            FETCH: state <= READ;
            READ: if (req.r_ready) begin
                addr <= addr + 16;
                left <= left - 1'b1;
                state <= left == 0 ? IDLE : FETCH;
            end
            default: state <= IDLE;
        endcase
    end
endmodule

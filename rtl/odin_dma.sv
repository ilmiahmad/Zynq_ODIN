// One 64 KiB coherent DDR allocation: lower half input, upper half output.
module odin_dma (
    input logic clk, rst_n, start,
    input logic [31:0] base, count,
    input logic [2:0] opcode,
    output logic busy, done, failed,
    output logic [13:0] produced,
    input logic idle, can_push, available, overflow,
    input logic [7:0] spike,
    input logic [31:0] mem_data,
    output logic push, pop, access_mem, write_mem, abort_core,
    output logic [15:0] address,
    output logic [31:0] word,
    output logic [63:0] src_addr, dst_addr,
    output logic [31:0] length,
    output logic req_valid_i, vec_re, vec_we,
    input logic req_ready_o, rsp_valid_o, error,
    output logic [9:0] vec_addr,
    output logic [255:0] vec_wdata,
    input logic [255:0] vec_rdata
);
    localparam logic [2:0] LOAD_N=1, LOAD_S=2, RUN_BATCH=3, SAVE_N=4;
    typedef enum logic [3:0] {IDLE, LOAD, LOADING, FETCH, APPLY, SNAPSHOT,
                              CAPTURE, DRAIN, FLUSH, STORE, STORING, FAIL} state_t;
    state_t state;
    logic [13:0] index, total;
    logic [255:0] packed_words;
    logic [2:0] saved_op;
    wire [2:0] operation = busy ? saved_op : opcode;
    wire batch = operation == RUN_BATCH;
    wire snapshot = operation == SAVE_N;
    wire executing = batch && (state == FETCH || state == APPLY || state == DRAIN);
    wire consuming = state == APPLY && (!batch || can_push);
    wire storing = state == STORE || state == STORING;
    wire [13:0] words = storing ? produced : total;
    assign busy = state != IDLE;
    assign src_addr = storing ? dma_pkg::LOCAL + 65536 : {32'b0,base};
    assign dst_addr = storing ? {32'b0,base} + 32768 : dma_pkg::LOCAL;
    assign length = (({18'b0,words} + 3) >> 2) << 4;
    assign req_valid_i = state == LOAD || state == STORE;
    assign word = vec_rdata[index[2:0]*32+:32];
    assign address = (operation == LOAD_S ? 16'h8000 : 16'h1000) + {index,2'b0};
    assign write_mem = state == APPLY && !batch;
    assign access_mem = state == SNAPSHOT || write_mem;
    assign push = consuming && batch;
    assign pop = executing && available && produced < 8192;
    assign abort_core = state == FAIL;

    // A shared vector address port: prioritize draining spikes over prefetch.
    wire append_word = pop || state == CAPTURE;
    wire full_vector = append_word && &produced[2:0];
    assign vec_we = full_vector || state == FLUSH;
    assign vec_re = state == FETCH && !vec_we;
    assign vec_addr = vec_we ? produced[12:3] : index[12:3];
    always_comb begin
        vec_wdata = packed_words;
        if (append_word) vec_wdata[produced[2:0]*32+:32] = snapshot ? mem_data : {24'b0,spike};
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 0;
            failed <= 0;
            produced <= 0;
        end else begin
            if (append_word) begin
                packed_words <= full_vector ? '0 : vec_wdata;
                produced <= produced + 1'b1;
            end
            case (state)
                IDLE: if (start) begin
                    saved_op <= opcode;
                    done <= 0;
                    failed <= 0;
                    produced <= 0;
                    packed_words <= '0;
                    index <= 0;
                    total <= batch ? count[13:0] : operation == LOAD_S ? 14'd8192 : 14'd256;
                    if (base[3:0] != 0 || base > 32'h7fff0000 || operation < LOAD_N || operation > SAVE_N ||
                        (batch && (count == 0 || count > 8192))) begin
                        done <= 1;
                        failed <= 1;
                    end else state <= snapshot ? SNAPSHOT : LOAD;
                end
                LOAD: if (req_ready_o) state <= LOADING;
                LOADING: if (rsp_valid_o) state <= error ? FAIL : FETCH;
                FETCH: if (vec_re) state <= APPLY;
                APPLY: if (consuming) begin
                    index <= index + 1'b1;
                    if (index + 1'b1 == total) state <= DRAIN;
                    else if (&index[2:0]) state <= FETCH;
                end
                SNAPSHOT: state <= CAPTURE;
                CAPTURE: begin
                    index <= index + 1'b1;
                    state <= index == 255 ? STORE : SNAPSHOT;
                end
                DRAIN: if (idle && !available) begin
                    if (produced == 0) begin done <= 1; state <= IDLE; end
                    else state <= |produced[2:0] ? FLUSH : STORE;
                end
                FLUSH: state <= STORE;
                STORE: if (req_ready_o) state <= STORING;
                STORING: if (rsp_valid_o) begin
                    failed <= error;
                    done <= 1;
                    state <= IDLE;
                end
                FAIL: begin done <= 1; failed <= 1; state <= IDLE; end
                default: state <= FAIL;
            endcase
            if (executing && (overflow || (available && produced == 8192))) state <= FAIL;
        end
    end
endmodule

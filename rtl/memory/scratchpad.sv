// Four 32 KiB banks. The scheduler grants each bank to only one client at a time.
module scratchpad (
    input logic clk,
    input logic dma_en,
    input logic [16:4] addr,
    input logic [15:0] strb,
    input logic [127:0] wdata,
    output logic [127:0] rdata,
    input logic vec_re, vec_we, vec_bank,
    input logic [9:0] vec_addr,
    input logic [255:0] vec_wdata,
    output logic [255:0] vec_rdata
);
    logic [255:0] q [0:3];
    logic vec_sel;
    always_ff @(posedge clk) begin
        if (vec_re) vec_sel <= vec_bank;
    end
    // Store order is output/input half, ping/pong bank, word, beat.
    logic [1:0] bank_q;
    logic half_q;
    always_ff @(posedge clk) if (dma_en) begin
        bank_q <= addr[16:15];
        half_q <= addr[4];
    end
    assign rdata = half_q ? q[bank_q][255:128] : q[bank_q][127:0];
    assign vec_rdata = q[{1'b0,vec_sel}];
    for (genvar i=0; i<4; i++) begin : banks
        wire dma = dma_en && addr[16:15] == i;
        wire vector = (i < 2 ? vec_re : vec_we) && vec_bank == i[0];
        wire [9:0] index = dma ? addr[14:5] : vec_addr;
        wire [255:0] data = dma ? {2{wdata}} : vec_wdata;
        wire [31:0] mask = dma ? (addr[4] ? {strb,16'b0} : {16'b0,strb}) : {32{i >= 2}};
        logic [255:0] ram [0:1023];
        always_ff @(posedge clk) begin
            if (dma || vector) begin
                for (int j=0; j<32; j++) if (mask[j]) ram[index][j*8+:8] <= data[j*8+:8];
                q[i] <= ram[index];
            end
        end
    end
endmodule

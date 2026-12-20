// Single-clock, first-word-visible FIFO. Depth is 2**PTR.
module odin_fifo #(parameter WIDTH=8, PTR=4) (
    input logic clk, reset, push, pop,
    input logic [WIDTH-1:0] din,
    output logic [WIDTH-1:0] dout,
    output logic [PTR:0] count
);
    logic [WIDTH-1:0] mem [0:(1<<PTR)-1];
    logic [PTR-1:0] head, tail;
    wire take = pop && count != 0;
    wire put = push && (!count[PTR] || take);
    assign dout = mem[head];
    always_ff @(posedge clk) begin
        if (reset) begin
            head <= 0;
            tail <= 0;
            count <= 0;
        end else begin
            if (put) begin
                mem[tail] <= din;
                tail <= tail + 1'b1;
            end
            if (take) head <= head + 1'b1;
            if (put != take) count <= put ? count + 1'b1 : count - 1'b1;
        end
    end
endmodule

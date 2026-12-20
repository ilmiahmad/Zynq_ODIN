module odin_core (
    input logic clk, reset, open_loop,
    input logic [7:0] max_neuron,
    input logic push, pop,
    input logic [13:0] command,
    output logic [7:0] spike,
    output logic [4:0] inputs, outputs,
    output logic idle, sched_full, overflow,
    input logic host_access,
    input logic [15:0] address,
    input logic [31:0] wdata,
    input logic [3:0] we,
    output logic [31:0] rdata
);
    localparam logic [1:0] ROW=0, LEAK=1, DIRECT=2, LEAK_ALL=3;
    typedef enum logic [1:0] {IDLE, FETCH, UPDATE} state_t;
    state_t state;
    logic [13:0] external_cmd;
    logic [7:0] recurrent, pending, target, last, source_id;
    logic [1:0] op;
    logic [3:0] weight;
    wire begin_event = state == IDLE && (pending != 0 || inputs != 0);
    wire [13:0] cmd = pending != 0 ? {6'b0,recurrent} : external_cmd;
    wire sweep = cmd[13:12] == ROW || cmd[13:12] == LEAK_ALL;
    assign idle = state == IDLE && !begin_event;
    assign sched_full = pending[7];

    logic [31:0] neurons [0:255];
    logic [31:0] synapses [0:8191];
    logic [31:0] neuron_q, synapse_q;
    logic [11:0] next_v;
    logic syn_read, fire;
    wire emit = fire && !neuron_q[31];
    // Freeze writeback and feedback together while the host FIFO is full.
    wire commit = state == UPDATE && (!emit || outputs < 16) && !reset;
    wire produce = commit && emit;
    assign overflow = produce && !open_loop && sched_full;
    odin_fifo #(.WIDTH(14)) ingress (.clk,.reset,.push,.pop(begin_event && pending == 0),
        .din(command),.dout(external_cmd),.count(inputs));
    odin_fifo #(.PTR(7)) feedback (.clk,.reset,.push(produce && !open_loop),
        .pop(begin_event && pending != 0),.din(target),.dout(recurrent),.count(pending));
    odin_fifo egress (.clk,.reset,.push(produce),.pop,.din(target),.dout(spike),.count(outputs));

    always_ff @(posedge clk) begin
        if (reset) state <= IDLE;
        else case (state)
            IDLE: if (begin_event) begin
                op <= cmd[13:12];
                weight <= cmd[11:8];
                source_id <= cmd[7:0];
                target <= sweep ? 8'd0 : cmd[7:0];
                last <= sweep ? max_neuron : cmd[7:0];
                state <= FETCH;
            end
            FETCH: state <= UPDATE;
            UPDATE: if (commit) begin
                target <= target + 1'b1;
                state <= target == last ? IDLE : FETCH;
            end
            default: state <= IDLE;
        endcase
    end

    // One synchronous port per array. AXI owns both only while idle.
    wire [7:0] ni = host_access ? address[9:2] : target;
    wire [12:0] si = host_access ? address[14:2] : {source_id,target[7:3]};
    wire [31:0] neuron_d = host_access ? wdata : {neuron_q[31:12],next_v};
    wire [3:0] neuron_we = host_access ? (address[15] ? 4'b0 : we) : {4{commit}};
    always_ff @(posedge clk) begin
        if (host_access) syn_read <= address[15];
        if (state == FETCH || host_access) begin
            neuron_q <= neurons[ni];
            synapse_q <= synapses[si];
        end
        for (int b=0; b<4; b++) begin
            if (neuron_we[b]) neurons[ni][8*b+:8] <= neuron_d[8*b+:8];
            if (host_access && address[15] && we[b]) synapses[si][8*b+:8] <= wdata[8*b+:8];
        end
    end
    assign rdata = syn_read ? synapse_q : neuron_q;
    lif_neuron lif (.param_leak_str(neuron_q[30:24]),.param_thr(neuron_q[23:12]),
        .state_core(neuron_q[11:0]),.state_core_next(next_v),
        .syn_weight(op == DIRECT ? weight : synapse_q[{target[2:0],2'b0}+:4]),
        .syn_event(1'b1),.time_ref(op == LEAK || op == LEAK_ALL),.spike_out(fire));
endmodule

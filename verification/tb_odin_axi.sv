`timescale 1ns/1ps
module tb_odin_axi;
    bit clk, rstn, av, wv, br, arv, rr;
    logic [15:0] aw, ar;
    logic [31:0] wd;
    logic [3:0] st;
    wire awr, wr, bv, arr, rv;
    wire [31:0] rd;
    wire [1:0] bresp, rresp;
    always #5 clk = !clk;
    initial #100000000 $fatal(1,"AXI test timeout");
    logic m_rid, m_bid;
    logic m_arid, m_awid;
    logic [31:0] m_araddr, m_awaddr;
    logic [7:0] m_arlen, m_awlen;
    logic [2:0] m_arsize, m_awsize;
    logic [1:0] m_arburst, m_awburst;
    logic m_arvalid, m_rready, m_awvalid, m_wvalid, m_wlast, m_bready;
    logic [127:0] m_wdata;
    logic [15:0] m_wstrb;
    logic m_arready, m_rvalid, m_rlast, m_awready, m_wready, m_bvalid;
    logic [127:0] m_rdata;
    logic [1:0] m_rresp, m_bresp;
    kv260_accel dut (.clk(clk),.rst_n(rstn),
        .s_axi_awaddr(aw),.s_axi_awvalid(av),.s_axi_awready(awr),.s_axi_awprot(3'b0),
        .s_axi_wdata(wd),.s_axi_wvalid(wv),.s_axi_wready(wr),.s_axi_wstrb(st),
        .s_axi_bvalid(bv),.s_axi_bready(br),.s_axi_bresp(bresp),
        .s_axi_araddr(ar),.s_axi_arvalid(arv),.s_axi_arready(arr),.s_axi_arprot(3'b0),
        .s_axi_rvalid(rv),.s_axi_rready(rr),.s_axi_rdata(rd),.s_axi_rresp(rresp),.*);

    // Single outstanding DDR model with request and data backpressure.
    logic [127:0] ram [0:4095];
    bit reading, writing;
    int cycle, ri, wi, nr, nw;
    assign m_rid=0; assign m_bid=0; assign m_bresp=0;
    assign m_arready=!reading && cycle%3!=0;
    assign m_awready=!writing && !m_bvalid && cycle%4!=0;
    assign m_wready=writing && cycle%5!=0;
    assign m_rvalid=reading && cycle%4!=0;
    assign m_rlast=nr==1;
    assign m_rdata=ram[ri];
    bit inject_error;
    assign m_rresp=inject_error ? 2 : 0;
    always @(posedge clk) begin
        cycle <= cycle+1;
        if (!rstn) m_bvalid<=0;
        else begin
            if (m_arvalid && m_arready) begin
                assert (m_araddr>=32'h1000 && m_araddr<32'h9000 && m_arsize==4 && m_arlen<16);
                ri<=(m_araddr-4096)>>4; nr<=int'(m_arlen)+1; reading<=1;
            end
            if (m_rvalid && m_rready) begin
                ri<=ri+1; nr<=nr-1; if (m_rlast) reading<=0;
            end
            if (m_awvalid && m_awready) begin
                assert (m_awaddr>=32'h9000 && m_awaddr<32'h11000 && m_awsize==4 && m_awlen<16);
                wi<=(m_awaddr-4096)>>4; nw<=int'(m_awlen)+1; writing<=1;
            end
            if (m_bvalid && m_bready) m_bvalid<=0;
            if (m_wvalid && m_wready) begin
                assert (m_wlast==(nw==1) && &m_wstrb);
                ram[wi]<=m_wdata; wi<=wi+1; nw<=nw-1;
                if (m_wlast) begin writing<=0; m_bvalid<=1; end
            end
        end
    end
    bit reverse;
    task automatic write_reg(input int a,d, input logic [3:0] lanes=15);
        @(negedge clk);
        aw=a[15:0]; wd=d; st=lanes;
        av=!reverse; wv=reverse;
        @(negedge clk);
        av=reverse; wv=!reverse;
        @(negedge clk);
        av=0; wv=0; reverse=!reverse;
        while (!bv) @(negedge clk);
        repeat(2) @(negedge clk);
        if (!bv || bresp !== 0) $fatal(1,"write %h",a);
        br=1; @(negedge clk); br=0;
    endtask
    task automatic read_reg(input int a, output logic [31:0] val);
        @(negedge clk); ar=a[15:0]; arv=1;
        @(negedge clk); arv=0;
        while (!rv) @(negedge clk);
        val=rd;
        repeat(2) @(negedge clk);
        if (!rv || rd !== val || rresp !== 0) $fatal(1,"read %h",a);
        rr=1; @(negedge clk); rr=0;
    endtask
    task automatic check(input int a, expected);
        logic [31:0] val;
        read_reg(a,val);
        if (val !== expected) $fatal(1,"reg %h got %h expected %h",a,val,expected);
    endtask
    task automatic transfer(input int op, expected);
        logic [31:0] flags;
        write_reg(40,op);
        do read_reg(44,flags); while (flags[0]);
        if (flags !== expected) $fatal(1,"DMA op %d flags %h",op,flags);
    endtask
    task automatic wait_idle;
        logic [31:0] status;
        do read_reg(8,status); while (!status[0]);
    endtask
    task automatic neuron(input int index, value);
        write_reg('h1000+4*index,value);
        check('h1000+4*index,value);
    endtask
    logic [31:0] status;
    initial begin
        repeat(8) @(negedge clk); rstn=1;
        check(0,'h4f444e03); check(4,1);
        write_reg(16,0); check(20,-1); check(24,3); write_reg(24,3);
        write_reg('hfffc,'hdeadbeef); write_reg('hfffc,0,2); check('hfffc,'hdead00ef);
        write_reg(12,'hc801); check(12,'hc801);
        for (int i=0;i<256;i++) neuron(i,'h80000000);
        for (int i=0;i<8192;i++) begin
            write_reg('h8000+4*i,(i<512) ? (i>>5)*'h11111111 : 0);
            check('h8000+4*i,(i<512) ? (i>>5)*'h11111111 : 0);
        end
        write_reg(4,0);
        // Signed direct events and both forms of leakage, including target 255.
        neuron(255,'h017ff000); write_reg(16,'h2eff); wait_idle();
        check('h13fc,'h017ffffe); write_reg(16,'h10ff); wait_idle(); check('h13fc,'h017fffff);
        neuron(194,'h017ff001); write_reg(16,'h3000); wait_idle(); check('h1308,'h017ff000);
        neuron(194,'h007ff000);
        neuron(248,'h007ff000); neuron(250,'h007ff000); neuron(255,'h007ff000);
        write_reg(16,7); write_reg('h1000,0); check(24,1); write_reg(24,1);
        write_reg(4,1); write_reg(4,0); check('h1000,'h80000000);
        for (int i=0;i<300;i++) begin write_reg(16,7); wait_idle(); end
        read_reg(8,status);
        if (status[20:16] !== 1) $fatal(1,"open loop %h",status);
        check(20,194);
        neuron(0,'h00001000);
        for (int i=0;i<16;i++) begin write_reg(16,7); wait_idle(); end
        write_reg(16,7); repeat(500) @(negedge clk);
        repeat(17) write_reg(16,7);
        read_reg(8,status);
        if (status[20:16] !== 16 || status[12:8] !== 16) $fatal(1,"queues %h",status);
        check(24,1); write_reg(24,1);
        repeat(33) begin
            do read_reg(8,status); while (status[20:16]==0);
            check(20,0);
        end
        wait_idle();
        write_reg(12,'hc800);
        neuron(0,'h0a001000); neuron(1,'h0a003000); neuron(3,'h0a00a000);
        write_reg(16,'h2503); write_reg(16,'h2503);
        wait_idle(); repeat(2000) @(negedge clk);
        check(20,3); check(20,0); check(20,1); check(20,0);
        read_reg(8,status);
        if (status[20:16] !== 0 || !status[0]) $fatal(1,"extra spike %h",status);
        check(24,0);
        write_reg(32,4097); transfer(1,6);
        write_reg(32,4096); write_reg(36,8193); transfer(3,6);
        inject_error=1; transfer(1,6); inject_error=0;
        write_reg(12,'hff01);
        for (int i=0;i<64;i++) ram[i]={4{32'h0a003000}};
        transfer(1,2); check('h13fc,'h0a003000);
        for (int i=0;i<2048;i++) ram[i]={4{32'h33333333}};
        transfer(2,2); check('hfffc,'h33333333);
        ram[0]=0; write_reg(36,1); transfer(3,2); check(48,256);
        for (int i=0;i<256;i++) assert (ram[2048+i/4][32*(i%4)+:32] == i);
        for (int i=0;i<5;i++) ram[i]={4{32'h2303}};
        write_reg(36,17); transfer(3,2); check(48,17);
        assert (ram[2052]==128'd3);
        ram[0]=128'h2103; write_reg(36,1); transfer(3,2); check(48,0);
        transfer(4,2); check(48,256);
        assert (ram[2048][127:96]==32'h0a003001 && ram[2111][127:96]==32'h0a003000);
        check(24,0);
        // Overflow must terminate, not block the queue or overrun DDR.
        for (int i=0;i<9;i++) ram[i]=0;
        write_reg(36,33); transfer(3,6); check(48,8192);
        write_reg(12,'hc800);
        for (int i=0;i<64;i++) ram[i]={4{32'h80000000}};
        ram[0]={32'h0a00a000,32'h80000000,32'h0a003000,32'h0a001000};
        transfer(1,2);
        for (int i=0;i<2048;i++) ram[i]=(i<128) ? {4{32'h11111111*(i>>3)}} : 0;
        transfer(2,2);
        ram[0]={64'b0,32'h2503,32'h2503};
        write_reg(36,2); transfer(3,2); check(48,4);
        assert (ram[2048]=={32'd0,32'd1,32'd0,32'd3});
        check(24,0);
        $display("AXI and PULP iDMA: All tests passed"); $finish;
    end
endmodule

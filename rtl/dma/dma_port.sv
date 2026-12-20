module dma_port import dma_pkg::*; (
    input logic clk, rst_n,
    input logic [63:0] src_addr, dst_addr,
    input logic [31:0] length,
    input logic [7:0] tag,
    input logic req_valid_i, rsp_ready_i,
    output logic req_ready_o, rsp_valid_o, error,
    output logic [7:0] rsp_tag,
    input logic vec_re, vec_we, vec_bank,
    input logic [9:0] vec_addr,
    input logic [255:0] vec_wdata,
    output logic [255:0] vec_rdata,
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
    axi_req_t ddr_req, local_req;
    axi_resp_t ddr_rsp, local_rsp;
    dma_req_t req_i;
    dma_rsp_t rsp_o;
    assign req_i = '{src_addr, dst_addr, length, tag};
    assign {rsp_tag,error} = rsp_o;
    idma_wrapper transport (.*);
    scratchpad_axi_slave local_mem (.req(local_req), .rsp(local_rsp), .*);
    always_comb begin
        ddr_rsp = '0;
        m_arid = ddr_req.ar.id;
        m_araddr = ddr_req.ar.addr[31:0];
        m_arlen = ddr_req.ar.len;
        m_arsize = ddr_req.ar.size;
        m_arburst = ddr_req.ar.burst;
        m_arvalid = ddr_req.ar_valid;
        m_rready = ddr_req.r_ready;
        m_awid = ddr_req.aw.id;
        m_awaddr = ddr_req.aw.addr[31:0];
        m_awlen = ddr_req.aw.len;
        m_awsize = ddr_req.aw.size;
        m_awburst = ddr_req.aw.burst;
        m_awvalid = ddr_req.aw_valid;
        m_wdata = ddr_req.w.data;
        m_wstrb = ddr_req.w.strb;
        m_wlast = ddr_req.w.last;
        m_wvalid = ddr_req.w_valid;
        m_bready = ddr_req.b_ready;
        ddr_rsp.ar_ready = m_arready;
        ddr_rsp.r_valid = m_rvalid;
        ddr_rsp.r.last = m_rlast;
        ddr_rsp.r.data = m_rdata;
        ddr_rsp.r.resp = m_rid ? 2'b10 : m_rresp;
        ddr_rsp.aw_ready = m_awready;
        ddr_rsp.w_ready = m_wready;
        ddr_rsp.b_valid = m_bvalid;
        ddr_rsp.b.resp = m_bid ? 2'b10 : m_bresp;
    end
    always_ff @(posedge clk) if (rst_n) begin
        if (m_arvalid) assert (!m_arid && ddr_req.ar.addr < LOCAL);
        if (m_awvalid) assert (!m_awid && ddr_req.aw.addr < LOCAL);
    end
endmodule

`include "axi/typedef.svh"
`include "idma/typedef.svh"
package dma_pkg;
    localparam logic [63:0] LOCAL = 64'h1_0000_0000;
    typedef logic [63:0] addr_t;
    typedef logic [31:0] len_t;
    typedef logic [0:0] id_t;
    typedef logic [127:0] data_t;
    typedef logic [15:0] strb_t;
    typedef struct packed {
        addr_t src_addr, dst_addr;
        len_t length;
        logic [7:0] id;
    } dma_req_t;
    typedef struct packed {logic [7:0] id; logic error;} dma_rsp_t;
    `AXI_TYPEDEF_ALL(axi, addr_t, id_t, data_t, strb_t, id_t)
    `IDMA_TYPEDEF_FULL_REQ_T(idma_req_t, id_t, addr_t, len_t)
    `IDMA_TYPEDEF_FULL_RSP_T(idma_rsp_t, addr_t)
    typedef struct packed {axi_ar_chan_t ar_chan;} ar_meta_t;
    typedef struct packed {axi_aw_chan_t aw_chan;} aw_meta_t;
    typedef struct packed {ar_meta_t axi;} read_meta_t;
    typedef struct packed {aw_meta_t axi;} write_meta_t;
endpackage

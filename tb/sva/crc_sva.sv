//-----------------------------------------------------------------------------
// crc_sva.sv
// Protocol and design assertions, bound into crc_accelerator_top.
// Compile this file together with the RTL (both the UVM and directed flows).
//-----------------------------------------------------------------------------
module crc_sva
  import crc_accel_pkg::*;
#(
  parameter int DATA_W = 32
) (
  input logic                clk,
  input logic                rst_n,
  // APB
  input logic                psel,
  input logic                penable,
  input logic                pwrite,
  input logic [5:0]          paddr,
  input logic [31:0]         pwdata,
  input logic                pready,
  input logic                pslverr,
  // AXI4-Stream
  input logic                s_axis_tvalid,
  input logic                s_axis_tready,
  input logic [DATA_W-1:0]   s_axis_tdata,
  input logic [DATA_W/8-1:0] s_axis_tkeep,
  input logic                s_axis_tlast,
  // internals
  input logic                fifo_full,
  input logic                fifo_empty,
  input logic                fifo_wr_en,
  input logic                fifo_rd_en,
  input logic [1:0]          fsm_state,
  input logic                done_q,
  input crc_cfg_t            cfg_custom,
  input logic                cfg_algo,
  input logic [3:0]          cfg_preset,
  input logic [31:0]         pkt_len
);

  localparam int NB = DATA_W / 8;
  localparam logic [1:0] S_IDLE = 2'd0;

  // TKEEP must be ones from bit 0 upward, then zeros
  function automatic bit keep_contiguous(input logic [NB-1:0] k);
    bit seen_zero;
    seen_zero = 1'b0;
    for (int i = 0; i < NB; i++) begin
      if (!k[i])          seen_zero = 1'b1;
      else if (seen_zero) return 1'b0;
    end
    return 1'b1;
  endfunction

  default clocking cb @(posedge clk); endclocking
  default disable iff (!rst_n);

  // ---------------- APB3 protocol ----------------
  a_apb_setup_then_access: assert property (psel && !penable |=> psel && penable)
    else $error("SVA: APB setup phase not followed by access phase");
  a_apb_penable_needs_psel: assert property (penable |-> psel)
    else $error("SVA: PENABLE without PSEL");
  a_apb_stable_while_wait: assert property (psel && penable && !pready |=>
                                            psel && penable && $stable(paddr) &&
                                            $stable(pwrite) && $stable(pwdata))
    else $error("SVA: APB signals changed during wait state");
  a_apb_access_ends: assert property (psel && penable && pready |=> !penable)
    else $error("SVA: PENABLE not dropped after completed transfer");
  a_pslverr_in_access: assert property (pslverr |-> psel && penable && pready)
    else $error("SVA: PSLVERR outside a completing access phase");

  // ---------------- AXI4-Stream protocol ----------------
  a_axis_hold: assert property (s_axis_tvalid && !s_axis_tready |=>
                                s_axis_tvalid && $stable(s_axis_tdata) &&
                                $stable(s_axis_tkeep) && $stable(s_axis_tlast))
    else $error("SVA: AXIS beat changed or dropped before TREADY");
  a_axis_keep_nonzero: assert property (s_axis_tvalid |-> s_axis_tkeep != '0)
    else $error("SVA: AXIS beat with TKEEP = 0");
  a_axis_keep_contig: assert property (s_axis_tvalid |-> keep_contiguous(s_axis_tkeep))
    else $error("SVA: AXIS TKEEP not contiguous from byte 0");
  a_axis_full_non_last: assert property (s_axis_tvalid && !s_axis_tlast |-> s_axis_tkeep == '1)
    else $error("SVA: AXIS non-last beat is not full");

  // ---------------- design invariants ----------------
  a_fifo_no_overflow: assert property (fifo_wr_en |-> !fifo_full)
    else $error("SVA: FIFO written while full");
  a_fifo_no_underflow: assert property (fifo_rd_en |-> !fifo_empty)
    else $error("SVA: FIFO read while empty");
  a_done_only_idle: assert property (done_q |-> fsm_state == S_IDLE)
    else $error("SVA: STATUS.DONE set while engine busy");
  a_cfg_locked: assert property ((fsm_state != S_IDLE) |=>
                                 (fsm_state == S_IDLE) ||
                                 ($stable(cfg_custom) && $stable(cfg_algo) &&
                                  $stable(cfg_preset) && $stable(pkt_len)))
    else $error("SVA: configuration changed while busy");

  // ---------------- coverage of interesting situations ----------------
  c_fifo_full:      cover property (fifo_full);
  c_axis_stall:     cover property (s_axis_tvalid && !s_axis_tready);
  c_apb_wait_state: cover property (psel && penable && !pready);
  c_pslverr:        cover property (pslverr);
  c_partial_last:   cover property (s_axis_tvalid && s_axis_tready && s_axis_tlast && s_axis_tkeep != '1);

endmodule : crc_sva

// Bind into every instance of the top level
bind crc_accelerator_top crc_sva #(.DATA_W(DATA_W)) u_crc_sva (
  .clk           (clk),
  .rst_n         (rst_n),
  .psel          (psel),
  .penable       (penable),
  .pwrite        (pwrite),
  .paddr         (paddr),
  .pwdata        (pwdata),
  .pready        (pready),
  .pslverr       (pslverr),
  .s_axis_tvalid (s_axis_tvalid),
  .s_axis_tready (s_axis_tready),
  .s_axis_tdata  (s_axis_tdata),
  .s_axis_tkeep  (s_axis_tkeep),
  .s_axis_tlast  (s_axis_tlast),
  .fifo_full     (fifo_full),
  .fifo_empty    (fifo_empty),
  .fifo_wr_en    (fifo_wr_en),
  .fifo_rd_en    (fifo_rd_en),
  .fsm_state     (fsm_state),
  .done_q        (u_regs.done_q),
  .cfg_custom    (cfg_custom),
  .cfg_algo      (cfg_algo),
  .cfg_preset    (cfg_preset),
  .pkt_len       (pkt_len)
);

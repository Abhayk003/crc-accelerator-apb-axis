//-----------------------------------------------------------------------------
// crc_accelerator_top.sv
// Processor-independent CRC / checksum accelerator.
//   Control plane : APB3 slave (configuration, status, baseline DATA_IN path)
//   Data plane    : AXI4-Stream slave (TDATA/TKEEP/TLAST) + synchronous FIFO
//   Engine        : universal parallel CRC-8/16/32 + 16-bit Internet checksum
// Single clock domain. One packet in flight at a time.
//
// Parameters
//   DATA_W     : 8, 32 or 64  (stream width = bits processed per cycle)
//   FIFO_DEPTH : power of two >= 2 (input FIFO entries)
//-----------------------------------------------------------------------------
module crc_accelerator_top
  import crc_accel_pkg::*;
#(
  parameter int DATA_W     = 32,
  parameter int FIFO_DEPTH = 8
) (
  input  logic                clk,
  input  logic                rst_n,
  // APB3 slave
  input  logic                psel,
  input  logic                penable,
  input  logic                pwrite,
  input  logic [5:0]          paddr,
  input  logic [31:0]         pwdata,
  output logic [31:0]         prdata,
  output logic                pready,
  output logic                pslverr,
  // AXI4-Stream slave
  input  logic                s_axis_tvalid,
  output logic                s_axis_tready,
  input  logic [DATA_W-1:0]   s_axis_tdata,
  input  logic [DATA_W/8-1:0] s_axis_tkeep,
  input  logic                s_axis_tlast,
  // interrupt (level, active high)
  output logic                irq
);

  localparam int NB = DATA_W / 8;
  localparam int FW = DATA_W + NB + 1;   // {TLAST, TKEEP, TDATA}

  // synopsys translate_off
  initial begin
    if (!(DATA_W == 8 || DATA_W == 32 || DATA_W == 64))
      $fatal(1, "crc_accelerator_top: DATA_W must be 8, 32 or 64 (got %0d)", DATA_W);
    if (FIFO_DEPTH < 2 || (FIFO_DEPTH & (FIFO_DEPTH - 1)) != 0)
      $fatal(1, "crc_accelerator_top: FIFO_DEPTH must be a power of two >= 2 (got %0d)", FIFO_DEPTH);
  end
  // synopsys translate_on

  // ---------------- internal signals ----------------
  logic           ctrl_enable, ctrl_src_sel, ctrl_irq_en;
  logic           start_pulse, soft_rst_pulse;
  logic           cfg_algo;
  logic [3:0]     cfg_preset;
  crc_cfg_t       cfg_custom, cfg_q;
  logic           algo_q;
  logic [31:0]    pkt_len;
  logic           pkt_len_zero;
  logic           dat_wr;
  logic [31:0]    dat_wdata;
  logic           apb_hold_free, apb_data_ok;

  logic           busy, done_set;
  logic [31:0]    crc_result, cycle_count, byte_count;
  logic [1:0]     fsm_state;

  logic           fifo_wr_en, fifo_rd_en, fifo_full, fifo_empty;
  logic [FW-1:0]  fifo_wr_data, fifo_rd_data;

  logic           beat_valid, beat_last;
  logic [DATA_W-1:0] beat_data;
  logic [NB-1:0]  beat_keep;

  logic           eng_ready, eng_load, eng_beat_en, eng_finalize;

  // Resolved configuration, captured once per packet on START. The config
  // registers are locked while busy, so this is functionally identical to
  // resolving it combinationally, but it takes the preset-select logic off
  // the CRC engine's critical path (timing optimization, iteration 2).
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cfg_q  <= '0;
      algo_q <= 1'b0;
    end else if (start_pulse) begin
      cfg_q  <= resolve_cfg(cfg_preset, cfg_custom);
      algo_q <= cfg_algo;
    end
  end
  assign pkt_len_zero = (pkt_len == 32'd0);

  // ---------------- APB slave + register file ----------------
  apb_regs #(.DATA_W(DATA_W), .FIFO_DEPTH(FIFO_DEPTH)) u_regs (
    .clk            (clk),
    .rst_n          (rst_n),
    .psel           (psel),
    .penable        (penable),
    .pwrite         (pwrite),
    .paddr          (paddr),
    .pwdata         (pwdata),
    .prdata         (prdata),
    .pready         (pready),
    .pslverr        (pslverr),
    .ctrl_enable    (ctrl_enable),
    .ctrl_src_sel   (ctrl_src_sel),
    .ctrl_irq_en    (ctrl_irq_en),
    .start_pulse    (start_pulse),
    .soft_rst_pulse (soft_rst_pulse),
    .cfg_algo       (cfg_algo),
    .cfg_preset     (cfg_preset),
    .cfg_custom     (cfg_custom),
    .pkt_len        (pkt_len),
    .dat_wr         (dat_wr),
    .dat_wdata      (dat_wdata),
    .busy           (busy),
    .done_set       (done_set),
    .fifo_empty     (fifo_empty),
    .fifo_full      (fifo_full),
    .crc_result     (crc_result),
    .cycle_count    (cycle_count),
    .byte_count     (byte_count),
    .apb_hold_free  (apb_hold_free),
    .apb_data_ok    (apb_data_ok),
    .irq            (irq)
  );

  // ---------------- AXI4-Stream slave ----------------
  axis_rx #(.DATA_W(DATA_W)) u_axis_rx (
    .rx_enable     (ctrl_enable && ctrl_src_sel && !soft_rst_pulse),
    .s_axis_tvalid (s_axis_tvalid),
    .s_axis_tready (s_axis_tready),
    .s_axis_tdata  (s_axis_tdata),
    .s_axis_tkeep  (s_axis_tkeep),
    .s_axis_tlast  (s_axis_tlast),
    .fifo_full     (fifo_full),
    .fifo_wr_en    (fifo_wr_en),
    .fifo_wr_data  (fifo_wr_data)
  );

  // ---------------- input FIFO ----------------
  sync_fifo #(.WIDTH(FW), .DEPTH(FIFO_DEPTH)) u_fifo (
    .clk     (clk),
    .rst_n   (rst_n),
    .flush   (soft_rst_pulse),
    .wr_en   (fifo_wr_en),
    .wr_data (fifo_wr_data),
    .rd_en   (fifo_rd_en),
    .rd_data (fifo_rd_data),
    .full    (fifo_full),
    .empty   (fifo_empty),
    .count   ()
  );

  // ---------------- input mux (APB / stream) ----------------
  input_mux #(.DATA_W(DATA_W)) u_mux (
    .clk           (clk),
    .rst_n         (rst_n),
    .soft_rst      (soft_rst_pulse),
    .src_sel       (ctrl_src_sel),
    .start         (start_pulse),
    .pkt_len       (pkt_len),
    .dat_wr        (dat_wr),
    .dat_wdata     (dat_wdata),
    .apb_hold_free (apb_hold_free),
    .apb_data_ok   (apb_data_ok),
    .fifo_rd_data  (fifo_rd_data),
    .fifo_empty    (fifo_empty),
    .fifo_rd_en    (fifo_rd_en),
    .eng_ready     (eng_ready),
    .beat_valid    (beat_valid),
    .beat_data     (beat_data),
    .beat_keep     (beat_keep),
    .beat_last     (beat_last)
  );

  // ---------------- control FSM ----------------
  ctrl_fsm #(.DATA_W(DATA_W)) u_fsm (
    .clk          (clk),
    .rst_n        (rst_n),
    .soft_rst     (soft_rst_pulse),
    .start        (start_pulse),
    .src_sel      (ctrl_src_sel),
    .pkt_len_zero (pkt_len_zero),
    .beat_valid   (beat_valid),
    .beat_last    (beat_last),
    .beat_keep    (beat_keep),
    .eng_ready    (eng_ready),
    .eng_load     (eng_load),
    .eng_beat_en  (eng_beat_en),
    .eng_finalize (eng_finalize),
    .busy         (busy),
    .done_set     (done_set),
    .cycle_count  (cycle_count),
    .byte_count   (byte_count),
    .state_o      (fsm_state)
  );

  // ---------------- CRC / checksum engine ----------------
  crc_engine #(.DATA_W(DATA_W)) u_engine (
    .clk       (clk),
    .rst_n     (rst_n),
    .soft_rst  (soft_rst_pulse),
    .load      (eng_load),
    .beat_en   (eng_beat_en),
    .beat_data (beat_data),
    .beat_keep (beat_keep),
    .finalize  (eng_finalize),
    .algo      (algo_q),
    .cfg       (cfg_q),
    .result    (crc_result)
  );

endmodule : crc_accelerator_top

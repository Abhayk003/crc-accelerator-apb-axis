//-----------------------------------------------------------------------------
// axis_rx.sv
// AXI4-Stream slave front end. Accepts beats into the input FIFO whenever the
// accelerator is enabled in stream mode and the FIFO has space. TREADY is
// independent of TVALID (allowed by AXI4-Stream).
// FIFO word format: {TLAST, TKEEP, TDATA}
//-----------------------------------------------------------------------------
module axis_rx #(
  parameter int DATA_W = 32
) (
  input  logic                    rx_enable,     // ENABLE & SRC_SEL & !soft_rst
  // AXI4-Stream slave
  input  logic                    s_axis_tvalid,
  output logic                    s_axis_tready,
  input  logic [DATA_W-1:0]       s_axis_tdata,
  input  logic [DATA_W/8-1:0]     s_axis_tkeep,
  input  logic                    s_axis_tlast,
  // FIFO write side
  input  logic                    fifo_full,
  output logic                    fifo_wr_en,
  output logic [DATA_W+DATA_W/8:0] fifo_wr_data
);

  assign s_axis_tready = rx_enable && !fifo_full;
  assign fifo_wr_en    = s_axis_tvalid && s_axis_tready;
  assign fifo_wr_data  = {s_axis_tlast, s_axis_tkeep, s_axis_tdata};

endmodule : axis_rx

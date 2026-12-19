//-----------------------------------------------------------------------------
// crc_uvm_pkg.sv - UVM testbench package for the CRC/checksum accelerator
//-----------------------------------------------------------------------------
`include "crc_tb_defines.svh"

package crc_uvm_pkg;

  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // build-time parameters (must match the DUT instance in tb_top)
  localparam int DW         = `CRC_DATA_W;
  localparam int NB         = DW / 8;
  localparam int FIFO_DEPTH = `CRC_FIFO_DEPTH;

  // register offsets (independent copy of the specification)
  localparam bit [5:0] A_CTRL        = 6'h00;
  localparam bit [5:0] A_CFG         = 6'h04;
  localparam bit [5:0] A_POLY        = 6'h08;
  localparam bit [5:0] A_INIT        = 6'h0C;
  localparam bit [5:0] A_XOROUT      = 6'h10;
  localparam bit [5:0] A_PKT_LEN     = 6'h14;
  localparam bit [5:0] A_DATA_IN     = 6'h18;
  localparam bit [5:0] A_CRC_RESULT  = 6'h1C;
  localparam bit [5:0] A_STATUS      = 6'h20;
  localparam bit [5:0] A_CYCLE_COUNT = 6'h24;
  localparam bit [5:0] A_BYTE_COUNT  = 6'h28;
  localparam bit [5:0] A_IP_INFO     = 6'h2C;

  // CTRL values: ENABLE=bit0 START=bit1 SOFT_RST=bit2 SRC_SEL=bit3 IRQ_EN=bit4
  localparam bit [31:0] CTRL_APB_START  = 32'h13;
  localparam bit [31:0] CTRL_AXIS_START = 32'h1B;
  localparam bit [31:0] CTRL_AXIS_ARM   = 32'h19;

  typedef byte unsigned bytes_t[];

  // golden reference model (tb/uvm/dpi/crc_ref.c)
  import "DPI-C" function void crc_ref_init(int unsigned algo, int unsigned preset,
                                            int unsigned width_enc, int unsigned poly,
                                            int unsigned init, int unsigned refin,
                                            int unsigned refout, int unsigned xorout);
  import "DPI-C" function void crc_ref_update(byte unsigned b);
  import "DPI-C" function int unsigned crc_ref_final();

  // analysis imps with distinct write methods
  `uvm_analysis_imp_decl(_apb)
  `uvm_analysis_imp_decl(_axis)
  `uvm_analysis_imp_decl(_reg)

  `include "apb_agent.svh"
  `include "axis_agent.svh"
  `include "crc_reg_model.svh"
  `include "crc_scoreboard.svh"
  `include "crc_coverage.svh"
  `include "crc_env.svh"
  `include "crc_vseqs.svh"
  `include "crc_corner_vseq.svh"
  `include "crc_tests.svh"

endpackage : crc_uvm_pkg

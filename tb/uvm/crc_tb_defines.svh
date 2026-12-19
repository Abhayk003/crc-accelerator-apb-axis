//-----------------------------------------------------------------------------
// crc_tb_defines.svh - build-time parameters for the UVM testbench.
// Override from the command line: +define+CRC_DATA_W=64 +define+CRC_FIFO_DEPTH=16
//-----------------------------------------------------------------------------
`ifndef CRC_TB_DEFINES_SVH
`define CRC_TB_DEFINES_SVH

`ifndef CRC_DATA_W
  `define CRC_DATA_W 32
`endif

`ifndef CRC_FIFO_DEPTH
  `define CRC_FIFO_DEPTH 8
`endif

`endif

//-----------------------------------------------------------------------------
// tb_top.sv - UVM top: clock, reset, interfaces, DUT, run_test()
//-----------------------------------------------------------------------------
`timescale 1ns/1ps
`include "crc_tb_defines.svh"

module tb_top;

  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import crc_uvm_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;

  always #5 clk = ~clk;                      // 100 MHz

  initial begin
    rst_n = 1'b0;
    repeat (10) @(posedge clk);
    rst_n <= 1'b1;
  end

  apb_if                       apb_vif  (.clk(clk), .rst_n(rst_n));
  axis_if #(.DATA_W(crc_uvm_pkg::DW)) axis_vif (.clk(clk), .rst_n(rst_n));
  logic                        irq;

  crc_accelerator_top #(
    .DATA_W     (crc_uvm_pkg::DW),
    .FIFO_DEPTH (crc_uvm_pkg::FIFO_DEPTH)
  ) dut (
    .clk           (clk),
    .rst_n         (rst_n),
    .psel          (apb_vif.psel),
    .penable       (apb_vif.penable),
    .pwrite        (apb_vif.pwrite),
    .paddr         (apb_vif.paddr),
    .pwdata        (apb_vif.pwdata),
    .prdata        (apb_vif.prdata),
    .pready        (apb_vif.pready),
    .pslverr       (apb_vif.pslverr),
    .s_axis_tvalid (axis_vif.tvalid),
    .s_axis_tready (axis_vif.tready),
    .s_axis_tdata  (axis_vif.tdata),
    .s_axis_tkeep  (axis_vif.tkeep),
    .s_axis_tlast  (axis_vif.tlast),
    .irq           (irq)
  );

  initial begin
    uvm_config_db#(virtual apb_if)::set(null, "*", "apb_vif", apb_vif);
    uvm_config_db#(virtual axis_if #(crc_uvm_pkg::DW))::set(null, "*", "axis_vif", axis_vif);
    run_test();
  end

  `ifdef DUMP_VCD
  initial begin
    $dumpfile("waves.vcd");
    $dumpvars(0, tb_top);
  end
  `endif

  `ifdef DUMP_FSDB
  initial begin
    $fsdbDumpfile("waves.fsdb");
    $fsdbDumpvars(0, tb_top);
  end
  `endif

endmodule : tb_top

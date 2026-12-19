//-----------------------------------------------------------------------------
// axis_if.sv - AXI4-Stream interface with driver and monitor clocking blocks
//-----------------------------------------------------------------------------
interface axis_if #(parameter int DATA_W = 32) (input logic clk, input logic rst_n);

  logic                tvalid;
  logic                tready;
  logic [DATA_W-1:0]   tdata;
  logic [DATA_W/8-1:0] tkeep;
  logic                tlast;

  clocking drv_cb @(posedge clk);
    default input #1step output #0;
    output tvalid, tdata, tkeep, tlast;
    input  tready;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input tvalid, tready, tdata, tkeep, tlast;
  endclocking

endinterface : axis_if

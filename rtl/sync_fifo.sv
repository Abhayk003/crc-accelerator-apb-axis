//-----------------------------------------------------------------------------
// sync_fifo.sv
// Parameterized single-clock FIFO, first-word-fall-through (rd_data is valid
// whenever empty = 0). DEPTH must be a power of two, >= 2.
//-----------------------------------------------------------------------------
module sync_fifo #(
  parameter int WIDTH = 8,
  parameter int DEPTH = 8
) (
  input  logic                   clk,
  input  logic                   rst_n,
  input  logic                   flush,     // synchronous clear
  input  logic                   wr_en,
  input  logic [WIDTH-1:0]       wr_data,
  input  logic                   rd_en,
  output logic [WIDTH-1:0]       rd_data,
  output logic                   full,
  output logic                   empty,
  output logic [$clog2(DEPTH):0] count
);

  localparam int AW = $clog2(DEPTH);

  logic [WIDTH-1:0] mem [DEPTH];
  logic [AW:0]      wptr, rptr;
  logic             do_wr, do_rd;

  assign count   = wptr - rptr;
  assign empty   = (wptr == rptr);
  assign full    = (count == DEPTH);
  assign do_wr   = wr_en && !full;
  assign do_rd   = rd_en && !empty;
  assign rd_data = mem[rptr[AW-1:0]];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wptr <= '0;
      rptr <= '0;
    end else if (flush) begin
      wptr <= '0;
      rptr <= '0;
    end else begin
      if (do_wr) wptr <= wptr + 1'b1;
      if (do_rd) rptr <= rptr + 1'b1;
    end
  end

  // storage (no reset needed)
  always_ff @(posedge clk) begin
    if (do_wr && !flush) mem[wptr[AW-1:0]] <= wr_data;
  end

endmodule : sync_fifo

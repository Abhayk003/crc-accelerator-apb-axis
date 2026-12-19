//-----------------------------------------------------------------------------
// csum_unit.sv
// 16-bit Internet checksum (RFC 1071): one's-complement sum of 16-bit
// big-endian words over the byte stream, end-around carry, final inversion.
// Processes every valid byte of a beat in one cycle. A byte-position parity
// bit tracks whether the next byte is the high or the low half of a word, so
// any beat width and any number of valid bytes per beat is handled. An odd
// final byte is padded with zero automatically.
//-----------------------------------------------------------------------------
module csum_unit #(
  parameter int DATA_W = 32
) (
  input  logic                clk,
  input  logic                rst_n,
  input  logic                soft_rst,
  input  logic                load,       // start of packet: clear the sum
  input  logic                beat_en,    // accept one beat
  input  logic [DATA_W-1:0]   beat_data,
  input  logic [DATA_W/8-1:0] beat_keep,
  output logic [15:0]         csum        // ~sum (valid after the last beat)
);

  localparam int NB = DATA_W / 8;

  logic [15:0] acc_q, acc_d;
  logic        odd_q, odd_d;
  logic [19:0] sum_c;     // acc + up to 8 * 0xFF00 < 2^20
  logic        odd_c;

  always_comb begin
    sum_c = {4'h0, acc_q};
    odd_c = odd_q;
    for (int i = 0; i < NB; i++) begin
      if (beat_keep[i]) begin
        if (!odd_c) sum_c = sum_c + {4'h0, beat_data[8*i +: 8], 8'h00};
        else        sum_c = sum_c + {12'h000, beat_data[8*i +: 8]};
        odd_c = ~odd_c;
      end
    end
    // two end-around-carry folds bring the sum back to 16 bits
    sum_c = {4'h0, sum_c[15:0]} + {16'h0000, sum_c[19:16]};
    sum_c = {4'h0, sum_c[15:0]} + {16'h0000, sum_c[19:16]};
    acc_d = sum_c[15:0];
    odd_d = odd_c;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      acc_q <= '0;
      odd_q <= 1'b0;
    end else if (soft_rst || load) begin
      acc_q <= '0;
      odd_q <= 1'b0;
    end else if (beat_en) begin
      acc_q <= acc_d;
      odd_q <= odd_d;
    end
  end

  assign csum = ~acc_q;

endmodule : csum_unit

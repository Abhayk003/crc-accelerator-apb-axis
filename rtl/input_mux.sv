//-----------------------------------------------------------------------------
// input_mux.sv
// Selects the beat source for the CRC engine:
//   SRC_SEL = 1 : AXI4-Stream path (FIFO output)
//   SRC_SEL = 0 : APB path (DATA_IN words)
//
// APB path: a one-word holding register turns each 32-bit DATA_IN write into
// engine beats. The number of valid bytes per word comes from a remaining-
// byte counter loaded with PKT_LEN on START, so the last word may carry 1-4
// bytes. Byte 0 of a word is PWDATA[7:0] (little-endian byte order).
//   DATA_W >= 32 : one beat per word (zero-extended, TKEEP-style byte mask)
//   DATA_W == 8  : the word is serialized, one byte per cycle
// apb_hold_free tells the APB slave whether a new DATA_IN write can be taken
// this cycle; if not, the slave inserts wait states (PREADY = 0).
//-----------------------------------------------------------------------------
module input_mux #(
  parameter int DATA_W = 32
) (
  input  logic                     clk,
  input  logic                     rst_n,
  input  logic                     soft_rst,
  input  logic                     src_sel,
  // APB data path
  input  logic                     start,          // START pulse
  input  logic [31:0]              pkt_len,
  input  logic                     dat_wr,         // accepted DATA_IN write
  input  logic [31:0]              dat_wdata,
  output logic                     apb_hold_free,
  output logic                     apb_data_ok,    // packet bytes still expected
  // FIFO read side (stream path)
  input  logic [DATA_W+DATA_W/8:0] fifo_rd_data,
  input  logic                     fifo_empty,
  output logic                     fifo_rd_en,
  // to engine / FSM
  input  logic                     eng_ready,
  output logic                     beat_valid,
  output logic [DATA_W-1:0]        beat_data,
  output logic [DATA_W/8-1:0]      beat_keep,
  output logic                     beat_last
);

  localparam int NB = DATA_W / 8;

  logic [31:0]       remaining_q;
  logic              hold_valid_q;
  logic [31:0]       hold_word_q;
  logic [2:0]        hold_nb_q;      // valid bytes in held word (1..4)
  logic              hold_last_q;
  logic [1:0]        hold_idx_q;     // byte index (DATA_W == 8 only)
  logic [2:0]        nb_new;

  logic              apb_accept;
  logic              apb_finishing;  // this accept empties the holding register
  logic [DATA_W-1:0] apb_data;
  logic [NB-1:0]     apb_keep;
  logic              apb_last;

  assign nb_new      = (remaining_q >= 32'd4) ? 3'd4 : remaining_q[2:0];
  assign apb_data_ok = (remaining_q != 32'd0);

  generate
    if (DATA_W == 8) begin : g_ser8
      assign apb_data      = hold_word_q[8*hold_idx_q +: 8];
      assign apb_keep      = 1'b1;
      assign apb_finishing = ({1'b0, hold_idx_q} == (hold_nb_q - 3'd1));
      assign apb_last      = hold_last_q && apb_finishing;
    end else begin : g_wide
      logic [3:0] k4;
      always_comb begin
        case (hold_nb_q)
          3'd1:    k4 = 4'b0001;
          3'd2:    k4 = 4'b0011;
          3'd3:    k4 = 4'b0111;
          default: k4 = 4'b1111;
        endcase
      end
      assign apb_data      = DATA_W'(hold_word_q);
      assign apb_keep      = NB'(k4);
      assign apb_finishing = 1'b1;
      assign apb_last      = hold_last_q;
    end
  endgenerate

  assign apb_accept    = !src_sel && hold_valid_q && eng_ready;
  assign apb_hold_free = !hold_valid_q || (apb_accept && apb_finishing);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      remaining_q  <= '0;
      hold_valid_q <= 1'b0;
      hold_word_q  <= '0;
      hold_nb_q    <= '0;
      hold_last_q  <= 1'b0;
      hold_idx_q   <= '0;
    end else if (soft_rst) begin
      remaining_q  <= '0;
      hold_valid_q <= 1'b0;
      hold_nb_q    <= '0;
      hold_last_q  <= 1'b0;
      hold_idx_q   <= '0;
    end else begin
      if (start && !src_sel) remaining_q <= pkt_len;

      if (dat_wr) begin
        hold_valid_q <= 1'b1;
        hold_word_q  <= dat_wdata;
        hold_nb_q    <= nb_new;
        hold_last_q  <= (remaining_q <= 32'd4);
        hold_idx_q   <= 2'd0;
        remaining_q  <= remaining_q - 32'(nb_new);
      end else if (apb_accept) begin
        if (apb_finishing) hold_valid_q <= 1'b0;
        else               hold_idx_q   <= hold_idx_q + 2'd1;
      end
    end
  end

  // Source select
  always_comb begin
    if (src_sel) begin
      beat_valid = !fifo_empty;
      beat_data  = fifo_rd_data[DATA_W-1:0];
      beat_keep  = fifo_rd_data[DATA_W +: NB];
      beat_last  = fifo_rd_data[DATA_W+NB];
    end else begin
      beat_valid = hold_valid_q;
      beat_data  = apb_data;
      beat_keep  = apb_keep;
      beat_last  = apb_last;
    end
  end

  assign fifo_rd_en = src_sel && !fifo_empty && eng_ready;

endmodule : input_mux

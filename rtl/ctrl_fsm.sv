//-----------------------------------------------------------------------------
// ctrl_fsm.sv
// Packet control:  IDLE -> LOAD -> RUN -> FINAL -> IDLE
//   LOAD  : engine loads INIT, counters clear (1 cycle)
//   RUN   : engine accepts one beat per cycle; TLAST/last APB byte -> FINAL
//   FINAL : engine latches the result, DONE is set (1 cycle)
// APB mode with PKT_LEN = 0 goes LOAD -> FINAL directly.
//
// Performance counters (read via APB):
//   CYCLE_COUNT = cycles from the first accepted beat to FINAL (inclusive)
//   BYTE_COUNT  = valid bytes processed in the packet
//-----------------------------------------------------------------------------
module ctrl_fsm #(
  parameter int DATA_W = 32
) (
  input  logic                clk,
  input  logic                rst_n,
  input  logic                soft_rst,
  input  logic                start,
  input  logic                src_sel,
  input  logic                pkt_len_zero,
  input  logic                beat_valid,
  input  logic                beat_last,
  input  logic [DATA_W/8-1:0] beat_keep,
  output logic                eng_ready,
  output logic                eng_load,
  output logic                eng_beat_en,
  output logic                eng_finalize,
  output logic                busy,
  output logic                done_set,
  output logic [31:0]         cycle_count,
  output logic [31:0]         byte_count,
  output logic [1:0]          state_o
);

  typedef enum logic [1:0] {
    S_IDLE  = 2'd0,
    S_LOAD  = 2'd1,
    S_RUN   = 2'd2,
    S_FINAL = 2'd3
  } state_t;

  state_t state_q, state_d;
  logic   counting_q;

  function automatic logic [7:0] count_keep(input logic [DATA_W/8-1:0] k);
    logic [7:0] n;
    n = '0;
    for (int i = 0; i < DATA_W/8; i++) n = n + {7'd0, k[i]};
    return n;
  endfunction

  // next state
  always_comb begin
    state_d = state_q;
    case (state_q)
      S_IDLE:  if (start) state_d = S_LOAD;
      S_LOAD:  state_d = (!src_sel && pkt_len_zero) ? S_FINAL : S_RUN;
      S_RUN:   if (beat_valid && beat_last) state_d = S_FINAL;
      S_FINAL: state_d = S_IDLE;
      default: state_d = S_IDLE;
    endcase
  end

  assign eng_load     = (state_q == S_LOAD);
  assign eng_ready    = (state_q == S_RUN);
  assign eng_beat_en  = (state_q == S_RUN) && beat_valid;
  assign eng_finalize = (state_q == S_FINAL);
  assign done_set     = (state_q == S_FINAL);
  assign busy         = (state_q != S_IDLE) || start;
  assign state_o      = state_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q     <= S_IDLE;
      counting_q  <= 1'b0;
      cycle_count <= '0;
      byte_count  <= '0;
    end else if (soft_rst) begin
      state_q     <= S_IDLE;
      counting_q  <= 1'b0;
      cycle_count <= '0;
      byte_count  <= '0;
    end else begin
      state_q <= state_d;
      case (state_q)
        S_LOAD: begin
          counting_q  <= 1'b0;
          cycle_count <= '0;
          byte_count  <= '0;
        end
        S_RUN: begin
          if (counting_q || eng_beat_en) cycle_count <= cycle_count + 32'd1;
          if (eng_beat_en) begin
            counting_q <= 1'b1;
            byte_count <= byte_count + 32'(count_keep(beat_keep));
          end
        end
        S_FINAL: begin
          if (counting_q) cycle_count <= cycle_count + 32'd1;
          counting_q <= 1'b0;
        end
        default: ;
      endcase
    end
  end

endmodule : ctrl_fsm

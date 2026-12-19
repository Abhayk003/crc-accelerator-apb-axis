//-----------------------------------------------------------------------------
// apb_regs.sv
// APB3 slave + register file.
//   - 12 x 32-bit word-aligned registers, PADDR[5:0]
//   - zero wait states, except a DATA_IN write that arrives while the APB
//     holding register is still busy (only possible with DATA_W = 8): PREADY
//     is held low until the word can be accepted
//   - PSLVERR on: unmapped/misaligned address, write to CFG/POLY/INIT/XOROUT/
//     PKT_LEN while BUSY, write to DATA_IN when no APB-mode packet is
//     expecting data. Erroring writes have no effect. STATUS.ERR is set.
//   - CTRL.SRC_SEL is locked while BUSY; START is ignored while BUSY or when
//     ENABLE is 0 (ENABLE may be set in the same write as START).
//-----------------------------------------------------------------------------
module apb_regs
  import crc_accel_pkg::*;
#(
  parameter int DATA_W     = 32,
  parameter int FIFO_DEPTH = 8
) (
  input  logic        clk,
  input  logic        rst_n,
  // APB3 slave
  input  logic        psel,
  input  logic        penable,
  input  logic        pwrite,
  input  logic [5:0]  paddr,
  input  logic [31:0] pwdata,
  output logic [31:0] prdata,
  output logic        pready,
  output logic        pslverr,
  // control outputs
  output logic        ctrl_enable,
  output logic        ctrl_src_sel,
  output logic        ctrl_irq_en,
  output logic        start_pulse,
  output logic        soft_rst_pulse,
  output logic        cfg_algo,
  output logic [3:0]  cfg_preset,
  output crc_cfg_t    cfg_custom,
  output logic [31:0] pkt_len,
  output logic        dat_wr,
  output logic [31:0] dat_wdata,
  // status inputs
  input  logic        busy,
  input  logic        done_set,
  input  logic        fifo_empty,
  input  logic        fifo_full,
  input  logic [31:0] crc_result,
  input  logic [31:0] cycle_count,
  input  logic [31:0] byte_count,
  input  logic        apb_hold_free,
  input  logic        apb_data_ok,
  // interrupt
  output logic        irq
);

  logic        access;
  logic        addr_ok;
  logic        is_cfg_reg;
  logic        is_data_in;
  logic        err;
  logic        wr_ok;

  logic        done_q;
  logic        err_q;
  logic [1:0]  crc_w_q;
  logic        refin_q;
  logic        refout_q;
  logic [31:0] poly_q;
  logic [31:0] init_q;
  logic [31:0] xorout_q;

  // ---------------------------------------------------------------------------
  // Decode
  // ---------------------------------------------------------------------------
  assign access     = psel && penable;
  assign addr_ok    = (paddr[1:0] == 2'b00) && (paddr <= ADDR_LAST);
  assign is_data_in = (paddr == ADDR_DATA_IN);
  assign is_cfg_reg = (paddr == ADDR_CFG)    || (paddr == ADDR_POLY) ||
                      (paddr == ADDR_INIT)   || (paddr == ADDR_XOROUT) ||
                      (paddr == ADDR_PKT_LEN);

  // Wait state only for a legal DATA_IN write that cannot be taken yet
  assign pready  = !(access && pwrite && addr_ok && is_data_in &&
                     apb_data_ok && !apb_hold_free);

  assign err     = !addr_ok ||
                   (pwrite && is_cfg_reg && busy) ||
                   (pwrite && is_data_in && !apb_data_ok);

  assign pslverr = access && pready && err;
  assign wr_ok   = access && pready && pwrite && !err;

  assign dat_wr    = wr_ok && is_data_in;
  assign dat_wdata = pwdata;

  // ---------------------------------------------------------------------------
  // Registers
  // ---------------------------------------------------------------------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ctrl_enable    <= 1'b0;
      ctrl_src_sel   <= 1'b0;
      ctrl_irq_en    <= 1'b0;
      start_pulse    <= 1'b0;
      soft_rst_pulse <= 1'b0;
      cfg_algo       <= 1'b0;
      crc_w_q        <= CRCW_8;
      refin_q        <= 1'b0;
      refout_q       <= 1'b0;
      cfg_preset     <= PRESET_CUSTOM;
      poly_q         <= RST_POLY;
      init_q         <= RST_INIT;
      xorout_q       <= RST_XOROUT;
      pkt_len        <= '0;
      done_q         <= 1'b0;
      err_q          <= 1'b0;
    end else begin
      start_pulse    <= 1'b0;
      soft_rst_pulse <= 1'b0;

      if (wr_ok) begin
        case (paddr)
          ADDR_CTRL: begin
            ctrl_enable <= pwdata[0];
            ctrl_irq_en <= pwdata[4];
            if (!busy) ctrl_src_sel <= pwdata[3];
            if (pwdata[2])                            soft_rst_pulse <= 1'b1;
            else if (pwdata[1] && pwdata[0] && !busy) start_pulse    <= 1'b1;
          end
          ADDR_CFG: begin
            cfg_algo   <= pwdata[0];
            crc_w_q    <= pwdata[2:1];
            refin_q    <= pwdata[3];
            refout_q   <= pwdata[4];
            cfg_preset <= pwdata[8:5];
          end
          ADDR_POLY:    poly_q   <= pwdata;
          ADDR_INIT:    init_q   <= pwdata;
          ADDR_XOROUT:  xorout_q <= pwdata;
          ADDR_PKT_LEN: pkt_len  <= pwdata;
          default: ;   // DATA_IN handled by input_mux; RO registers ignore writes
        endcase
      end

      // STATUS.DONE: set by FINAL, cleared by W1C, START or soft reset
      if (done_set)
        done_q <= 1'b1;
      else if (soft_rst_pulse || start_pulse)
        done_q <= 1'b0;
      else if (wr_ok && (paddr == ADDR_STATUS) && pwdata[1])
        done_q <= 1'b0;

      // STATUS.ERR: set by any PSLVERR, cleared by W1C or soft reset
      if (pslverr)
        err_q <= 1'b1;
      else if (soft_rst_pulse)
        err_q <= 1'b0;
      else if (wr_ok && (paddr == ADDR_STATUS) && pwdata[4])
        err_q <= 1'b0;
    end
  end

  assign cfg_custom = '{crc_w:  crc_w_q,
                        refin:  refin_q,
                        refout: refout_q,
                        poly:   poly_q,
                        init:   init_q,
                        xorout: xorout_q};

  assign irq = ctrl_irq_en && done_q;

  // ---------------------------------------------------------------------------
  // Read mux
  // ---------------------------------------------------------------------------
  always_comb begin
    case (paddr)
      ADDR_CTRL:        prdata = {27'h0, ctrl_irq_en, ctrl_src_sel, 2'b00, ctrl_enable};
      ADDR_CFG:         prdata = {23'h0, cfg_preset, refout_q, refin_q, crc_w_q, cfg_algo};
      ADDR_POLY:        prdata = poly_q;
      ADDR_INIT:        prdata = init_q;
      ADDR_XOROUT:      prdata = xorout_q;
      ADDR_PKT_LEN:     prdata = pkt_len;
      ADDR_DATA_IN:     prdata = 32'h0;            // write-only
      ADDR_CRC_RESULT:  prdata = crc_result;
      ADDR_STATUS:      prdata = {27'h0, err_q, fifo_full, fifo_empty, done_q, busy};
      ADDR_CYCLE_COUNT: prdata = cycle_count;
      ADDR_BYTE_COUNT:  prdata = byte_count;
      ADDR_IP_INFO:     prdata = {8'h00, 8'(FIFO_DEPTH), 8'(DATA_W), IP_VERSION};
      default:          prdata = 32'h0;
    endcase
  end

endmodule : apb_regs

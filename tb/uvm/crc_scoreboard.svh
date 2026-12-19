//-----------------------------------------------------------------------------
// crc_scoreboard.svh
// Predicts every CRC/checksum result from bus traffic only:
//   - APB monitor : register writes (shadow config), DATA_IN bytes, START,
//                   SOFT_RST, and CRC_RESULT / BYTE_COUNT / CYCLE_COUNT reads
//   - AXIS monitor: complete stream packets (in acceptance order)
// On each CRC_RESULT read that follows a START, the packet bytes are fed to
// the DPI-C golden model and compared bit-exactly. BYTE_COUNT is compared
// with the packet length. Errored (PSLVERR) transfers change nothing.
//-----------------------------------------------------------------------------

// information sent to the coverage collector for each checked packet
class crc_pkt_info extends uvm_object;
  `uvm_object_utils(crc_pkt_info)
  bit          algo;
  bit [1:0]    crc_w;
  bit          refin;
  bit          refout;
  bit [3:0]    preset;
  bit          src_sel;        // 0 = APB, 1 = stream
  int unsigned len;
  int unsigned tail_bytes;     // len % beat size (0 = full last beat)
  bit          back_to_back;   // another stream packet was already queued
  bit          saw_fifo_full;  // FIFO_FULL observed during this packet
  function new(string name = "crc_pkt_info");
    super.new(name);
  endfunction
endclass : crc_pkt_info

class crc_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(crc_scoreboard)

  uvm_analysis_imp_apb  #(apb_item,  crc_scoreboard) apb_export;
  uvm_analysis_imp_axis #(axis_item, crc_scoreboard) axis_export;
  uvm_analysis_port     #(crc_pkt_info)             cov_ap;

  // shadow registers (reset values)
  bit [31:0] sh_cfg     = 32'h0;
  bit [31:0] sh_poly    = 32'h04C1_1DB7;
  bit [31:0] sh_init    = 32'hFFFF_FFFF;
  bit [31:0] sh_xorout  = 32'hFFFF_FFFF;
  bit [31:0] sh_pkt_len = 32'h0;
  bit        sh_src_sel = 1'b0;

  // packet in progress
  bit          pkt_pending;     // START seen, result not yet checked
  bit          pkt_src;         // mode of the pending packet
  bit [31:0]   pkt_cfg, pkt_poly, pkt_init, pkt_xorout;
  byte unsigned apb_bytes[$];
  int unsigned apb_remaining;
  axis_item    axis_q[$];       // completed stream packets, oldest first
  bit          fifo_full_seen;

  // last checked packet (for BYTE_COUNT / CYCLE_COUNT reads)
  bit          last_valid;
  int unsigned last_len;

  // statistics
  int unsigned n_checked, n_mismatch;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    apb_export  = new("apb_export", this);
    axis_export = new("axis_export", this);
    cov_ap      = new("cov_ap", this);
  endfunction

  // ---------------------------------------------------------------- AXIS
  virtual function void write_axis(axis_item t);
    axis_q.push_back(t);
  endfunction

  // ---------------------------------------------------------------- APB
  virtual function void write_apb(apb_item t);
    if (t.slverr) return;                 // rejected transfer: no effect
    if (t.write) begin
      case (t.addr)
        A_CTRL: begin
          // same priority as the RTL: SRC_SEL only when idle, SOFT_RST over START
          if (!pkt_running()) sh_src_sel = t.data[3];
          if (t.data[2])                                      flush();
          else if (t.data[1] && t.data[0] && !pkt_running()) start_packet();
        end
        A_CFG:     sh_cfg     = t.data;
        A_POLY:    sh_poly    = t.data;
        A_INIT:    sh_init    = t.data;
        A_XOROUT:  sh_xorout  = t.data;
        A_PKT_LEN: sh_pkt_len = t.data;
        A_DATA_IN: take_apb_word(t.data);
        default: ;
      endcase
    end else begin
      case (t.addr)
        A_CRC_RESULT: if (pkt_pending) check_result(t.rdata);
        A_STATUS:     if (t.rdata[3]) fifo_full_seen = 1'b1;
        A_BYTE_COUNT: if (last_valid) begin
                        if (t.rdata != last_len) begin
                          n_mismatch++;
                          `uvm_error("SB_BYTES", $sformatf("BYTE_COUNT=%0d expected %0d", t.rdata, last_len))
                        end
                      end
        A_CYCLE_COUNT: if (last_valid)
                        `uvm_info("SB_PERF", $sformatf("len=%0d  CYCLE_COUNT=%0d  (%.2f bits/cycle)",
                                  last_len, t.rdata, (t.rdata != 0) ? (8.0 * last_len) / t.rdata : 0.0), UVM_MEDIUM)
        default: ;
      endcase
    end
  endfunction

  // A packet is still being fed (DUT is busy): APB bytes outstanding, or a
  // stream packet started whose TLAST has not been accepted yet.
  function bit pkt_running();
    if (!pkt_pending) return 1'b0;
    if (!pkt_src)     return (apb_remaining != 0);
    return (axis_q.size() == 0);
  endfunction

  function void start_packet();
    pkt_pending    = 1'b1;
    pkt_src        = sh_src_sel;
    pkt_cfg        = sh_cfg;
    pkt_poly       = sh_poly;
    pkt_init       = sh_init;
    pkt_xorout     = sh_xorout;
    if (!pkt_src) begin
      apb_bytes.delete();
      apb_remaining = sh_pkt_len;
    end
  endfunction

  function void take_apb_word(bit [31:0] w);
    int n;
    if (!pkt_pending || pkt_src || apb_remaining == 0) begin
      `uvm_error("SB_APB", "DATA_IN write accepted without an APB packet expecting data")
      return;
    end
    n = (apb_remaining >= 4) ? 4 : apb_remaining;
    for (int b = 0; b < n; b++) apb_bytes.push_back(w[8*b +: 8]);
    apb_remaining -= n;
  endfunction

  function void flush();
    pkt_pending   = 1'b0;
    apb_bytes.delete();
    apb_remaining = 0;
    axis_q.delete();
    last_valid     = 1'b0;
    fifo_full_seen = 1'b0;
  endfunction

  function void check_result(bit [31:0] got);
    byte unsigned d[$];
    bit [31:0]    exp;
    crc_pkt_info  info;
    axis_item     pk;
    bit           b2b;

    if (pkt_src) begin
      if (axis_q.size() == 0) begin
        n_mismatch++;
        `uvm_error("SB_NOPKT", "CRC_RESULT read but no complete stream packet was observed")
        pkt_pending = 1'b0;
        return;
      end
      pk = axis_q.pop_front();
      foreach (pk.payload[i]) d.push_back(pk.payload[i]);
      b2b = (axis_q.size() != 0);
    end else begin
      if (apb_remaining != 0)
        `uvm_error("SB_APB", $sformatf("CRC_RESULT read with %0d APB bytes still outstanding", apb_remaining))
      d   = apb_bytes;
      b2b = 1'b0;
    end

    // golden model (DPI-C)
    crc_ref_init(pkt_cfg[0], pkt_cfg[8:5], pkt_cfg[2:1], pkt_poly, pkt_init,
                 pkt_cfg[3], pkt_cfg[4], pkt_xorout);
    foreach (d[i]) crc_ref_update(d[i]);
    exp = crc_ref_final();

    n_checked++;
    if (got !== exp) begin
      n_mismatch++;
      `uvm_error("SB_MISMATCH", $sformatf("%s len=%0d cfg=0x%03h poly=0x%08h init=0x%08h xorout=0x%08h : DUT=0x%08h REF=0x%08h",
                 pkt_src ? "AXIS" : "APB", d.size(), pkt_cfg[8:0], pkt_poly, pkt_init, pkt_xorout, got, exp))
    end else begin
      `uvm_info("SB_MATCH", $sformatf("%s len=%0d cfg=0x%03h result=0x%08h",
                pkt_src ? "AXIS" : "APB", d.size(), pkt_cfg[8:0], got), UVM_MEDIUM)
    end

    info               = crc_pkt_info::type_id::create("info");
    info.algo          = pkt_cfg[0];
    info.crc_w         = pkt_cfg[2:1];
    info.refin         = pkt_cfg[3];
    info.refout        = pkt_cfg[4];
    info.preset        = pkt_cfg[8:5];
    info.src_sel       = pkt_src;
    info.len           = d.size();
    info.tail_bytes    = d.size() % (pkt_src ? NB : 4);
    info.back_to_back  = b2b;
    info.saw_fifo_full = fifo_full_seen;
    cov_ap.write(info);

    last_valid     = 1'b1;
    last_len       = d.size();
    pkt_pending    = 1'b0;
    fifo_full_seen = 1'b0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    `uvm_info("SB_REPORT", $sformatf("packets checked: %0d   mismatches: %0d", n_checked, n_mismatch), UVM_NONE)
    if (pkt_pending)
      `uvm_warning("SB_REPORT", "a started packet was never checked (CRC_RESULT not read)")
  endfunction
endclass : crc_scoreboard

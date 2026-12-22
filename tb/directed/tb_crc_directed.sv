//-----------------------------------------------------------------------------
// tb_crc_directed.sv
// Self-checking directed testbench (plain SystemVerilog, no UVM).
// Quick bring-up / smoke test for the accelerator; runs on VCS (and on
// Verilator 5 with --timing). Has its own independent reference function.
//
// Defines: CRC_DATA_W (8/32/64, default 32), CRC_FIFO_DEPTH (default 8)
//
// Sections: reset values, known vectors, custom vectors, checksum, random
// packets (APB + stream), every TKEEP tail, backpressure, back-to-back,
// error responses, soft reset, performance table.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

`ifndef CRC_DATA_W
  `define CRC_DATA_W 32
`endif
`ifndef CRC_FIFO_DEPTH
  `define CRC_FIFO_DEPTH 8
`endif

module tb_crc_directed;

  localparam int DW = `CRC_DATA_W;
  localparam int NB = DW / 8;
  localparam int FD = `CRC_FIFO_DEPTH;

  // register offsets (independent copy of the spec)
  localparam bit [5:0] A_CTRL = 6'h00, A_CFG = 6'h04, A_POLY = 6'h08, A_INIT = 6'h0C,
                       A_XOROUT = 6'h10, A_PKT_LEN = 6'h14, A_DATA_IN = 6'h18,
                       A_CRC_RESULT = 6'h1C, A_STATUS = 6'h20, A_CYCLE_COUNT = 6'h24,
                       A_BYTE_COUNT = 6'h28, A_IP_INFO = 6'h2C;
  // CTRL values: ENABLE=bit0 START=bit1 SOFT_RST=bit2 SRC_SEL=bit3 IRQ_EN=bit4
  localparam bit [31:0] CTRL_APB_START  = 32'h13;
  localparam bit [31:0] CTRL_AXIS_START = 32'h1B;
  localparam bit [31:0] CTRL_AXIS_ARM   = 32'h19;   // enable + src_sel + irq_en, no start

  typedef byte unsigned bytes_t[];

  // ---------------- clock / reset ----------------
  logic clk = 1'b0;
  logic rst_n = 1'b0;
`ifndef CLK_HALF_NS
  `define CLK_HALF_NS 5
`endif
  always #(`CLK_HALF_NS) clk = ~clk;   // 100 MHz unless CLK_HALF_NS is set

  // ---------------- DUT signals ----------------
  logic          psel = 1'b0, penable = 1'b0, pwrite = 1'b0;
  logic [5:0]    paddr = '0;
  logic [31:0]   pwdata = '0;
  logic [31:0]   prdata;
  logic          pready, pslverr;
  logic          tvalid = 1'b0, tlast = 1'b0;
  logic [DW-1:0] tdata = '0;
  logic [NB-1:0] tkeep = '0;
  logic          tready;
  logic          irq;

`ifdef GLS
  crc_accelerator_top dut (   // post-route gate-level netlist (DATA_W = 32, FIFO_DEPTH = 8)
`else
  crc_accelerator_top #(.DATA_W(DW), .FIFO_DEPTH(FD)) dut (
`endif
    .clk(clk), .rst_n(rst_n),
    .psel(psel), .penable(penable), .pwrite(pwrite), .paddr(paddr), .pwdata(pwdata),
    .prdata(prdata), .pready(pready), .pslverr(pslverr),
    .s_axis_tvalid(tvalid), .s_axis_tready(tready), .s_axis_tdata(tdata),
    .s_axis_tkeep(tkeep), .s_axis_tlast(tlast),
    .irq(irq)
  );

  // ---------------- bookkeeping ----------------
  int errors = 0;
  int checks = 0;

  // current configuration (mirrors what was written to the DUT)
  bit        cur_algo;
  bit [1:0]  cur_wenc;
  bit        cur_refin, cur_refout;
  bit [3:0]  cur_preset;
  bit [31:0] cur_poly, cur_init, cur_xorout;

  task automatic check(input string what, input bit [31:0] got, input bit [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $display("[%0t] FAIL  %-40s got 0x%08h  exp 0x%08h", $time, what, got, exp);
    end
  endtask

  // ---------------- independent reference ----------------
  function automatic bit [31:0] reflect_n(input bit [31:0] v, input int n);
    bit [31:0] r = '0;
    for (int i = 0; i < n; i++) if (v[i]) r[n-1-i] = 1'b1;
    return r;
  endfunction

  function automatic bit [31:0] ref_calc(input bytes_t d);
    int        w;
    bit [31:0] poly, init, xorout, mask, top, crc, s;
    bit        refin, refout;
    if (cur_algo) begin                               // RFC 1071
      s = 0;
      foreach (d[i]) begin
        s += (i % 2 == 0) ? (32'(d[i]) << 8) : 32'(d[i]);
        if (s > 32'hFFFF) s = (s & 32'hFFFF) + (s >> 16);
      end
      while (s >> 16) s = (s & 32'hFFFF) + (s >> 16);
      return (~s) & 32'hFFFF;
    end
    case (cur_preset)
      4'd1: begin w = 8;  poly = 32'h07;       init = 32'h0;        refin = 0; refout = 0; xorout = 32'h0;        end
      4'd2: begin w = 16; poly = 32'h1021;     init = 32'hFFFF;     refin = 0; refout = 0; xorout = 32'h0;        end
      4'd3: begin w = 16; poly = 32'h8005;     init = 32'hFFFF;     refin = 1; refout = 1; xorout = 32'h0;        end
      4'd4: begin w = 32; poly = 32'h04C11DB7; init = 32'hFFFFFFFF; refin = 1; refout = 1; xorout = 32'hFFFFFFFF; end
      4'd5: begin w = 32; poly = 32'h1EDC6F41; init = 32'hFFFFFFFF; refin = 1; refout = 1; xorout = 32'hFFFFFFFF; end
      default: begin
        w = (cur_wenc == 2'd0) ? 8 : (cur_wenc == 2'd1) ? 16 : 32;
        poly = cur_poly; init = cur_init; refin = cur_refin; refout = cur_refout; xorout = cur_xorout;
      end
    endcase
    mask = (w == 32) ? 32'hFFFFFFFF : ((32'h1 << w) - 1);
    top  = 32'h1 << (w - 1);
    poly &= mask;
    crc  = init & mask;
    foreach (d[i]) begin
      crc ^= (refin ? reflect_n(32'(d[i]), 8) : 32'(d[i])) << (w - 8);
      for (int k = 0; k < 8; k++) crc = ((crc & top) != 0) ? ((crc << 1) ^ poly) : (crc << 1);
      crc &= mask;
    end
    if (refout) crc = reflect_n(crc, w);
    return (crc ^ xorout) & mask;
  endfunction

  // ---------------- APB master tasks ----------------
  // Call at a clock edge. Back-to-back calls give 2-cycle transfers.
  task automatic apb_write(input bit [5:0] a, input bit [31:0] d, output bit err);
    psel <= 1'b1; penable <= 1'b0; pwrite <= 1'b1; paddr <= a; pwdata <= d;
    @(posedge clk);
    penable <= 1'b1;
    @(posedge clk);
    while (pready !== 1'b1) @(posedge clk);
    err = pslverr;
    psel <= 1'b0; penable <= 1'b0; pwrite <= 1'b0;
  endtask

  task automatic apb_read(input bit [5:0] a, output bit [31:0] d, output bit err);
    psel <= 1'b1; penable <= 1'b0; pwrite <= 1'b0; paddr <= a;
    @(posedge clk);
    penable <= 1'b1;
    @(posedge clk);
    while (pready !== 1'b1) @(posedge clk);
    d   = prdata;
    err = pslverr;
    psel <= 1'b0; penable <= 1'b0;
  endtask

  task automatic wr(input bit [5:0] a, input bit [31:0] d);
    bit e;
    apb_write(a, d, e);
    if (e) begin errors++; $display("[%0t] FAIL  unexpected PSLVERR on write 0x%02h", $time, a); end
  endtask

  task automatic rd(input bit [5:0] a, output bit [31:0] d);
    bit e;
    apb_read(a, d, e);
    if (e) begin errors++; $display("[%0t] FAIL  unexpected PSLVERR on read 0x%02h", $time, a); end
  endtask

  // ---------------- AXI4-Stream master ----------------
  task automatic axis_send(input bytes_t d, input int idle_pct);
    int            idx, n;
    logic [DW-1:0] dv;
    logic [NB-1:0] kv;
    idx = 0;
    while (idx < d.size()) begin
      if (idle_pct > 0 && $urandom_range(0, 99) < idle_pct) begin
        tvalid <= 1'b0;
        @(posedge clk);
        continue;
      end
      n  = (d.size() - idx >= NB) ? NB : (d.size() - idx);
      dv = '0;
      kv = '0;
      for (int b = 0; b < n; b++) begin
        dv[8*b +: 8] = d[idx+b];
        kv[b]        = 1'b1;
      end
      tvalid <= 1'b1; tdata <= dv; tkeep <= kv; tlast <= (idx + n == d.size());
      @(posedge clk);
      while (tready !== 1'b1) @(posedge clk);
      idx += n;
    end
    tvalid <= 1'b0; tlast <= 1'b0;
  endtask

  // ---------------- helpers ----------------
  function automatic bytes_t rand_bytes(input int n);
    bytes_t d = new[n];
    foreach (d[i]) d[i] = $urandom_range(0, 255);
    return d;
  endfunction

  function automatic bytes_t str_bytes(input string s);
    bytes_t d = new[s.len()];
    foreach (d[i]) d[i] = s[i];
    return d;
  endfunction

  task automatic set_cfg(input bit algo, input bit [1:0] wenc, input bit refin, input bit refout,
                         input bit [3:0] preset, input bit [31:0] poly, input bit [31:0] init,
                         input bit [31:0] xorout);
    cur_algo = algo; cur_wenc = wenc; cur_refin = refin; cur_refout = refout;
    cur_preset = preset; cur_poly = poly; cur_init = init; cur_xorout = xorout;
    wr(A_POLY, poly);
    wr(A_INIT, init);
    wr(A_XOROUT, xorout);
    wr(A_CFG, {23'h0, preset, refout, refin, wenc, algo});
  endtask

  task automatic set_random_cfg();
    bit [3:0] p;
    p = ($urandom_range(0, 1) == 0) ? 4'd0 : 4'($urandom_range(1, 5));
    set_cfg(($urandom_range(0, 4) == 0), 2'($urandom_range(0, 3)), 1'($urandom_range(0, 1)),
            1'($urandom_range(0, 1)), p, $urandom() | 32'h1, $urandom(), $urandom());
  endtask

  task automatic wait_done();
    int t = 0;
    while (irq !== 1'b1) begin
      @(posedge clk);
      if (++t > 500000) begin
        $display("[%0t] FATAL timeout waiting for DONE", $time);
        $finish;
      end
    end
  endtask

  // read results, clear DONE
  task automatic get_results(output bit [31:0] crc, output bit [31:0] cyc, output bit [31:0] nbytes);
    rd(A_CRC_RESULT, crc);
    rd(A_BYTE_COUNT, nbytes);
    rd(A_CYCLE_COUNT, cyc);
    wr(A_STATUS, 32'h2);
  endtask

  task automatic run_apb(input bytes_t d, output bit [31:0] crc, output bit [31:0] cyc);
    bit [31:0] w, nbytes;
    wr(A_PKT_LEN, d.size());
    wr(A_CTRL, CTRL_APB_START);
    for (int i = 0; i < d.size(); i += 4) begin
      w = '0;
      for (int b = 0; b < 4; b++) if (i + b < d.size()) w[8*b +: 8] = d[i+b];
      wr(A_DATA_IN, w);
    end
    wait_done();
    get_results(crc, cyc, nbytes);
    check($sformatf("APB  BYTE_COUNT len=%0d", d.size()), nbytes, d.size());
  endtask

  task automatic run_axis(input bytes_t d, input int idle_pct, output bit [31:0] crc, output bit [31:0] cyc);
    bit [31:0] nbytes;
    wr(A_CTRL, CTRL_AXIS_START);
    fork
      axis_send(d, idle_pct);
      wait_done();
    join
    get_results(crc, cyc, nbytes);
    check($sformatf("AXIS BYTE_COUNT len=%0d", d.size()), nbytes, d.size());
  endtask

  // run in one mode and compare with the reference (and optionally a fixed value)
  task automatic run_check(input bit axis_mode, input bytes_t d, input int idle_pct,
                           input string tag, input bit use_fixed = 0, input bit [31:0] fixed = 0);
    bit [31:0] crc, cyc, exp;
    exp = ref_calc(d);
    if (axis_mode) run_axis(d, idle_pct, crc, cyc);
    else           run_apb(d, crc, cyc);
    check($sformatf("%s %s", axis_mode ? "AXIS" : "APB ", tag), crc, exp);
    if (use_fixed) check($sformatf("%s %s (catalogue)", axis_mode ? "AXIS" : "APB ", tag), crc, fixed);
  endtask

  // ---------------- test sections ----------------
  task automatic t_reset_values();
    bit [31:0] v;
    $display("--- reset values");
    rd(A_CTRL, v);        check("CTRL reset", v, 32'h0);
    rd(A_CFG, v);         check("CFG reset", v, 32'h0);
    rd(A_POLY, v);        check("POLY reset", v, 32'h04C11DB7);
    rd(A_INIT, v);        check("INIT reset", v, 32'hFFFFFFFF);
    rd(A_XOROUT, v);      check("XOROUT reset", v, 32'hFFFFFFFF);
    rd(A_PKT_LEN, v);     check("PKT_LEN reset", v, 32'h0);
    rd(A_DATA_IN, v);     check("DATA_IN reads 0", v, 32'h0);
    rd(A_CRC_RESULT, v);  check("CRC_RESULT reset", v, 32'h0);
    rd(A_STATUS, v);      check("STATUS reset (FIFO_EMPTY=1)", v, 32'h4);
    rd(A_CYCLE_COUNT, v); check("CYCLE_COUNT reset", v, 32'h0);
    rd(A_BYTE_COUNT, v);  check("BYTE_COUNT reset", v, 32'h0);
    rd(A_IP_INFO, v);     check("IP_INFO", v, {8'h00, 8'(FD), 8'(DW), 8'h01});
  endtask

  task automatic t_known_vectors();
    bytes_t    msg = str_bytes("123456789");
    bit [31:0] chk_val [1:5] = '{32'hF4, 32'h29B1, 32'h4B37, 32'hCBF43926, 32'hE3069283};
    $display("--- known vectors (\"123456789\")");
    for (int p = 1; p <= 5; p++) begin
      set_cfg(0, 0, 0, 0, 4'(p), 32'h0, 32'h0, 32'h0);
      for (int m = 0; m < 2; m++) run_check(m[0], msg, 0, $sformatf("preset %0d", p), 1, chk_val[p]);
    end
    // the same standards through the custom path
    set_cfg(0, 2'd2, 1, 1, 0, 32'h04C11DB7, 32'hFFFFFFFF, 32'hFFFFFFFF);
    for (int m = 0; m < 2; m++) run_check(m[0], msg, 0, "custom CRC-32", 1, 32'hCBF43926);
    set_cfg(0, 2'd1, 0, 0, 0, 32'h1021, 32'h0, 32'h0);
    for (int m = 0; m < 2; m++) run_check(m[0], msg, 0, "custom CRC-16/XMODEM", 1, 32'h31C3);
    set_cfg(0, 2'd0, 1, 1, 0, 32'h31, 32'h0, 32'h0);
    for (int m = 0; m < 2; m++) run_check(m[0], msg, 0, "custom CRC-8/MAXIM", 1, 32'hA1);
    set_cfg(0, 2'd2, 0, 0, 0, 32'h04C11DB7, 32'hFFFFFFFF, 32'hFFFFFFFF);
    for (int m = 0; m < 2; m++) run_check(m[0], msg, 0, "custom CRC-32/BZIP2", 1, 32'hFC891918);
  endtask

  task automatic t_checksum();
    bytes_t d;
    $display("--- checksum (RFC 1071)");
    set_cfg(1, 0, 0, 0, 0, 32'h0, 32'h0, 32'h0);
    d = new[8];
    d = '{8'h00, 8'h01, 8'hF2, 8'h03, 8'hF4, 8'hF5, 8'hF6, 8'hF7};
    for (int m = 0; m < 2; m++) run_check(m[0], d, 0, "RFC1071 example", 1, 32'h220D);
    for (int n = 1; n <= 20; n++)
      for (int m = 0; m < 2; m++) run_check(m[0], rand_bytes(n), 0, $sformatf("csum len=%0d", n));
    d = new[64]; foreach (d[i]) d[i] = 8'hFF;
    for (int m = 0; m < 2; m++) run_check(m[0], d, 0, "csum all-ones");
    d = new[63]; foreach (d[i]) d[i] = 8'h00;
    for (int m = 0; m < 2; m++) run_check(m[0], d, 0, "csum all-zeros (odd)");
  endtask

  task automatic t_random(input int n_pkts);
    $display("--- random packets (%0d per mode)", n_pkts);
    for (int i = 0; i < n_pkts; i++) begin
      set_random_cfg();
      run_check(0, rand_bytes($urandom_range(1, 300)), 0, $sformatf("random #%0d", i));
      run_check(1, rand_bytes($urandom_range(1, 600)), $urandom_range(0, 30), $sformatf("random #%0d", i));
    end
  endtask

  task automatic t_tails();
    $display("--- every TKEEP tail / APB word tail");
    set_cfg(0, 0, 0, 0, 4'd4, 0, 0, 0);
    for (int n = 1; n <= 3*NB + 5; n++) begin
      run_check(1, rand_bytes(n), 0, $sformatf("tail len=%0d", n));
      run_check(0, rand_bytes(n), 0, $sformatf("tail len=%0d", n));
    end
  endtask

  task automatic t_backpressure();
    bytes_t    d = rand_bytes(1500);
    bit [31:0] st, crc, cyc, nbytes, exp;
    $display("--- backpressure (FIFO fills before START)");
    set_cfg(0, 0, 0, 0, 4'd4, 0, 0, 0);
    exp = ref_calc(d);
    wr(A_CTRL, CTRL_AXIS_ARM);
    fork
      axis_send(d, 0);
      begin
        repeat (100) @(posedge clk);
        rd(A_STATUS, st);
        check("FIFO_FULL seen before START", st[3], 1'b1);
        wr(A_CTRL, CTRL_AXIS_START);
        wait_done();
      end
    join
    get_results(crc, cyc, nbytes);
    check("backpressure CRC", crc, exp);
    check("backpressure BYTE_COUNT", nbytes, 1500);
  endtask

  task automatic t_back_to_back(input int n_pkts);
    bytes_t    pk [];
    bit [31:0] crc, cyc, nbytes;
    $display("--- back-to-back stream packets (%0d)", n_pkts);
    set_cfg(0, 0, 0, 0, 4'd5, 0, 0, 0);
    pk = new[n_pkts];
    foreach (pk[i]) pk[i] = rand_bytes($urandom_range(1, 200));
    wr(A_CTRL, CTRL_AXIS_ARM);
    fork
      foreach (pk[i]) axis_send(pk[i], 0);
      begin
        for (int i = 0; i < n_pkts; i++) begin
          wr(A_CTRL, CTRL_AXIS_START);
          wait_done();
          get_results(crc, cyc, nbytes);
          check($sformatf("b2b #%0d CRC", i), crc, ref_calc(pk[i]));
          check($sformatf("b2b #%0d BYTE_COUNT", i), nbytes, pk[i].size());
        end
      end
    join
  endtask

  task automatic t_errors();
    bit        e;
    bit [31:0] v, crc, cyc, nbytes, w;
    bytes_t    d = rand_bytes(64);
    $display("--- error responses");
    apb_read(6'h30, v, e);  check("PSLVERR unmapped 0x30", e, 1);
    apb_read(6'h05, v, e);  check("PSLVERR misaligned 0x05", e, 1);
    apb_write(A_DATA_IN, 32'h1234, e); check("PSLVERR DATA_IN while idle", e, 1);
    rd(A_STATUS, v);        check("STATUS.ERR set", v[4], 1);
    wr(A_STATUS, 32'h10);
    rd(A_STATUS, v);        check("STATUS.ERR cleared (W1C)", v[4], 0);
    // config write while busy must be rejected and must not disturb the packet
    set_cfg(0, 0, 0, 0, 4'd4, 0, 0, 0);
    wr(A_PKT_LEN, d.size());
    wr(A_CTRL, CTRL_APB_START);
    for (int i = 0; i < d.size(); i += 4) begin
      w = {d[i+3], d[i+2], d[i+1], d[i]};
      wr(A_DATA_IN, w);
      if (i == 8) begin
        apb_write(A_CFG, 32'h0, e);       check("PSLVERR CFG write while busy", e, 1);
        apb_write(A_POLY, 32'h1234, e);   check("PSLVERR POLY write while busy", e, 1);
        apb_write(A_PKT_LEN, 32'h4, e);   check("PSLVERR PKT_LEN write while busy", e, 1);
      end
    end
    wait_done();
    get_results(crc, cyc, nbytes);
    check("CRC unaffected by rejected writes", crc, ref_calc(d));
    apb_write(A_DATA_IN, 32'h0, e); check("PSLVERR extra DATA_IN after packet", e, 1);
    wr(A_STATUS, 32'h10);
  endtask

  task automatic t_soft_reset();
    bit [31:0] v;
    bytes_t    d;
    $display("--- soft reset");
    set_cfg(0, 0, 0, 0, 4'd4, 0, 0, 0);
    // abort an APB packet half way
    wr(A_PKT_LEN, 64);
    wr(A_CTRL, CTRL_APB_START);
    for (int i = 0; i < 3; i++) wr(A_DATA_IN, $urandom());
    wr(A_CTRL, 32'h14);                    // SOFT_RST (+IRQ_EN), ENABLE=0
    rd(A_STATUS, v);  check("idle after soft reset", v[0], 0);
    rd(A_BYTE_COUNT, v); check("BYTE_COUNT cleared", v, 0);
    run_check(0, rand_bytes(100), 0, "packet after soft reset");
    // flush a stream packet sitting in the FIFO (never started)
    d = rand_bytes((FD * NB) / 2);
    wr(A_CTRL, CTRL_AXIS_ARM);
    axis_send(d, 0);
    rd(A_STATUS, v);  check("FIFO not empty before flush", v[2], 0);
    wr(A_CTRL, 32'h1D);                    // SOFT_RST, keep ENABLE/SRC_SEL/IRQ_EN
    rd(A_STATUS, v);  check("FIFO empty after flush", v[2], 1);
    run_check(1, rand_bytes(77), 0, "stream packet after flush");
  endtask

  task automatic t_perf();
    int        sizes [3] = '{64, 512, 1500};
    bit [31:0] crc, cyc;
    real       bpc;
    $display("--- performance (CRC-32, no idle cycles, assumed 100 MHz)");
    $display("    mode  DATA_W  bytes  cycles  bits/cycle  Gbps@100MHz");
    set_cfg(0, 0, 0, 0, 4'd4, 0, 0, 0);
    for (int m = 0; m < 2; m++) begin
      foreach (sizes[s]) begin
        bytes_t d = rand_bytes(sizes[s]);
        if (m == 0) run_apb(d, crc, cyc);
        else        run_axis(d, 0, crc, cyc);
        check($sformatf("perf %s %0dB CRC", m ? "AXIS" : "APB", sizes[s]), crc, ref_calc(d));
        bpc = (8.0 * sizes[s]) / cyc;
        $display("    %s  %6d  %5d  %6d  %10.2f  %11.2f", m ? "AXIS" : "APB ", DW, sizes[s], cyc, bpc, bpc * 0.1);
      end
    end
  endtask

  // ---------------- power workloads (switching activity for power analysis) ----------------
  // POWER_RUN = 1: CRC-32 stream packets back to back; 2: CRC-32 over APB; 0: idle (enabled, no data)
`ifdef POWER_RUN
  `ifndef POWER_PKTS
    `define POWER_PKTS 10
  `endif
  `ifdef VCS
  initial $set_gate_level_monitoring("rtl_on");
  `endif

  task automatic t_power(input int mode, input int n_pkts);
    bit [31:0] crc, cyc;
    bytes_t    d;
    time       t0;
    $display("--- power workload %0d: %0d x 1500-byte CRC-32 packets, clock period %0d ns",
             mode, n_pkts, 2 * `CLK_HALF_NS);
    set_cfg(0, 0, 0, 0, 4'd4, 0, 0, 0);
    if (mode == 0) wr(A_CTRL, CTRL_AXIS_ARM);
    t0 = $time;
  `ifdef VCS
    $set_toggle_region(tb_crc_directed.dut);
    $toggle_start();
  `endif
    if (mode == 0) repeat (n_pkts * 400) @(posedge clk);
    else begin
      for (int i = 0; i < n_pkts; i++) begin
        d = rand_bytes(1500);
        if (mode == 1) run_axis(d, 0, crc, cyc);
        else           run_apb(d, crc, cyc);
        check($sformatf("power packet %0d CRC", i), crc, ref_calc(d));
      end
    end
  `ifdef VCS
    $toggle_stop();
    if (mode == 1)      $toggle_report("saif_stream.saif", 1.0e-12, "tb_crc_directed.dut");
    else if (mode == 2) $toggle_report("saif_apb.saif",    1.0e-12, "tb_crc_directed.dut");
    else                $toggle_report("saif_idle.saif",   1.0e-12, "tb_crc_directed.dut");
  `endif
    $display("    activity window: %0t (%0d clock cycles)", $time - t0, ($time - t0) / (2 * `CLK_HALF_NS));
  endtask
`endif

  // ---------------- main ----------------
  initial begin
    $display("==== tb_crc_directed  DATA_W=%0d  FIFO_DEPTH=%0d ====", DW, FD);
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
    repeat (3) @(posedge clk);

`ifdef POWER_RUN
    t_power(`POWER_RUN, `POWER_PKTS);
`else
    t_reset_values();
    t_known_vectors();
    t_checksum();
    t_tails();
    t_random(30);
    t_backpressure();
    t_back_to_back(12);
    t_errors();
    t_soft_reset();
    t_perf();
`endif

    repeat (10) @(posedge clk);
    $display("==== %0d checks, %0d errors ====", checks, errors);
    if (errors == 0) $display("**** TEST PASSED ****");
    else             $display("**** TEST FAILED ****");
    $finish;
  end

  `ifdef DUMP_VCD
  initial begin
    $dumpfile("tb_crc_directed.vcd");
    $dumpvars(0, tb_crc_directed);
  end
  `endif
  `ifdef DUMP_FSDB
  initial begin
    $fsdbDumpfile("tb_crc_directed.fsdb");
    $fsdbDumpvars(0, tb_crc_directed);
  end
  `endif

endmodule : tb_crc_directed

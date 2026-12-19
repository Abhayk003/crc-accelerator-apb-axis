//-----------------------------------------------------------------------------
// crc_vseqs.svh - virtual sequences (one per test) + shared helper tasks
// The scoreboard checks every result against the DPI-C model; sequences add
// extra checks of their own (catalogue values, error responses, status bits).
//-----------------------------------------------------------------------------

class crc_base_vseq extends uvm_sequence #(uvm_sequence_item);
  `uvm_object_utils(crc_base_vseq)

  apb_sequencer  apb_sqr;
  axis_sequencer axis_sqr;
  crc_reg_block  regmodel;
  int unsigned   max_polls = 200000;

  function new(string name = "crc_base_vseq");
    super.new(name);
  endfunction

  // ---------------- raw APB access ----------------
  task apb_wr(input bit [5:0] addr, input bit [31:0] data, output bit err);
    apb_item it = apb_item::type_id::create("wr");
    start_item(it, -1, apb_sqr);
    it.write = 1'b1;
    it.addr  = addr;
    it.data  = data;
    finish_item(it);
    err = it.slverr;
  endtask

  task apb_rd(input bit [5:0] addr, output bit [31:0] data, output bit err);
    apb_item it = apb_item::type_id::create("rd");
    start_item(it, -1, apb_sqr);
    it.write = 1'b0;
    it.addr  = addr;
    it.data  = 32'h0;
    finish_item(it);
    data = it.rdata;
    err  = it.slverr;
  endtask

  task wr(input bit [5:0] addr, input bit [31:0] data);
    bit e;
    apb_wr(addr, data, e);
    if (e) `uvm_error("VSEQ", $sformatf("unexpected PSLVERR on write to 0x%02h", addr))
  endtask

  task rd(input bit [5:0] addr, output bit [31:0] data);
    bit e;
    apb_rd(addr, data, e);
    if (e) `uvm_error("VSEQ", $sformatf("unexpected PSLVERR on read of 0x%02h", addr))
  endtask

  task expect_err_wr(input bit [5:0] addr, input bit [31:0] data, input string what);
    bit e;
    apb_wr(addr, data, e);
    if (!e) `uvm_error("VSEQ", {"expected PSLVERR: ", what})
  endtask

  task expect_err_rd(input bit [5:0] addr, input string what);
    bit        e;
    bit [31:0] d;
    apb_rd(addr, d, e);
    if (!e) `uvm_error("VSEQ", {"expected PSLVERR: ", what})
  endtask

  function void expect_eq(string what, bit [31:0] got, bit [31:0] exp);
    if (got !== exp) `uvm_error("VSEQ", $sformatf("%s: got 0x%08h expected 0x%08h", what, got, exp))
  endfunction

  // ---------------- configuration ----------------
  task configure(input bit algo, input bit [1:0] wenc, input bit refin, input bit refout,
                 input bit [3:0] preset, input bit [31:0] poly, input bit [31:0] init,
                 input bit [31:0] xorout);
    wr(A_POLY, poly);
    wr(A_INIT, init);
    wr(A_XOROUT, xorout);
    wr(A_CFG, {23'h0, preset, refout, refin, wenc, algo});
  endtask

  task configure_preset(input bit [3:0] preset);
    configure(1'b0, 2'b00, 1'b0, 1'b0, preset, 32'h0, 32'h0, 32'h0);
  endtask

  task random_cfg();
    bit [3:0] p;
    p = ($urandom_range(0, 1) == 0) ? 4'd0 : 4'($urandom_range(1, 5));
    configure(($urandom_range(0, 4) == 0), 2'($urandom_range(0, 3)), 1'($urandom_range(0, 1)),
              1'($urandom_range(0, 1)), p, $urandom() | 32'h1, $urandom(), $urandom());
  endtask

  function bytes_t rand_bytes(int n);
    bytes_t d = new[n];
    foreach (d[i]) d[i] = $urandom_range(0, 255);
    return d;
  endfunction

  function bytes_t str_bytes(string s);
    bytes_t d = new[s.len()];
    foreach (d[i]) d[i] = s[i];
    return d;
  endfunction

  // ---------------- packet helpers ----------------
  task wait_done();
    bit [31:0]   st;
    int unsigned n = 0;
    do begin
      rd(A_STATUS, st);
      if (++n > max_polls) `uvm_fatal("VSEQ", "timeout waiting for STATUS.DONE")
    end while (st[1] == 1'b0);
  endtask

  // CRC_RESULT is read first: that read triggers the scoreboard check
  task read_results(output bit [31:0] crc, output bit [31:0] cycles);
    bit [31:0] nbytes;
    rd(A_CRC_RESULT, crc);
    rd(A_BYTE_COUNT, nbytes);
    rd(A_CYCLE_COUNT, cycles);
    wr(A_STATUS, 32'h2);                       // clear DONE (W1C)
  endtask

  task send_axis(input bytes_t d, input int unsigned idle_pct);
    axis_item it = axis_item::type_id::create("pkt");
    start_item(it, -1, axis_sqr);
    it.payload  = d;
    it.idle_pct = idle_pct;
    finish_item(it);
  endtask

  task run_apb(input bytes_t d, output bit [31:0] crc, output bit [31:0] cycles);
    bit [31:0] w;
    wr(A_PKT_LEN, d.size());
    wr(A_CTRL, CTRL_APB_START);
    for (int i = 0; i < d.size(); i += 4) begin
      w = '0;
      for (int b = 0; b < 4; b++) if (i + b < d.size()) w[8*b +: 8] = d[i+b];
      wr(A_DATA_IN, w);
    end
    wait_done();
    read_results(crc, cycles);
  endtask

  task run_axis(input bytes_t d, input int unsigned idle_pct,
                output bit [31:0] crc, output bit [31:0] cycles);
    wr(A_CTRL, CTRL_AXIS_START);
    fork
      send_axis(d, idle_pct);
      wait_done();
    join
    read_results(crc, cycles);
  endtask

  task run_mode(input bit axis_mode, input bytes_t d, input int unsigned idle_pct,
                output bit [31:0] crc);
    bit [31:0] cyc;
    if (axis_mode) run_axis(d, idle_pct, crc, cyc);
    else           run_apb(d, crc, cyc);
  endtask

  virtual task body();
  endtask
endclass : crc_base_vseq

//-----------------------------------------------------------------------------
class reg_reset_vseq extends crc_base_vseq;
  `uvm_object_utils(reg_reset_vseq)
  function new(string name = "reg_reset_vseq"); super.new(name); endfunction
  virtual task body();
    uvm_reg_hw_reset_seq s = uvm_reg_hw_reset_seq::type_id::create("hw_reset_seq");
    s.model = regmodel;
    s.start(null, this);
  endtask
endclass

//-----------------------------------------------------------------------------
class reg_rw_vseq extends crc_base_vseq;
  `uvm_object_utils(reg_rw_vseq)
  function new(string name = "reg_rw_vseq"); super.new(name); endfunction

  task wr_check(uvm_reg rg, uvm_reg_data_t v);
    uvm_status_e st;
    rg.write(st, v, .parent(this));
    if (st != UVM_IS_OK) `uvm_error("REG_RW", {"write failed: ", rg.get_name()})
    rg.mirror(st, UVM_CHECK, .parent(this));
  endtask

  virtual task body();
    uvm_status_e st;
    for (int i = 0; i < 20; i++) begin
      wr_check(regmodel.POLY,    $urandom());
      wr_check(regmodel.INIT,    $urandom());
      wr_check(regmodel.XOROUT,  $urandom());
      wr_check(regmodel.PKT_LEN, $urandom());
      wr_check(regmodel.CFG,     $urandom() & 32'h1FF);
      wr_check(regmodel.CTRL,    $urandom() & 32'h19);   // ENABLE, SRC_SEL, IRQ_EN only
    end
    wr_check(regmodel.CTRL, 32'h0);
    // read-only registers must ignore writes (raw writes bypass the RAL mirror)
    wr(A_CRC_RESULT,  32'hFFFF_FFFF);
    wr(A_CYCLE_COUNT, 32'hFFFF_FFFF);
    wr(A_BYTE_COUNT,  32'hFFFF_FFFF);
    wr(A_IP_INFO,     32'hFFFF_FFFF);
    regmodel.CRC_RESULT.mirror(st, UVM_CHECK, .parent(this));
    regmodel.CYCLE_COUNT.mirror(st, UVM_CHECK, .parent(this));
    regmodel.BYTE_COUNT.mirror(st, UVM_CHECK, .parent(this));
    regmodel.IP_INFO.mirror(st, UVM_CHECK, .parent(this));
    regmodel.STATUS.mirror(st, UVM_CHECK, .parent(this));
  endtask
endclass

//-----------------------------------------------------------------------------
class known_vector_vseq extends crc_base_vseq;
  `uvm_object_utils(known_vector_vseq)
  function new(string name = "known_vector_vseq"); super.new(name); endfunction

  task run_both(string tag, bit [31:0] exp);
    bit [31:0] crc;
    bytes_t    msg = str_bytes("123456789");
    for (int m = 0; m < 2; m++) begin
      run_mode(m[0], msg, 0, crc);
      expect_eq($sformatf("%s %s", tag, m ? "AXIS" : "APB"), crc, exp);
    end
  endtask

  virtual task body();
    configure_preset(4'd1); run_both("CRC-8/SMBUS",        32'hF4);
    configure_preset(4'd2); run_both("CRC-16/CCITT-FALSE", 32'h29B1);
    configure_preset(4'd3); run_both("CRC-16/MODBUS",      32'h4B37);
    configure_preset(4'd4); run_both("CRC-32",             32'hCBF43926);
    configure_preset(4'd5); run_both("CRC-32C",            32'hE3069283);
    configure(0, 2'd2, 1, 1, 0, 32'h04C11DB7, 32'hFFFFFFFF, 32'hFFFFFFFF); run_both("custom CRC-32",        32'hCBF43926);
    configure(0, 2'd2, 0, 0, 0, 32'h04C11DB7, 32'hFFFFFFFF, 32'hFFFFFFFF); run_both("custom CRC-32/BZIP2",  32'hFC891918);
    configure(0, 2'd1, 0, 0, 0, 32'h00001021, 32'h0,        32'h0);        run_both("custom CRC-16/XMODEM", 32'h31C3);
    configure(0, 2'd0, 1, 1, 0, 32'h00000031, 32'h0,        32'h0);        run_both("custom CRC-8/MAXIM",   32'hA1);
  endtask
endclass

//-----------------------------------------------------------------------------
class preset_sweep_vseq extends crc_base_vseq;
  `uvm_object_utils(preset_sweep_vseq)
  function new(string name = "preset_sweep_vseq"); super.new(name); endfunction
  virtual task body();
    bit [31:0] crc;
    for (int p = 1; p <= 5; p++) begin
      configure_preset(4'(p));
      repeat (3) for (int m = 0; m < 2; m++) run_mode(m[0], rand_bytes($urandom_range(1, 256)), 0, crc);
    end
    for (int w = 0; w < 4; w++)
      for (int ri = 0; ri < 2; ri++)
        for (int ro = 0; ro < 2; ro++) begin
          configure(0, 2'(w), ri[0], ro[0], 0, $urandom() | 32'h1, $urandom(), $urandom());
          repeat (2) for (int m = 0; m < 2; m++) run_mode(m[0], rand_bytes($urandom_range(1, 256)), 0, crc);
        end
  endtask
endclass

//-----------------------------------------------------------------------------
class checksum_vseq extends crc_base_vseq;
  `uvm_object_utils(checksum_vseq)
  function new(string name = "checksum_vseq"); super.new(name); endfunction
  virtual task body();
    bit [31:0] crc;
    bytes_t    d;
    configure(1, 0, 0, 0, 0, 0, 0, 0);
    d = '{8'h00, 8'h01, 8'hF2, 8'h03, 8'hF4, 8'hF5, 8'hF6, 8'hF7};
    for (int m = 0; m < 2; m++) begin
      run_mode(m[0], d, 0, crc);
      expect_eq("RFC1071 example", crc, 32'h220D);
    end
    for (int n = 1; n <= 24; n++)
      for (int m = 0; m < 2; m++) run_mode(m[0], rand_bytes(n), 0, crc);
    d = new[1500]; foreach (d[i]) d[i] = 8'hFF;
    for (int m = 0; m < 2; m++) run_mode(m[0], d, 0, crc);
    d = new[63];   foreach (d[i]) d[i] = 8'h00;
    for (int m = 0; m < 2; m++) run_mode(m[0], d, 0, crc);
    repeat (10) for (int m = 0; m < 2; m++) run_mode(m[0], rand_bytes($urandom_range(1, 2048)), 10, crc);
  endtask
endclass

//-----------------------------------------------------------------------------
class apb_random_vseq extends crc_base_vseq;
  `uvm_object_utils(apb_random_vseq)
  function new(string name = "apb_random_vseq"); super.new(name); endfunction
  virtual task body();
    bit [31:0] crc;
    configure_preset(4);
    run_mode(0, rand_bytes(0), 0, crc);   // PKT_LEN = 0 : FSM LOAD -> FINAL
    repeat (40) begin
      random_cfg();
      run_mode(0, rand_bytes($urandom_range(1, 1024)), 0, crc);
    end
  endtask
endclass

//-----------------------------------------------------------------------------
class axis_random_vseq extends crc_base_vseq;
  `uvm_object_utils(axis_random_vseq)
  function new(string name = "axis_random_vseq"); super.new(name); endfunction
  virtual task body();
    bit [31:0] crc;
    configure_preset(4'd4);
    for (int n = 1; n <= 3*NB + 2; n++) run_mode(1, rand_bytes(n), 0, crc);   // every TKEEP tail
    repeat (60) begin
      random_cfg();
      run_mode(1, rand_bytes($urandom_range(1, 2048)), $urandom_range(0, 30), crc);
    end
  endtask
endclass

//-----------------------------------------------------------------------------
class backpressure_vseq extends crc_base_vseq;
  `uvm_object_utils(backpressure_vseq)
  function new(string name = "backpressure_vseq"); super.new(name); endfunction
  virtual task body();
    bit [31:0] st, crc, cyc;
    bit        seen;
    for (int k = 0; k < 4; k++) begin
      random_cfg();
      wr(A_CTRL, CTRL_AXIS_ARM);            // stream accepted into FIFO, no START yet
      fork
        send_axis(rand_bytes($urandom_range(FIFO_DEPTH * NB + 1, 2048)), 0);
        begin
          seen = 1'b0;
          for (int i = 0; i < 200 && !seen; i++) begin
            rd(A_STATUS, st);
            seen = st[3];
          end
          if (!seen) `uvm_error("BP", "FIFO_FULL never observed before START")
          wr(A_CTRL, CTRL_AXIS_START);
          wait_done();
        end
      join
      read_results(crc, cyc);
    end
    // random idle cycles on the stream
    repeat (10) begin
      random_cfg();
      run_mode(1, rand_bytes($urandom_range(1, 1024)), $urandom_range(20, 60), crc);
    end
  endtask
endclass

//-----------------------------------------------------------------------------
class back_to_back_vseq extends crc_base_vseq;
  `uvm_object_utils(back_to_back_vseq)
  function new(string name = "back_to_back_vseq"); super.new(name); endfunction
  virtual task body();
    bytes_t    pk [20];
    bit [31:0] crc, cyc;
    foreach (pk[i]) pk[i] = rand_bytes($urandom_range(1, 300));
    configure_preset(4'($urandom_range(1, 5)));
    wr(A_CTRL, CTRL_AXIS_ARM);
    fork
      foreach (pk[i]) send_axis(pk[i], 0);      // no gaps between packets
      for (int i = 0; i < 20; i++) begin
        wr(A_CTRL, CTRL_AXIS_START);
        wait_done();
        read_results(crc, cyc);
      end
    join
    // consecutive APB packets
    repeat (10) run_mode(0, rand_bytes($urandom_range(1, 200)), 0, crc);
  endtask
endclass

//-----------------------------------------------------------------------------
class error_vseq extends crc_base_vseq;
  `uvm_object_utils(error_vseq)
  function new(string name = "error_vseq"); super.new(name); endfunction
  virtual task body();
    bit [31:0] v, crc, cyc, w;
    bytes_t    d = rand_bytes(64);

    expect_err_rd(6'h30, "read unmapped 0x30");
    expect_err_wr(6'h3C, 32'h0, "write unmapped 0x3C");
    expect_err_rd(6'h05, "read misaligned 0x05");
    expect_err_wr(6'h0A, 32'h0, "write misaligned 0x0A");
    expect_err_wr(A_DATA_IN, 32'h1234, "DATA_IN while idle");
    rd(A_STATUS, v);  expect_eq("STATUS.ERR set", v[4], 1);
    wr(A_STATUS, 32'h10);
    rd(A_STATUS, v);  expect_eq("STATUS.ERR cleared by W1C", v[4], 0);

    // configuration writes while busy are rejected and leave the packet intact
    configure_preset(4'd4);
    wr(A_PKT_LEN, d.size());
    wr(A_CTRL, CTRL_APB_START);
    for (int i = 0; i < d.size(); i += 4) begin
      w = {d[i+3], d[i+2], d[i+1], d[i]};
      wr(A_DATA_IN, w);
      if (i == 8) begin
        expect_err_wr(A_CFG,     32'h0,       "CFG while busy");
        expect_err_wr(A_POLY,    32'h1234,    "POLY while busy");
        expect_err_wr(A_INIT,    32'h0,       "INIT while busy");
        expect_err_wr(A_XOROUT,  32'h0,       "XOROUT while busy");
        expect_err_wr(A_PKT_LEN, 32'h4,       "PKT_LEN while busy");
        wr(A_CTRL, 32'h19);                   // try to switch SRC_SEL while busy
        rd(A_CTRL, v);  expect_eq("SRC_SEL locked while busy", v[3], 0);
      end
    end
    wait_done();
    read_results(crc, cyc);                   // scoreboard checks the CRC
    expect_err_wr(A_DATA_IN, 32'h0, "extra DATA_IN after packet end");
    wr(A_STATUS, 32'h10);
  endtask
endclass

//-----------------------------------------------------------------------------
class soft_reset_vseq extends crc_base_vseq;
  `uvm_object_utils(soft_reset_vseq)
  function new(string name = "soft_reset_vseq"); super.new(name); endfunction
  virtual task body();
    bit [31:0] v, crc;
    configure_preset(4'd4);
    // abort an APB packet half way
    wr(A_PKT_LEN, 64);
    wr(A_CTRL, CTRL_APB_START);
    repeat (3) wr(A_DATA_IN, $urandom());
    wr(A_CTRL, 32'h14);                       // SOFT_RST
    rd(A_STATUS, v);     expect_eq("BUSY cleared by soft reset", v[0], 0);
    rd(A_BYTE_COUNT, v); expect_eq("BYTE_COUNT cleared by soft reset", v, 0);
    run_mode(0, rand_bytes(100), 0, crc);
    // flush a stream packet waiting in the FIFO
    wr(A_CTRL, CTRL_AXIS_ARM);
    send_axis(rand_bytes((FIFO_DEPTH * NB) / 2), 0);
    rd(A_STATUS, v);     expect_eq("FIFO holds data before flush", v[2], 0);
    wr(A_CTRL, 32'h1D);                       // SOFT_RST, keep ENABLE/SRC_SEL/IRQ_EN
    rd(A_STATUS, v);     expect_eq("FIFO empty after soft reset", v[2], 1);
    run_mode(1, rand_bytes(77), 0, crc);
  endtask
endclass

//-----------------------------------------------------------------------------
class perf_vseq extends crc_base_vseq;
  `uvm_object_utils(perf_vseq)
  function new(string name = "perf_vseq"); super.new(name); endfunction
  virtual task body();
    int        sizes [3] = '{64, 512, 1500};
    bit [31:0] crc, cyc;
    real       bpc;
    string     tbl;
    configure_preset(4'd4);
    tbl = $sformatf("\n  Performance, CRC-32, DATA_W=%0d, FIFO_DEPTH=%0d, no idle cycles (Gbps assumes 100 MHz)\n", DW, FIFO_DEPTH);
    tbl = {tbl, "  mode   bytes   cycles   bits/cycle   Gbps@100MHz\n"};
    for (int m = 0; m < 2; m++) begin
      foreach (sizes[s]) begin
        if (m == 0) run_apb(rand_bytes(sizes[s]), crc, cyc);
        else        run_axis(rand_bytes(sizes[s]), 0, crc, cyc);
        bpc = (8.0 * sizes[s]) / cyc;
        tbl = {tbl, $sformatf("  %s  %6d  %7d   %10.2f   %11.2f\n", m ? "AXIS" : "APB ", sizes[s], cyc, bpc, bpc * 0.1)};
      end
    end
    `uvm_info("PERF", tbl, UVM_NONE)
  endtask
endclass

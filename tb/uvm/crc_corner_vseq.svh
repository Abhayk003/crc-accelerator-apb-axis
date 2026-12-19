class corner_case_vseq extends crc_base_vseq;
  `uvm_object_utils(corner_case_vseq)
  function new(string name = "corner_case_vseq");
    super.new(name);
  endfunction
  virtual task body();
    bit [31:0] v, crc, cyc, w;
    bytes_t    d;
    configure_preset(4'd4);
    // 1. START with ENABLE = 0 is ignored
    wr(A_PKT_LEN, 16);
    wr(A_CTRL, 32'h02);
    rd(A_STATUS, v);
    expect_eq("START ignored when ENABLE = 0", v[0], 0);
    expect_err_wr(A_DATA_IN, 32'h0, "DATA_IN after an ignored START");
    wr(A_STATUS, 32'h10);
    // 2. DONE with IRQ_EN = 0, config read and second START while busy
    d = rand_bytes(32);
    wr(A_PKT_LEN, d.size());
    wr(A_CTRL, 32'h03);
    for (int i = 0; i < d.size(); i += 4) begin
      w = {d[i+3], d[i+2], d[i+1], d[i]};
      wr(A_DATA_IN, w);
      if (i == 8) begin
        rd(A_CFG, v);
        expect_eq("CFG readable while busy", v[8:5], 4'd4);
        wr(A_CTRL, 32'h03);
      end
    end
    wait_done();
    rd(A_CTRL, v);
    expect_eq("IRQ_EN stayed 0", v[4], 0);
    read_results(crc, cyc);
    // 3. stream data waiting in the FIFO is not consumed by an APB packet
    wr(A_CTRL, CTRL_AXIS_ARM);
    send_axis(rand_bytes((FIFO_DEPTH * NB) / 2), 0);
    wr(A_CTRL, 32'h11);
    run_mode(0, rand_bytes(40), 0, crc);
    rd(A_STATUS, v);
    expect_eq("stream data still waiting in FIFO", v[2], 0);
    wr(A_CTRL, 32'h14);
    rd(A_STATUS, v);
    expect_eq("FIFO empty after soft reset", v[2], 1);
  endtask
endclass : corner_case_vseq

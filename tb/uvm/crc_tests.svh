//-----------------------------------------------------------------------------
// crc_tests.svh - UVM tests. Select with +UVM_TESTNAME=<name>
//-----------------------------------------------------------------------------
class crc_base_test extends uvm_test;
  `uvm_component_utils(crc_base_test)

  crc_env        env;
  virtual apb_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    env = crc_env::type_id::create("env", this);
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb_vif", vif))
      `uvm_fatal("NOVIF", "apb_vif not found in config DB")
  endfunction

  // each test returns its virtual sequence
  virtual function crc_base_vseq create_vseq();
    return null;
  endfunction

  virtual task run_phase(uvm_phase phase);
    crc_base_vseq vs;
    phase.raise_objection(this);
    wait (vif.rst_n === 1'b1);
    repeat (5) @(posedge vif.clk);
    vs = create_vseq();
    if (vs == null) `uvm_fatal("TEST", "no virtual sequence for this test")
    vs.apb_sqr  = env.apb_agt.sqr;
    vs.axis_sqr = env.axis_agt.sqr;
    vs.regmodel = env.regmodel;
    vs.start(null);
    repeat (50) @(posedge vif.clk);
    phase.drop_objection(this);
  endtask

  virtual function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n_err = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n_err == 0) `uvm_info("RESULT", "**** TEST PASSED ****", UVM_NONE)
    else            `uvm_info("RESULT", $sformatf("**** TEST FAILED (%0d errors) ****", n_err), UVM_NONE)
  endfunction
endclass : crc_base_test

`define CRC_DEFINE_TEST(TNAME, VSEQ)                                   \
class TNAME extends crc_base_test;                                     \
  `uvm_component_utils(TNAME)                                          \
  function new(string name, uvm_component parent);                     \
    super.new(name, parent);                                           \
  endfunction                                                          \
  virtual function crc_base_vseq create_vseq();                        \
    VSEQ v = VSEQ::type_id::create("vseq");                            \
    return v;                                                          \
  endfunction                                                          \
endclass

`CRC_DEFINE_TEST(reg_reset_test,        reg_reset_vseq)
`CRC_DEFINE_TEST(reg_rw_test,           reg_rw_vseq)
`CRC_DEFINE_TEST(known_vector_test,     known_vector_vseq)
`CRC_DEFINE_TEST(preset_sweep_test,     preset_sweep_vseq)
`CRC_DEFINE_TEST(checksum_test,         checksum_vseq)
`CRC_DEFINE_TEST(apb_mode_random_test,  apb_random_vseq)
`CRC_DEFINE_TEST(axis_mode_random_test, axis_random_vseq)
`CRC_DEFINE_TEST(backpressure_test,     backpressure_vseq)
`CRC_DEFINE_TEST(back_to_back_test,     back_to_back_vseq)
`CRC_DEFINE_TEST(error_test,            error_vseq)
`CRC_DEFINE_TEST(soft_reset_test,       soft_reset_vseq)
`CRC_DEFINE_TEST(perf_test,             perf_vseq)
`CRC_DEFINE_TEST(corner_case_test,      corner_case_vseq)

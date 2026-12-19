//-----------------------------------------------------------------------------
// crc_env.svh - environment: agents, register model, scoreboard, coverage
//-----------------------------------------------------------------------------
class crc_env extends uvm_env;
  `uvm_component_utils(crc_env)

  apb_agent       apb_agt;
  axis_agent      axis_agt;
  crc_reg_block   regmodel;
  crc_reg_adapter adapter;
  crc_scoreboard  sb;
  crc_coverage    cov;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    apb_agt  = apb_agent::type_id::create("apb_agt", this);
    axis_agt = axis_agent::type_id::create("axis_agt", this);
    sb       = crc_scoreboard::type_id::create("sb", this);
    cov      = crc_coverage::type_id::create("cov", this);
    regmodel = crc_reg_block::type_id::create("regmodel");
    regmodel.build();
    regmodel.reset();
    adapter  = crc_reg_adapter::type_id::create("adapter");
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    regmodel.default_map.set_sequencer(apb_agt.sqr, adapter);
    regmodel.default_map.set_auto_predict(1);
    apb_agt.mon.ap.connect(sb.apb_export);
    apb_agt.mon.ap.connect(cov.reg_export);
    axis_agt.mon.ap.connect(sb.axis_export);
    sb.cov_ap.connect(cov.analysis_export);
  endfunction
endclass : crc_env

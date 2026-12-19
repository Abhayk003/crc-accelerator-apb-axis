//-----------------------------------------------------------------------------
// axis_agent.svh - AXI4-Stream master agent (one item = one packet)
//-----------------------------------------------------------------------------

class axis_item extends uvm_sequence_item;
  rand byte unsigned payload[];
  rand int unsigned  idle_pct;    // % chance of an idle cycle before each beat

  constraint c_len  { payload.size() inside {[1:2048]}; }
  constraint c_idle { idle_pct inside {[0:30]}; }

  `uvm_object_utils_begin(axis_item)
    `uvm_field_array_int(payload, UVM_ALL_ON | UVM_HEX | UVM_NOPRINT)
    `uvm_field_int(idle_pct, UVM_ALL_ON)
  `uvm_object_utils_end

  function new(string name = "axis_item");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return $sformatf("packet len=%0d idle_pct=%0d", payload.size(), idle_pct);
  endfunction
endclass : axis_item

typedef uvm_sequencer #(axis_item) axis_sequencer;

//-----------------------------------------------------------------------------
class axis_driver extends uvm_driver #(axis_item);
  `uvm_component_utils(axis_driver)

  virtual axis_if #(DW) vif;
  realtime              last_edge = -1;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual axis_if #(DW))::get(this, "", "axis_vif", vif))
      `uvm_fatal("NOVIF", "axis_vif not found in config DB")
  endfunction

  task tick();
    @(vif.drv_cb);
    last_edge = $realtime;
  endtask

  virtual task run_phase(uvm_phase phase);
    vif.tvalid <= 1'b0;
    vif.tdata  <= '0;
    vif.tkeep  <= '0;
    vif.tlast  <= 1'b0;
    wait (vif.rst_n === 1'b1);
    tick();
    forever begin
      seq_item_port.get_next_item(req);
      drive(req);
      seq_item_port.item_done();
    end
  endtask

  task drive(axis_item it);
    int            idx, n;
    bit [DW-1:0]   d;
    bit [NB-1:0]   k;
    if ($realtime != last_edge) tick();
    idx = 0;
    while (idx < it.payload.size()) begin
      if (it.idle_pct > 0 && $urandom_range(0, 99) < it.idle_pct) begin
        vif.drv_cb.tvalid <= 1'b0;
        tick();
        continue;
      end
      n = (it.payload.size() - idx >= NB) ? NB : (it.payload.size() - idx);
      d = '0;
      k = '0;
      for (int b = 0; b < n; b++) begin
        d[8*b +: 8] = it.payload[idx+b];
        k[b]        = 1'b1;
      end
      vif.drv_cb.tvalid <= 1'b1;
      vif.drv_cb.tdata  <= d;
      vif.drv_cb.tkeep  <= k;
      vif.drv_cb.tlast  <= (idx + n == it.payload.size());
      tick();
      while (vif.drv_cb.tready !== 1'b1) tick();
      idx += n;
    end
    vif.drv_cb.tvalid <= 1'b0;
    vif.drv_cb.tlast  <= 1'b0;
    `uvm_info("AXIS_DRV", {"sent ", it.convert2string()}, UVM_HIGH)
  endtask
endclass : axis_driver

//-----------------------------------------------------------------------------
// Rebuilds packets from accepted beats (TVALID && TREADY), one item per TLAST
class axis_monitor extends uvm_monitor;
  `uvm_component_utils(axis_monitor)

  virtual axis_if #(DW)          vif;
  uvm_analysis_port #(axis_item) ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual axis_if #(DW))::get(this, "", "axis_vif", vif))
      `uvm_fatal("NOVIF", "axis_vif not found in config DB")
  endfunction

  virtual task run_phase(uvm_phase phase);
    byte unsigned q[$];
    axis_item     it;
    forever begin
      @(vif.mon_cb);
      if (vif.rst_n !== 1'b1) begin
        q.delete();
      end else if (vif.mon_cb.tvalid && vif.mon_cb.tready) begin
        for (int b = 0; b < NB; b++)
          if (vif.mon_cb.tkeep[b]) q.push_back(vif.mon_cb.tdata[8*b +: 8]);
        if (vif.mon_cb.tlast) begin
          it         = axis_item::type_id::create("axis_mon_item");
          it.payload = new[q.size()];
          foreach (q[i]) it.payload[i] = q[i];
          it.idle_pct = 0;
          `uvm_info("AXIS_MON", {"observed ", it.convert2string()}, UVM_HIGH)
          ap.write(it);
          q.delete();
        end
      end
    end
  endtask
endclass : axis_monitor

//-----------------------------------------------------------------------------
class axis_agent extends uvm_agent;
  `uvm_component_utils(axis_agent)

  axis_sequencer sqr;
  axis_driver    drv;
  axis_monitor   mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr = axis_sequencer::type_id::create("sqr", this);
    drv = axis_driver::type_id::create("drv", this);
    mon = axis_monitor::type_id::create("mon", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass : axis_agent

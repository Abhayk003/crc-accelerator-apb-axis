//-----------------------------------------------------------------------------
// apb_agent.svh - APB3 master agent: item, sequencer, driver, monitor, agent
//-----------------------------------------------------------------------------

class apb_item extends uvm_sequence_item;
  rand bit        write;
  rand bit [5:0]  addr;
  rand bit [31:0] data;     // write data
  bit      [31:0] rdata;    // read data (filled by driver / monitor)
  bit             slverr;   // PSLVERR (filled by driver / monitor)

  `uvm_object_utils_begin(apb_item)
    `uvm_field_int(write,  UVM_ALL_ON)
    `uvm_field_int(addr,   UVM_ALL_ON | UVM_HEX)
    `uvm_field_int(data,   UVM_ALL_ON | UVM_HEX)
    `uvm_field_int(rdata,  UVM_ALL_ON | UVM_HEX)
    `uvm_field_int(slverr, UVM_ALL_ON)
  `uvm_object_utils_end

  function new(string name = "apb_item");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return $sformatf("%s addr=0x%02h wdata=0x%08h rdata=0x%08h slverr=%0b",
                     write ? "WR" : "RD", addr, data, rdata, slverr);
  endfunction
endclass : apb_item

typedef uvm_sequencer #(apb_item) apb_sequencer;

//-----------------------------------------------------------------------------
class apb_driver extends uvm_driver #(apb_item);
  `uvm_component_utils(apb_driver)

  virtual apb_if vif;
  realtime       last_edge = -1;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb_vif", vif))
      `uvm_fatal("NOVIF", "apb_vif not found in config DB")
  endfunction

  // wait for the next clock edge and remember when it happened
  task tick();
    @(vif.drv_cb);
    last_edge = $realtime;
  endtask

  virtual task run_phase(uvm_phase phase);
    vif.psel    <= 1'b0;
    vif.penable <= 1'b0;
    vif.pwrite  <= 1'b0;
    vif.paddr   <= '0;
    vif.pwdata  <= '0;
    wait (vif.rst_n === 1'b1);
    tick();
    forever begin
      seq_item_port.get_next_item(req);
      drive(req);
      seq_item_port.item_done();
    end
  endtask

  // One transfer: setup phase + access phase (+ wait states).
  // If called in the same time step as the previous edge the setup phase
  // starts at that edge, so consecutive items give 2-cycle transfers.
  task drive(apb_item it);
    if ($realtime != last_edge) tick();
    vif.drv_cb.psel    <= 1'b1;
    vif.drv_cb.penable <= 1'b0;
    vif.drv_cb.pwrite  <= it.write;
    vif.drv_cb.paddr   <= it.addr;
    vif.drv_cb.pwdata  <= it.write ? it.data : 32'h0;
    tick();
    vif.drv_cb.penable <= 1'b1;
    tick();
    while (vif.drv_cb.pready !== 1'b1) tick();
    it.rdata  = vif.drv_cb.prdata;
    it.slverr = vif.drv_cb.pslverr;
    vif.drv_cb.psel    <= 1'b0;
    vif.drv_cb.penable <= 1'b0;
    `uvm_info("APB_DRV", it.convert2string(), UVM_HIGH)
  endtask
endclass : apb_driver

//-----------------------------------------------------------------------------
class apb_monitor extends uvm_monitor;
  `uvm_component_utils(apb_monitor)

  virtual apb_if             vif;
  uvm_analysis_port #(apb_item) ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb_vif", vif))
      `uvm_fatal("NOVIF", "apb_vif not found in config DB")
  endfunction

  virtual task run_phase(uvm_phase phase);
    apb_item it;
    forever begin
      @(vif.mon_cb);
      if (vif.rst_n === 1'b1 && vif.mon_cb.psel && vif.mon_cb.penable && vif.mon_cb.pready) begin
        it        = apb_item::type_id::create("apb_mon_item");
        it.write  = vif.mon_cb.pwrite;
        it.addr   = vif.mon_cb.paddr;
        it.data   = vif.mon_cb.pwdata;
        it.rdata  = vif.mon_cb.prdata;
        it.slverr = vif.mon_cb.pslverr;
        `uvm_info("APB_MON", it.convert2string(), UVM_HIGH)
        ap.write(it);
      end
    end
  endtask
endclass : apb_monitor

//-----------------------------------------------------------------------------
class apb_agent extends uvm_agent;
  `uvm_component_utils(apb_agent)

  apb_sequencer sqr;
  apb_driver    drv;
  apb_monitor   mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr = apb_sequencer::type_id::create("sqr", this);
    drv = apb_driver::type_id::create("drv", this);
    mon = apb_monitor::type_id::create("mon", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass : apb_agent

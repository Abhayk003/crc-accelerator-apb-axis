//-----------------------------------------------------------------------------
// crc_reg_model.svh - lightweight UVM register model (RAL) + APB adapter
//-----------------------------------------------------------------------------

// Generic 32-bit register with a single field
class crc_reg32 extends uvm_reg;
  `uvm_object_utils(crc_reg32)

  uvm_reg_field value;

  function new(string name = "crc_reg32");
    super.new(name, 32, UVM_NO_COVERAGE);
  endfunction

  virtual function void build_field(string access, uvm_reg_data_t reset);
    value = uvm_reg_field::type_id::create("value");
    //              parent size lsb access volatile reset has_reset is_rand indiv
    value.configure(this,  32,  0,  access, 0,       reset, 1,        1,      0);
  endfunction
endclass : crc_reg32

class crc_ctrl_reg extends uvm_reg;
  `uvm_object_utils(crc_ctrl_reg)

  rand uvm_reg_field ENABLE;
  uvm_reg_field      START;
  uvm_reg_field      SOFT_RST;
  rand uvm_reg_field SRC_SEL;
  rand uvm_reg_field IRQ_EN;

  function new(string name = "crc_ctrl_reg");
    super.new(name, 32, UVM_NO_COVERAGE);
  endfunction

  virtual function void build();
    ENABLE   = uvm_reg_field::type_id::create("ENABLE");
    START    = uvm_reg_field::type_id::create("START");
    SOFT_RST = uvm_reg_field::type_id::create("SOFT_RST");
    SRC_SEL  = uvm_reg_field::type_id::create("SRC_SEL");
    IRQ_EN   = uvm_reg_field::type_id::create("IRQ_EN");
    ENABLE.configure  (this, 1, 0, "RW", 0, 1'b0, 1, 1, 0);
    START.configure   (this, 1, 1, "WO", 1, 1'b0, 1, 0, 0);  // self-clearing, reads 0
    SOFT_RST.configure(this, 1, 2, "WO", 1, 1'b0, 1, 0, 0);  // self-clearing, reads 0
    SRC_SEL.configure (this, 1, 3, "RW", 0, 1'b0, 1, 1, 0);
    IRQ_EN.configure  (this, 1, 4, "RW", 0, 1'b0, 1, 1, 0);
  endfunction
endclass : crc_ctrl_reg

class crc_cfg_reg extends uvm_reg;
  `uvm_object_utils(crc_cfg_reg)

  rand uvm_reg_field ALGO;
  rand uvm_reg_field CRC_W;
  rand uvm_reg_field REFIN;
  rand uvm_reg_field REFOUT;
  rand uvm_reg_field PRESET;

  function new(string name = "crc_cfg_reg");
    super.new(name, 32, UVM_NO_COVERAGE);
  endfunction

  virtual function void build();
    ALGO   = uvm_reg_field::type_id::create("ALGO");
    CRC_W  = uvm_reg_field::type_id::create("CRC_W");
    REFIN  = uvm_reg_field::type_id::create("REFIN");
    REFOUT = uvm_reg_field::type_id::create("REFOUT");
    PRESET = uvm_reg_field::type_id::create("PRESET");
    ALGO.configure  (this, 1, 0, "RW", 0, 1'b0, 1, 1, 0);
    CRC_W.configure (this, 2, 1, "RW", 0, 2'b00, 1, 1, 0);
    REFIN.configure (this, 1, 3, "RW", 0, 1'b0, 1, 1, 0);
    REFOUT.configure(this, 1, 4, "RW", 0, 1'b0, 1, 1, 0);
    PRESET.configure(this, 4, 5, "RW", 0, 4'h0, 1, 1, 0);
  endfunction
endclass : crc_cfg_reg

class crc_status_reg extends uvm_reg;
  `uvm_object_utils(crc_status_reg)

  uvm_reg_field BUSY;
  uvm_reg_field DONE;
  uvm_reg_field FIFO_EMPTY;
  uvm_reg_field FIFO_FULL;
  uvm_reg_field ERR;

  function new(string name = "crc_status_reg");
    super.new(name, 32, UVM_NO_COVERAGE);
  endfunction

  virtual function void build();
    BUSY       = uvm_reg_field::type_id::create("BUSY");
    DONE       = uvm_reg_field::type_id::create("DONE");
    FIFO_EMPTY = uvm_reg_field::type_id::create("FIFO_EMPTY");
    FIFO_FULL  = uvm_reg_field::type_id::create("FIFO_FULL");
    ERR        = uvm_reg_field::type_id::create("ERR");
    BUSY.configure      (this, 1, 0, "RO",  0, 1'b0, 1, 0, 0);
    DONE.configure      (this, 1, 1, "W1C", 0, 1'b0, 1, 0, 0);
    FIFO_EMPTY.configure(this, 1, 2, "RO",  0, 1'b1, 1, 0, 0);
    FIFO_FULL.configure (this, 1, 3, "RO",  0, 1'b0, 1, 0, 0);
    ERR.configure       (this, 1, 4, "W1C", 0, 1'b0, 1, 0, 0);
  endfunction
endclass : crc_status_reg

//-----------------------------------------------------------------------------
class crc_reg_block extends uvm_reg_block;
  `uvm_object_utils(crc_reg_block)

  rand crc_ctrl_reg   CTRL;
  rand crc_cfg_reg    CFG;
  rand crc_reg32      POLY;
  rand crc_reg32      INIT;
  rand crc_reg32      XOROUT;
  rand crc_reg32      PKT_LEN;
  crc_reg32           DATA_IN;
  crc_reg32           CRC_RESULT;
  crc_status_reg      STATUS;
  crc_reg32           CYCLE_COUNT;
  crc_reg32           BYTE_COUNT;
  crc_reg32           IP_INFO;

  function new(string name = "crc_reg_block");
    super.new(name, UVM_NO_COVERAGE);
  endfunction

  virtual function void build();
    default_map = create_map("default_map", 0, 4, UVM_LITTLE_ENDIAN, 1);

    CTRL = crc_ctrl_reg::type_id::create("CTRL");
    CTRL.configure(this);
    CTRL.build();
    default_map.add_reg(CTRL, 'h00, "RW");

    CFG = crc_cfg_reg::type_id::create("CFG");
    CFG.configure(this);
    CFG.build();
    default_map.add_reg(CFG, 'h04, "RW");

    POLY = crc_reg32::type_id::create("POLY");
    POLY.configure(this);
    POLY.build_field("RW", 32'h04C1_1DB7);
    default_map.add_reg(POLY, 'h08, "RW");

    INIT = crc_reg32::type_id::create("INIT");
    INIT.configure(this);
    INIT.build_field("RW", 32'hFFFF_FFFF);
    default_map.add_reg(INIT, 'h0C, "RW");

    XOROUT = crc_reg32::type_id::create("XOROUT");
    XOROUT.configure(this);
    XOROUT.build_field("RW", 32'hFFFF_FFFF);
    default_map.add_reg(XOROUT, 'h10, "RW");

    PKT_LEN = crc_reg32::type_id::create("PKT_LEN");
    PKT_LEN.configure(this);
    PKT_LEN.build_field("RW", 32'h0);
    default_map.add_reg(PKT_LEN, 'h14, "RW");

    DATA_IN = crc_reg32::type_id::create("DATA_IN");
    DATA_IN.configure(this);
    DATA_IN.build_field("WO", 32'h0);
    default_map.add_reg(DATA_IN, 'h18, "RW");

    CRC_RESULT = crc_reg32::type_id::create("CRC_RESULT");
    CRC_RESULT.configure(this);
    CRC_RESULT.build_field("RO", 32'h0);
    default_map.add_reg(CRC_RESULT, 'h1C, "RW");

    STATUS = crc_status_reg::type_id::create("STATUS");
    STATUS.configure(this);
    STATUS.build();
    default_map.add_reg(STATUS, 'h20, "RW");

    CYCLE_COUNT = crc_reg32::type_id::create("CYCLE_COUNT");
    CYCLE_COUNT.configure(this);
    CYCLE_COUNT.build_field("RO", 32'h0);
    default_map.add_reg(CYCLE_COUNT, 'h24, "RW");

    BYTE_COUNT = crc_reg32::type_id::create("BYTE_COUNT");
    BYTE_COUNT.configure(this);
    BYTE_COUNT.build_field("RO", 32'h0);
    default_map.add_reg(BYTE_COUNT, 'h28, "RW");

    IP_INFO = crc_reg32::type_id::create("IP_INFO");
    IP_INFO.configure(this);
    IP_INFO.build_field("RO", {8'h00, 8'(FIFO_DEPTH), 8'(DW), 8'h01});
    default_map.add_reg(IP_INFO, 'h2C, "RW");

    lock_model();
  endfunction
endclass : crc_reg_block

//-----------------------------------------------------------------------------
class crc_reg_adapter extends uvm_reg_adapter;
  `uvm_object_utils(crc_reg_adapter)

  function new(string name = "crc_reg_adapter");
    super.new(name);
    supports_byte_enable = 0;
    provides_responses   = 0;   // driver fills rdata/slverr in the request
  endfunction

  virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
    apb_item it = apb_item::type_id::create("reg_item");
    it.write = (rw.kind == UVM_WRITE);
    it.addr  = rw.addr[5:0];
    it.data  = rw.data[31:0];
    return it;
  endfunction

  virtual function void bus2reg(uvm_sequence_item bus_item, ref uvm_reg_bus_op rw);
    apb_item it;
    if (!$cast(it, bus_item)) begin
      `uvm_fatal("ADAPTER", "bus2reg: item is not an apb_item")
      return;
    end
    rw.kind   = it.write ? UVM_WRITE : UVM_READ;
    rw.addr   = it.addr;
    rw.data   = it.write ? it.data : it.rdata;
    rw.status = it.slverr ? UVM_NOT_OK : UVM_IS_OK;
  endfunction
endclass : crc_reg_adapter

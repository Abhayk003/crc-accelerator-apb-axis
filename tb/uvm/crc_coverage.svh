//-----------------------------------------------------------------------------
// crc_coverage.svh - functional coverage
//   cg_pkt : one sample per checked packet (from the scoreboard)
//   cg_reg : one sample per APB transfer (from the APB monitor)
//-----------------------------------------------------------------------------
class crc_coverage extends uvm_subscriber #(crc_pkt_info);
  localparam int TAIL_MAX = ((NB > 4) ? NB : 4) - 1;
  `uvm_component_utils(crc_coverage)

  uvm_analysis_imp_reg #(apb_item, crc_coverage) reg_export;

  crc_pkt_info p;
  apb_item     r;

  covergroup cg_pkt;
    option.per_instance = 1;

    cp_algo   : coverpoint p.algo   { bins crc = {0}; bins csum = {1}; }
    cp_preset : coverpoint p.preset iff (!p.algo) {
                  bins custom       = {0};
                  bins crc8         = {1};
                  bins crc16_ccitt  = {2};
                  bins crc16_modbus = {3};
                  bins crc32        = {4};
                  bins crc32c       = {5};
                }
    // custom-path parameters only matter when PRESET = 0
    cp_w_custom      : coverpoint p.crc_w  iff (!p.algo && p.preset == 0) {
                         bins w8 = {0}; bins w16 = {1}; bins w32 = {2}; bins w32_rsv = {3}; }
    cp_refin_custom  : coverpoint p.refin  iff (!p.algo && p.preset == 0);
    cp_refout_custom : coverpoint p.refout iff (!p.algo && p.preset == 0);
    x_custom_cfg     : cross cp_w_custom, cp_refin_custom, cp_refout_custom;

    cp_src : coverpoint p.src_sel { bins apb = {0}; bins axis = {1}; }
    cp_len : coverpoint p.len {
               bins one       = {1};
               bins below_nb  = {[2:7]};
               bins b8_63     = {[8:63]};
               bins b64       = {64};
               bins b65_511   = {[65:511]};
               bins b512      = {512};
               bins b513_1499 = {[513:1499]};
               bins b1500     = {1500};
               bins b1501_2048 = {[1501:2048]};
             }
    cp_tail : coverpoint p.tail_bytes { bins tail[] = {[0:TAIL_MAX]}; }
    cp_b2b  : coverpoint p.back_to_back  iff (p.src_sel) { bins no = {0}; bins yes = {1}; }
    cp_full : coverpoint p.saw_fifo_full iff (p.src_sel) { bins no = {0}; bins yes = {1}; }

    x_src_len   : cross cp_src, cp_len;
    x_src_tail  : cross cp_src, cp_tail {
                    // APB words have 4 bytes; stream beats have NB bytes
                    ignore_bins apb_big  = binsof(cp_src.apb)  && binsof(cp_tail) intersect {[4:7]};
                    ignore_bins axis_big = binsof(cp_src.axis) && binsof(cp_tail) intersect {[NB:8]};
                  }
    x_algo_src  : cross cp_algo, cp_src;
  endgroup

  covergroup cg_reg;
    option.per_instance = 1;
    cp_addr : coverpoint r.addr {
                bins ctrl = {6'h00}; bins cfg = {6'h04}; bins poly = {6'h08}; bins init = {6'h0C};
                bins xorout = {6'h10}; bins pkt_len = {6'h14}; bins data_in = {6'h18};
                bins crc_result = {6'h1C}; bins status = {6'h20}; bins cycle_count = {6'h24};
                bins byte_count = {6'h28}; bins ip_info = {6'h2C};
                bins unmapped = {[6'h30:6'h3F]};
                wildcard bins misaligned = {6'b????01, 6'b????10, 6'b????11};
              }
    cp_dir  : coverpoint r.write  { bins rd = {0}; bins wr = {1}; }
    cp_err  : coverpoint r.slverr { bins ok = {0}; bins err = {1}; }
    x_addr_dir : cross cp_addr, cp_dir {
                   ignore_bins misaligned_x = binsof(cp_addr.misaligned);
                 }
    x_addr_err : cross cp_addr, cp_err {
                   // only these registers can produce PSLVERR
                   ignore_bins no_err = binsof(cp_err.err) &&
                     (binsof(cp_addr.ctrl) || binsof(cp_addr.crc_result) || binsof(cp_addr.status) ||
                      binsof(cp_addr.cycle_count) || binsof(cp_addr.byte_count) || binsof(cp_addr.ip_info));
                   ignore_bins bad_addr_ok = binsof(cp_err.ok) &&
                     (binsof(cp_addr.unmapped) || binsof(cp_addr.misaligned));
                 }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    reg_export = new("reg_export", this);
    cg_pkt = new();
    cg_reg = new();
  endfunction

  virtual function void write(crc_pkt_info t);
    p = t;
    cg_pkt.sample();
  endfunction

  virtual function void write_reg(apb_item t);
    r = t;
    cg_reg.sample();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    `uvm_info("COV", $sformatf("packet coverage = %0.2f%%   register coverage = %0.2f%%",
              cg_pkt.get_inst_coverage(), cg_reg.get_inst_coverage()), UVM_NONE)
  endfunction
endclass : crc_coverage

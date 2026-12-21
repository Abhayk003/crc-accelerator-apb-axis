//-----------------------------------------------------------------------------
// crc_engine.sv
// Universal, parameterized parallel CRC engine.
//   - DATA_W/8 bytes per cycle, unrolled byte steps in one combinational block
//   - runtime polynomial / init / reflect-in / reflect-out / final XOR
//   - CRC-8/16/32 on one 32-bit MSB-aligned state register
//   - byte-granular beats: only bytes with beat_keep[i]=1 are processed, so a
//     partial last beat (TKEEP) is handled in the same single cycle
//   - instantiates csum_unit for the 16-bit Internet checksum mode
//-----------------------------------------------------------------------------
module crc_engine
  import crc_accel_pkg::*;
#(
  parameter int DATA_W = 32
) (
  input  logic                clk,
  input  logic                rst_n,
  input  logic                soft_rst,
  input  logic                load,        // LOAD state: CRC <= INIT
  input  logic                beat_en,     // RUN state: beat accepted
  input  logic [DATA_W-1:0]   beat_data,
  input  logic [DATA_W/8-1:0] beat_keep,
  input  logic                finalize,    // FINAL state: latch result
  input  logic                algo,        // 0 = CRC, 1 = checksum
  input  crc_cfg_t            cfg,         // resolved (preset-applied) config
  output logic [31:0]         result
);

  localparam int NB = DATA_W / 8;

  logic [31:0] crc_q, crc_d;
  logic [31:0] poly_a_q;     // aligned polynomial, registered in LOAD
  logic [15:0] csum;


  // Unrolled parallel update: byte 0 (beat_data[7:0]) is first in the stream
  always_comb begin
    crc_d = crc_q;
    for (int i = 0; i < NB; i++) begin
      if (beat_keep[i]) crc_d = crc_byte_step(crc_d, beat_data[8*i +: 8], poly_a_q, cfg.refin);
    end
  end

  // The polynomial alignment mux is evaluated once per packet (LOAD) instead
  // of on every beat (timing optimization, iteration 2).
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)        poly_a_q <= '0;
    else if (load)     poly_a_q <= align_msb(cfg.poly, cfg.crc_w);
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)          crc_q <= '0;
    else if (soft_rst)   crc_q <= '0;
    else if (load)       crc_q <= align_msb(cfg.init, cfg.crc_w);
    else if (beat_en)    crc_q <= crc_d;
  end

  csum_unit #(.DATA_W(DATA_W)) u_csum (
    .clk       (clk),
    .rst_n     (rst_n),
    .soft_rst  (soft_rst),
    .load      (load),
    .beat_en   (beat_en),
    .beat_data (beat_data),
    .beat_keep (beat_keep),
    .csum      (csum)
  );

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)        result <= '0;
    else if (soft_rst) result <= '0;
    else if (finalize) result <= algo ? {16'h0000, csum} : crc_finalize(crc_q, cfg);
  end

endmodule : crc_engine

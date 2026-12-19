//-----------------------------------------------------------------------------
// crc_accel_pkg.sv
// Shared definitions for the CRC/checksum accelerator:
//   - APB register map (byte offsets)
//   - CRC width and preset encodings
//   - configuration struct
//   - synthesizable CRC helper functions (MSB-aligned, runtime polynomial)
//-----------------------------------------------------------------------------
package crc_accel_pkg;

  // ---------------------------------------------------------------------------
  // Register map (byte offsets on APB, PADDR[5:0])
  // ---------------------------------------------------------------------------
  localparam logic [5:0] ADDR_CTRL        = 6'h00;
  localparam logic [5:0] ADDR_CFG         = 6'h04;
  localparam logic [5:0] ADDR_POLY        = 6'h08;
  localparam logic [5:0] ADDR_INIT        = 6'h0C;
  localparam logic [5:0] ADDR_XOROUT      = 6'h10;
  localparam logic [5:0] ADDR_PKT_LEN     = 6'h14;
  localparam logic [5:0] ADDR_DATA_IN     = 6'h18;
  localparam logic [5:0] ADDR_CRC_RESULT  = 6'h1C;
  localparam logic [5:0] ADDR_STATUS      = 6'h20;
  localparam logic [5:0] ADDR_CYCLE_COUNT = 6'h24;
  localparam logic [5:0] ADDR_BYTE_COUNT  = 6'h28;
  localparam logic [5:0] ADDR_IP_INFO     = 6'h2C;
  localparam logic [5:0] ADDR_LAST        = ADDR_IP_INFO;

  localparam logic [7:0]  IP_VERSION  = 8'h01;

  // Reset values
  localparam logic [31:0] RST_POLY    = 32'h04C1_1DB7;
  localparam logic [31:0] RST_INIT    = 32'hFFFF_FFFF;
  localparam logic [31:0] RST_XOROUT  = 32'hFFFF_FFFF;

  // ---------------------------------------------------------------------------
  // CFG.CRC_W encoding (2'b11 is reserved and behaves as 32-bit)
  // ---------------------------------------------------------------------------
  localparam logic [1:0] CRCW_8  = 2'b00;
  localparam logic [1:0] CRCW_16 = 2'b01;
  localparam logic [1:0] CRCW_32 = 2'b10;

  // ---------------------------------------------------------------------------
  // CFG.PRESET encoding (0 = custom: use CRC_W/REFIN/REFOUT/POLY/INIT/XOROUT)
  // Values 6..15 are reserved and behave as custom.
  // ---------------------------------------------------------------------------
  localparam logic [3:0] PRESET_CUSTOM       = 4'd0;
  localparam logic [3:0] PRESET_CRC8         = 4'd1;  // CRC-8/SMBUS        check 0xF4
  localparam logic [3:0] PRESET_CRC16_CCITT  = 4'd2;  // CRC-16/CCITT-FALSE check 0x29B1
  localparam logic [3:0] PRESET_CRC16_MODBUS = 4'd3;  // CRC-16/MODBUS      check 0x4B37
  localparam logic [3:0] PRESET_CRC32        = 4'd4;  // CRC-32 (Ethernet)  check 0xCBF43926
  localparam logic [3:0] PRESET_CRC32C       = 4'd5;  // CRC-32C (Castagnoli) check 0xE3069283

  // ---------------------------------------------------------------------------
  // CRC configuration (Rocksoft parameter model). poly/init/xorout are stored
  // right-aligned exactly as written to the registers.
  // ---------------------------------------------------------------------------
  typedef struct packed {
    logic [1:0]  crc_w;
    logic        refin;
    logic        refout;
    logic [31:0] poly;
    logic [31:0] init;
    logic [31:0] xorout;
  } crc_cfg_t;

  // ---------------------------------------------------------------------------
  // Helper functions
  // ---------------------------------------------------------------------------
  function automatic logic [7:0] reflect8(input logic [7:0] b);
    logic [7:0] r;
    for (int i = 0; i < 8; i++) r[i] = b[7-i];
    return r;
  endfunction

  function automatic logic [31:0] reflect32(input logic [31:0] v);
    logic [31:0] r;
    for (int i = 0; i < 32; i++) r[i] = v[31-i];
    return r;
  endfunction

  // Keep only the low 'width' bits of v
  function automatic logic [31:0] mask_w(input logic [31:0] v, input logic [1:0] crc_w);
    case (crc_w)
      CRCW_8:  return {24'h0, v[7:0]};
      CRCW_16: return {16'h0, v[15:0]};
      default: return v;
    endcase
  endfunction

  // Left-align a right-aligned w-bit value into a 32-bit word. The CRC engine
  // always works on a 32-bit MSB-aligned register; for 8/16-bit CRCs the low
  // (32-w) bits stay zero because the aligned polynomial has zeros there.
  function automatic logic [31:0] align_msb(input logic [31:0] v, input logic [1:0] crc_w);
    case (crc_w)
      CRCW_8:  return {v[7:0],  24'h0};
      CRCW_16: return {v[15:0], 16'h0};
      default: return v;
    endcase
  endfunction

  // One byte through the MSB-first LFSR. crc_a and poly_a are MSB-aligned.
  // The polynomial is a signal, so any polynomial works at runtime.
  function automatic logic [31:0] crc_byte_step(input logic [31:0] crc_a,
                                                input logic [7:0]  data,
                                                input logic [31:0] poly_a,
                                                input logic        refin);
    logic [31:0] c;
    logic [7:0]  d;
    logic        fb;
    c = crc_a;
    d = refin ? reflect8(data) : data;
    for (int i = 7; i >= 0; i--) begin
      fb = c[31] ^ d[i];
      c  = {c[30:0], 1'b0};
      if (fb) c = c ^ poly_a;
    end
    return c;
  endfunction

  // Final value: optional output reflection, right-align, final XOR.
  // reflect32() of the MSB-aligned register directly gives the reflected
  // w-bit CRC in the low w bits.
  function automatic logic [31:0] crc_finalize(input logic [31:0] crc_a,
                                               input crc_cfg_t    cfg);
    logic [31:0] r;
    if (cfg.refout) begin
      r = reflect32(crc_a);
    end else begin
      case (cfg.crc_w)
        CRCW_8:  r = {24'h0, crc_a[31:24]};
        CRCW_16: r = {16'h0, crc_a[31:16]};
        default: r = crc_a;
      endcase
    end
    return r ^ mask_w(cfg.xorout, cfg.crc_w);
  endfunction

  // Replace the custom configuration by a built-in standard when PRESET != 0
  function automatic crc_cfg_t resolve_cfg(input logic [3:0] preset,
                                           input crc_cfg_t   custom);
    crc_cfg_t c;
    case (preset)
      PRESET_CRC8:         c = '{crc_w: CRCW_8,  refin: 1'b0, refout: 1'b0,
                                 poly: 32'h0000_0007, init: 32'h0000_0000, xorout: 32'h0000_0000};
      PRESET_CRC16_CCITT:  c = '{crc_w: CRCW_16, refin: 1'b0, refout: 1'b0,
                                 poly: 32'h0000_1021, init: 32'h0000_FFFF, xorout: 32'h0000_0000};
      PRESET_CRC16_MODBUS: c = '{crc_w: CRCW_16, refin: 1'b1, refout: 1'b1,
                                 poly: 32'h0000_8005, init: 32'h0000_FFFF, xorout: 32'h0000_0000};
      PRESET_CRC32:        c = '{crc_w: CRCW_32, refin: 1'b1, refout: 1'b1,
                                 poly: 32'h04C1_1DB7, init: 32'hFFFF_FFFF, xorout: 32'hFFFF_FFFF};
      PRESET_CRC32C:       c = '{crc_w: CRCW_32, refin: 1'b1, refout: 1'b1,
                                 poly: 32'h1EDC_6F41, init: 32'hFFFF_FFFF, xorout: 32'hFFFF_FFFF};
      default:             c = custom;
    endcase
    return c;
  endfunction

endpackage : crc_accel_pkg

/*-----------------------------------------------------------------------------
 * crc_ref.c  -  Golden reference model (DPI-C) for the CRC/checksum accelerator
 *
 * Written independently of the RTL: classic right-aligned bitwise Rocksoft
 * algorithm (the RTL uses a 32-bit MSB-aligned register instead).
 * Byte-incremental API so the UVM scoreboard can feed any packet:
 *
 *   crc_ref_init(algo, preset, width_enc, poly, init, refin, refout, xorout)
 *   crc_ref_update(byte)       -- once per data byte, in stream order
 *   crc_ref_final()            -- returns CRC (or 16-bit checksum)
 *
 * SV import (see crc_uvm_pkg.sv):
 *   import "DPI-C" function void crc_ref_init(int unsigned algo, ...);
 *   import "DPI-C" function void crc_ref_update(byte unsigned b);
 *   import "DPI-C" function int unsigned crc_ref_final();
 *---------------------------------------------------------------------------*/
#include <stdint.h>

static unsigned int g_algo, g_w, g_poly, g_refin, g_refout, g_xorout;
static unsigned int g_crc, g_mask, g_top;
static unsigned int g_sum;
static int          g_odd;

static unsigned int reflect_n(unsigned int v, unsigned int n)
{
    unsigned int r = 0, i;
    for (i = 0; i < n; i++)
        if (v & (1u << i)) r |= 1u << (n - 1 - i);
    return r;
}

void crc_ref_init(unsigned int algo, unsigned int preset, unsigned int width_enc,
                  unsigned int poly, unsigned int init, unsigned int refin,
                  unsigned int refout, unsigned int xorout)
{
    unsigned int w;
    g_algo = algo & 1u;
    switch (preset & 0xFu) {
    case 1: w = 8;  poly = 0x07;       init = 0x00;       refin = 0; refout = 0; xorout = 0x00;       break; /* CRC-8/SMBUS        */
    case 2: w = 16; poly = 0x1021;     init = 0xFFFF;     refin = 0; refout = 0; xorout = 0x0000;     break; /* CRC-16/CCITT-FALSE */
    case 3: w = 16; poly = 0x8005;     init = 0xFFFF;     refin = 1; refout = 1; xorout = 0x0000;     break; /* CRC-16/MODBUS      */
    case 4: w = 32; poly = 0x04C11DB7; init = 0xFFFFFFFF; refin = 1; refout = 1; xorout = 0xFFFFFFFF; break; /* CRC-32             */
    case 5: w = 32; poly = 0x1EDC6F41; init = 0xFFFFFFFF; refin = 1; refout = 1; xorout = 0xFFFFFFFF; break; /* CRC-32C            */
    default:
        w = (width_enc & 3u) == 0 ? 8 : (width_enc & 3u) == 1 ? 16 : 32;
        break;
    }
    g_w      = w;
    g_mask   = (w == 32) ? 0xFFFFFFFFu : ((1u << w) - 1u);
    g_top    = 1u << (w - 1);
    g_poly   = poly & g_mask;
    g_refin  = refin & 1u;
    g_refout = refout & 1u;
    g_xorout = xorout & g_mask;
    g_crc    = init & g_mask;
    g_sum    = 0;
    g_odd    = 0;
}

void crc_ref_update(unsigned char b)
{
    unsigned int c, k;
    if (g_algo) {                       /* RFC 1071 checksum, big-endian words */
        g_sum += g_odd ? (unsigned int)b : ((unsigned int)b << 8);
        g_odd ^= 1;
        if (g_sum > 0xFFFFu) g_sum = (g_sum & 0xFFFFu) + (g_sum >> 16);
        return;
    }
    c = g_refin ? reflect_n(b, 8) : b;
    g_crc ^= c << (g_w - 8);
    for (k = 0; k < 8; k++)
        g_crc = (g_crc & g_top) ? ((g_crc << 1) ^ g_poly) : (g_crc << 1);
    g_crc &= g_mask;
}

unsigned int crc_ref_final(void)
{
    unsigned int c;
    if (g_algo) {
        unsigned int s = g_sum;
        while (s >> 16) s = (s & 0xFFFFu) + (s >> 16);
        return (~s) & 0xFFFFu;
    }
    c = g_crc;
    if (g_refout) c = reflect_n(c, g_w);
    return (c ^ g_xorout) & g_mask;
}

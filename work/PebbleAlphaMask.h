#ifndef PEBBLE_ALPHA_MASK_H
#define PEBBLE_ALPHA_MASK_H

#include <stddef.h>
#include <stdint.h>

// Byte index of alpha in an 8-bit pixel. little_endian_32 matches
// kCGBitmapByteOrder32Little / NSBitmapFormatThirtyTwoBitLittleEndian, which
// stores a 32-bit pixel reversed in memory (BGRA when alpha is logically first).
// Returns -1 when the layout is not a single unscaled alpha byte.
int pebble_alpha_byte_offset(int components, int alpha_first, int little_endian_32);

// Pixels whose alpha/255 is greater than threshold. Matches NSColor's
// alphaComponent comparison for 8-bit coverage. Empty results leave max < min.
void PebbleAlphaBounds(const uint8_t *bytes, int width, int height, int bytes_per_row,
    int pixel_stride, int alpha_offset, double threshold,
    int *min_x, int *min_y, int *max_x, int *max_y);

// Tight width*height copy of the alpha byte. Used for hit testing after the
// crop, so later frames do not call colorAtX:y:.
void PebbleAlphaPlane(const uint8_t *bytes, int width, int height, int bytes_per_row,
    int pixel_stride, int alpha_offset, uint8_t *plane);

// Last row with at least half coverage in columns 0, 2, 4, ... .
// Each of the (width + 1) / 2 entries is -1 if that column has no contact.
void PebbleAlphaContactRows(const uint8_t *plane, int width, int height, int *rows);

#endif

#include "PebbleAlphaMask.h"

int pebble_alpha_byte_offset(int components, int alpha_first, int little_endian_32) {
    if (components < 1 || components > 4) return -1;
    if (little_endian_32 && components != 4) return -1;
    int logical = alpha_first ? 0 : components - 1;
    if (little_endian_32) return components - 1 - logical;
    return logical;
}

void PebbleAlphaBounds(const uint8_t *bytes, int width, int height, int bytes_per_row,
    int pixel_stride, int alpha_offset, double threshold,
    int *min_x, int *min_y, int *max_x, int *max_y) {
    int lo_x = width, lo_y = height, hi_x = -1, hi_y = -1;
    if (bytes && width > 0 && height > 0 && pixel_stride > 0 &&
        alpha_offset >= 0 && alpha_offset < pixel_stride && bytes_per_row > 0) {
        for (int y = 0; y < height; y++) {
            const uint8_t *row = bytes + (size_t)y * (size_t)bytes_per_row;
            for (int x = 0; x < width; x++) {
                double alpha = row[(size_t)x * (size_t)pixel_stride + (size_t)alpha_offset] / 255.0;
                if (alpha <= threshold) continue;
                if (x < lo_x) lo_x = x;
                if (y < lo_y) lo_y = y;
                if (x > hi_x) hi_x = x;
                if (y > hi_y) hi_y = y;
            }
        }
    }
    *min_x = lo_x;
    *min_y = lo_y;
    *max_x = hi_x;
    *max_y = hi_y;
}

void PebbleAlphaPlane(const uint8_t *bytes, int width, int height, int bytes_per_row,
    int pixel_stride, int alpha_offset, uint8_t *plane) {
    if (!bytes || !plane || width <= 0 || height <= 0 || pixel_stride <= 0 ||
        alpha_offset < 0 || alpha_offset >= pixel_stride) return;
    for (int y = 0; y < height; y++) {
        const uint8_t *row = bytes + (size_t)y * (size_t)bytes_per_row;
        uint8_t *dest = plane + (size_t)y * (size_t)width;
        for (int x = 0; x < width; x++) dest[x] = row[(size_t)x * (size_t)pixel_stride + (size_t)alpha_offset];
    }
}

void PebbleAlphaContactRows(const uint8_t *plane, int width, int height, int *rows) {
    for (int x = 0; x < width; x += 2) {
        int y = height - 1;
        while (y >= 0 && plane[(size_t)y * (size_t)width + (size_t)x] < 128) y--;
        rows[x / 2] = y;
    }
}

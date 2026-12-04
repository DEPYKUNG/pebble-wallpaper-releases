"""Alpha-mask layout and threshold checks. No AppKit; safe on Linux."""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

work = Path(__file__).resolve().parent
driver = r'''
#include "PebbleAlphaMask.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int failed;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "alpha mask failed line %d: %s\n", __LINE__, #x); failed = 1; } } while (0)

static void reference_bounds(const uint8_t *bytes, int width, int height, int bytes_per_row,
    int pixel_stride, int alpha_offset, double threshold, int *min_x, int *min_y, int *max_x, int *max_y) {
    int lo_x = width, lo_y = height, hi_x = -1, hi_y = -1;
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            double alpha = bytes[(size_t)y * bytes_per_row + (size_t)x * pixel_stride + alpha_offset] / 255.0;
            if (alpha <= threshold) continue;
            if (x < lo_x) lo_x = x;
            if (y < lo_y) lo_y = y;
            if (x > hi_x) hi_x = x;
            if (y > hi_y) hi_y = y;
        }
    }
    *min_x = lo_x; *min_y = lo_y; *max_x = hi_x; *max_y = hi_y;
}

static double elapsed(struct timespec start, struct timespec end) {
    return (end.tv_sec - start.tv_sec) + (end.tv_nsec - start.tv_nsec) / 1e9;
}

int main(void) {
    CHECK(pebble_alpha_byte_offset(4, 0, 0) == 3); /* RGBA */
    CHECK(pebble_alpha_byte_offset(4, 1, 0) == 0); /* ARGB */
    CHECK(pebble_alpha_byte_offset(4, 1, 1) == 3); /* BGRA, 32-bit little endian */
    CHECK(pebble_alpha_byte_offset(4, 0, 1) == 0); /* ABGR */
    CHECK(pebble_alpha_byte_offset(1, 1, 0) == 0);
    CHECK(pebble_alpha_byte_offset(3, 0, 1) < 0);
    CHECK(pebble_alpha_byte_offset(0, 1, 0) < 0);
    CHECK(pebble_alpha_byte_offset(5, 0, 0) < 0);

    /* Byte 20 is 20/255 ≈ 0.0784, not greater than 0.08. Byte 21 is. */
    uint8_t image[2 * 16];
    memset(image, 0, sizeof image);
    image[0 * 16 + 0 * 4 + 3] = 20;
    image[0 * 16 + 1 * 4 + 3] = 21;
    image[1 * 16 + 2 * 4 + 3] = 255;
    int min_x, min_y, max_x, max_y;
    PebbleAlphaBounds(image, 4, 2, 16, 4, 3, 0.08, &min_x, &min_y, &max_x, &max_y);
    CHECK(min_x == 1 && min_y == 0 && max_x == 2 && max_y == 1);
    uint8_t plane[8];
    PebbleAlphaPlane(image, 4, 2, 16, 4, 3, plane);
    CHECK(plane[0] == 20 && plane[1] == 21 && plane[6] == 255 && plane[7] == 0);
    const uint8_t coverage[] = {128, 0, 127, 0, 255, 127, 0, 0, 0, 128};
    int contact_rows[3];
    PebbleAlphaContactRows(coverage, 5, 2, contact_rows);
    CHECK(contact_rows[0] == 0 && contact_rows[1] == -1 && contact_rows[2] == 1);

    for (int byte = 0; byte < 256; byte++) {
        uint8_t pixel[4] = {1, 2, 3, (uint8_t)byte};
        int x0, y0, x1, y1;
        PebbleAlphaBounds(pixel, 1, 1, 4, 4, 3, 0.08, &x0, &y0, &x1, &y1);
        int opaque = byte / 255.0 > 0.08;
        CHECK((x1 >= x0) == opaque);
        PebbleAlphaBounds(pixel, 1, 1, 4, 4, 3, 0.5, &x0, &y0, &x1, &y1);
        CHECK((x1 >= x0) == (byte / 255.0 > 0.5));
    }

    srand(1);
    for (int n = 0; n < 30; n++) {
        int width = 8 + rand() % 40, height = 8 + rand() % 30, stride = 4, pad = rand() % 8;
        int bytes_per_row = width * stride + pad;
        uint8_t *bytes = calloc((size_t)height * bytes_per_row, 1);
        for (int i = 0; i < width * height; i++) bytes[(i / width) * bytes_per_row + (i % width) * stride + 3] = (uint8_t)(rand() % 256);
        int ax, ay, bx, by, cx, cy, dx, dy;
        PebbleAlphaBounds(bytes, width, height, bytes_per_row, stride, 3, 0.08, &ax, &ay, &bx, &by);
        reference_bounds(bytes, width, height, bytes_per_row, stride, 3, 0.08, &cx, &cy, &dx, &dy);
        CHECK(ax == cx && ay == cy && bx == dx && by == dy);
        uint8_t *copy = calloc((size_t)width * height, 1);
        PebbleAlphaPlane(bytes, width, height, bytes_per_row, stride, 3, copy);
        for (int y = 0; y < height && !failed; y++)
            for (int x = 0; x < width; x++)
                CHECK(copy[y * width + x] == bytes[y * bytes_per_row + x * stride + 3]);
        int rows[24];
        PebbleAlphaContactRows(copy, width, height, rows);
        for (int x = 0; x < width; x += 2) {
            int bottom = -1;
            for (int y = 0; y < height; y++)
                if (bytes[y * bytes_per_row + x * stride + 3] / 255.0 >= .5) bottom = y;
            CHECK(rows[x / 2] == bottom);
        }
        free(copy);
        free(bytes);
    }

    const int sizes[][2] = {{640, 640}, {1024, 1024}};
    for (int s = 0; s < 2; s++) {
        int width = sizes[s][0], height = sizes[s][1];
        uint8_t *bytes = calloc((size_t)width * height * 4, 1);
        for (int i = 0; i < width * height; i++) bytes[i * 4 + 3] = (i % 17 == 0) ? 255 : 10;
        int iterations = width == 640 ? 80 : 20;
        struct timespec start, end;
        clock_gettime(CLOCK_MONOTONIC, &start);
        for (int n = 0; n < iterations; n++)
            PebbleAlphaBounds(bytes, width, height, width * 4, 4, 3, 0.08, &min_x, &min_y, &max_x, &max_y);
        clock_gettime(CLOCK_MONOTONIC, &end);
        CHECK(min_x == 0 && min_y == 0 && max_x == width - 1 && max_y == height - 1);
        double ms = elapsed(start, end) / iterations * 1000.0;
        printf("alpha-bounds %dx%d stride-4 threshold 0.08: %.3f ms/scan (%d iterations, clang -Os)\n",
            width, height, ms, iterations);
        free(bytes);
    }
    PebbleAlphaBounds(NULL, 4, 4, 16, 4, 3, 0.08, &min_x, &min_y, &max_x, &max_y);
    CHECK(max_x < min_x && max_y < min_y);
    if (failed) return 1;
    printf("Alpha byte order, 0.08/0.5 thresholds, padded rows and random buffers agree with the scalar reference.\n");
    return 0;
}
'''

def main():
    with TemporaryDirectory(prefix='pebble-alpha-mask-') as scratch:
        root = Path(scratch)
        source = root / 'test.c'
        source.write_text(driver)
        binary = root / 'test'
        subprocess.run([
            'clang', '-Os', '-Wall', '-Wextra', '-Werror', '-I', str(work),
            str(work / 'PebbleAlphaMask.c'), str(source), '-o', str(binary),
        ], check=True)
        subprocess.run([str(binary)], check=True)

if __name__ == '__main__':
    main()

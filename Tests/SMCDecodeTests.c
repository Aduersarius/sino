#include "SMC.h"
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static uint32_t fcc(const char *s) {
    return ((uint32_t)(unsigned char)s[0] << 24) |
           ((uint32_t)(unsigned char)s[1] << 16) |
           ((uint32_t)(unsigned char)s[2] << 8) |
           (uint32_t)(unsigned char)s[3];
}

int main(void) {
    int failures = 0;
    float out = 0.0f;

    /* flt  */
    float expect_flt = 52.25f;
    unsigned char raw_flt[4];
    memcpy(raw_flt, &expect_flt, 4);
    if (sino_smc_decode_float(raw_flt, 4, fcc("flt "), &out) != 0 || fabsf(out - 52.25f) > 1e-5f) {
        fprintf(stderr, "FAIL flt decode\n");
        failures++;
    }

    /* fpe2: 2400 RPM -> 9600 = 0x2580 */
    unsigned char raw_fpe2[2] = { 0x25, 0x80 };
    if (sino_smc_decode_float(raw_fpe2, 2, fcc("fpe2"), &out) != 0 || fabsf(out - 2400.0f) > 1e-4f) {
        fprintf(stderr, "FAIL fpe2 decode\n");
        failures++;
    }

    /* sp78: 45.5 C -> 45*256 + 128 = 11648 = 0x2D80 */
    unsigned char raw_sp78[2] = { 0x2D, 0x80 };
    if (sino_smc_decode_float(raw_sp78, 2, fcc("sp78"), &out) != 0 || fabsf(out - 45.5f) > 1e-4f) {
        fprintf(stderr, "FAIL sp78 decode\n");
        failures++;
    }

    /* ui8 and ui16 */
    unsigned char raw_ui[2] = { 0x01, 0x2C };
    if (sino_smc_decode_float(raw_ui, 1, fcc("ui8 "), &out) != 0 || fabsf(out - 1.0f) > 1e-4f) {
        fprintf(stderr, "FAIL ui8 decode\n");
        failures++;
    }
    if (sino_smc_decode_float(raw_ui, 2, fcc("ui16"), &out) != 0 || fabsf(out - 300.0f) > 1e-4f) {
        fprintf(stderr, "FAIL ui16 decode\n");
        failures++;
    }

    /* short buffer rejected */
    if (sino_smc_decode_float(raw_flt, 3, fcc("flt "), &out) != -1) {
        fprintf(stderr, "FAIL short flt not rejected\n");
        failures++;
    }

    /* unknown 4-byte types MUST fail instead of blind float memcpy */
    unsigned char raw_unk[4] = { 0x00, 0x00, 0x80, 0x3F };
    if (sino_smc_decode_float(raw_unk, 4, fcc("ui32"), &out) != -1 ||
        sino_smc_decode_float(raw_unk, 4, fcc("ch8*"), &out) != -1 ||
        sino_smc_decode_float(raw_unk, 4, fcc("hex_"), &out) != -1) {
        fprintf(stderr, "FAIL unknown 4-byte type decoded as float\n");
        failures++;
    }

    if (failures == 0) {
        printf("smc decode: all checks passed\n");
        return 0;
    }
    printf("smc decode: %d failure(s)\n", failures);
    return 1;
}

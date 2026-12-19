#ifndef BR_NUMERIC_H
#define BR_NUMERIC_H

#include <stdint.h>

/* Fixed-width values use the specification's most-significant-octet-first order. */
int br_numeric_confirm(const uint8_t u[32], const uint8_t v[32],
                       const uint8_t x[16], uint8_t confirm[16]);
int br_numeric_g(const uint8_t u[32], const uint8_t v[32],
                      const uint8_t x[16], const uint8_t y[16], uint32_t *out);
uint32_t br_numeric_digits(uint32_t value);

#endif

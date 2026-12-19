#include "br_ssp_pubkey.h"
#include "br_p256.h"
#include <string.h>

enum { HEADER = 61, PAYLOAD = 62, FINISHED = 5 };
static const uint8_t p256_header[] = { 1, 2, 64 };

static unsigned point_index(unsigned chunk, unsigned byte)
{
    unsigned wire = chunk * 16 + byte;
    return wire ^ 31u;
}

size_t br_ssp_encode(const uint8_t point[64], unsigned tid, unsigned index, uint8_t pdu[17])
{
    if (!pdu) return 0;
    memset(pdu, 0, 17);
    if (tid > 1 || index >= FINISHED || br_p256_validate(point, 64)) return 0;
    if (!index) {
        pdu[0] = (HEADER << 1) | tid;
        memcpy(pdu + 1, p256_header, sizeof p256_header);
        return 4;
    }
    pdu[0] = (PAYLOAD << 1) | tid;
    for (unsigned j = 0; j < 16; ++j) pdu[1 + j] = point[point_index(index - 1, j)];
    return 17;
}

void br_ssp_cancel(struct br_ssp_rx *rx)
{
    if (rx) memset(rx, 0, sizeof *rx);
}

int br_ssp_begin(struct br_ssp_rx *rx, const uint8_t local[64], unsigned tid)
{
    br_ssp_cancel(rx);
    if (!rx || tid > 1 || br_p256_validate(local, 64)) return -1;
    memcpy(rx->local_x, local, 32);
    rx->tid = tid;
    rx->next = 1;
    return 0;
}

int br_ssp_feed_detail(struct br_ssp_rx *rx, const uint8_t *pdu, size_t len, uint8_t point[64])
{
    int failure = BR_SSP_ERROR;
    if (point) memset(point, 0, 64);
    if (!rx || !rx->next || rx->next > FINISHED || !point || !pdu) goto error;
    if (rx->next == 1) {
        if (len != 4 || pdu[0] != ((HEADER << 1) | rx->tid)) goto error;
        if (pdu[1] != p256_header[0] || pdu[2] != p256_header[1]) {
            failure = BR_SSP_UNSUPPORTED;
            goto error;
        }
        if (pdu[3] != p256_header[2]) goto error;
    } else {
        if (len != 17 || pdu[0] != ((PAYLOAD << 1) | rx->tid)) goto error;
        for (unsigned j = 0; j < 16; ++j) rx->peer[point_index(rx->next - 2, j)] = pdu[1 + j];
    }
    if (rx->next < FINISHED) {
        ++rx->next;
        return BR_SSP_MORE;
    }
    if (br_p256_validate(rx->peer, 64) || !memcmp(rx->local_x, rx->peer, 32)) {
        failure = BR_SSP_INVALID_KEY;
        goto error;
    }
    memcpy(point, rx->peer, 64);
    br_ssp_cancel(rx);
    return BR_SSP_READY;
error:
    br_ssp_cancel(rx);
    return failure;
}

int br_ssp_feed(struct br_ssp_rx *rx, const uint8_t *pdu, size_t len, uint8_t point[64])
{
    int result = br_ssp_feed_detail(rx, pdu, len, point);
    return result < 0 ? BR_SSP_ERROR : result;
}

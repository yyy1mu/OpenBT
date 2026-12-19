#include "ad9361.h"
#include "platform.h"
#include "obc_profiles.h"
#include <string.h>

int obc_profiles_check(struct ad9361_rf_phy *phy,const struct obc_profiles *p,struct obc_matches *out)
{
    struct obc_matches matches={0};
    if (!out) return -EINVAL;
    *out=matches;
    if (!phy || !phy->pdata || !p) return -EINVAL;
    for (unsigned d=0;d<2;d++) {
        const struct clk *ref=phy->clks[d ? TX_REFCLK : RX_REFCLK];
        if (!ref || !ref->rate || !phy->pdata->trx_fastlock_pinctrl_en[d] ||
            phy->fastlock.exit_pending[d] || phy->fastlock.current_profile[d]!=8) return -EAGAIN;
        uint8_t alc[8]={0};
        for (unsigned i=0;i<8;i++) {
            if (i==6) continue;
            unsigned w=i==7 ? 0 : i;
            const struct ad9361_fastlock_entry *entry=&phy->fastlock.entry[d][i];
            if (entry->flags!=FASTLOOK_INIT) return -EAGAIN;
            uint8_t v[16];
            int rc=ad9361_fastlock_save(phy,d,i,v);
            if (rc<0) return rc;
            if (memcmp(v,p->data[d][w],15) || v[15]!=entry->alc_written ||
                (i!=7 && v[15]!=p->data[d][w][15])) return -EIO;
            uint64_t hz=ad9361_fastlock_frequency(ref->rate,v);
            uint64_t expected=2408000000ULL+13000000ULL*w;
            if (hz<expected-8 || hz>expected+8) return -EIO;
            alc[i]=v[15]>>1;
            for (unsigned j=0;j<i;j++) if (j!=6 && alc[j]==alc[i]) {
                matches.mask[d][i]|=1u<<j;
                matches.mask[d][j]|=1u<<i;
            }
        }
    }
    *out=matches;
    return 0;
}

#include "ad9361.h"
#include "platform.h"
#include "obc_dac.h"
#include "obc_lock.h"
#include "obc_load.h"
#include "obc_platform.h"

enum { PARK_MDB=89750, BR_TX1_MDB=10000 };

static int verify_attenuation(struct ad9361_rf_phy *phy,int tx1,struct obc_tx_readback *out)
{
    int rc=0;
    for (unsigned i=0;i<2;i++) {
        int value=ad9361_get_tx_atten(phy,i+1);
        if (out && value>=0 && value<=PARK_MDB && value%250==0) {
            out->code[i]=(uint16_t)(value/250);
            out->valid|=1u<<i;
        }
        if (!rc && value!=(i?PARK_MDB:tx1)) rc=value<0 ? value : -EIO;
    }
    return rc;
}

int obc_diag_attenuate(struct ad9361_rf_phy *phy)
{
    int rc=ad9361_set_tx_atten(phy,PARK_MDB,true,true,true);
    return rc ? rc : verify_attenuation(phy,PARK_MDB,NULL);
}

static int verify_latch(struct ad9361_rf_phy *phy,int tx1,struct obc_tx_readback *out)
{
    int policy=ad9361_spi_read(phy->spi,REG_TX_ATTEN_OFFSET);
    if (policy<0) return policy;
    int sticky=!!(policy&MASK_CLR_ATTEN_UPDATE);
    uint64_t start=obc_timer_ticks();
    for (unsigned i=0;i<1024 && obc_timer_ticks()-start<OBC_TICKS_PER_SECOND/1000u;i++) {
        int reg=ad9361_spi_read(phy->spi,REG_TX2_DIG_ATTEN);
        if (reg<0) return reg;
        if (!!(reg&IMMEDIATELY_UPDATE_TPC_ATTEN)==sticky) return verify_attenuation(phy,tx1,out);
        if (sticky) return -EIO;
    }
    return -ETIMEDOUT;
}

int obc_air_tx_begin(struct ad9361_rf_phy *phy,struct obc_tx_readback *out)
{
    if (!out) return -EINVAL;
    *out=(struct obc_tx_readback){0};
    if (!phy || !phy->spi || obc_dac_idle()) return -EINVAL;
    int rc=verify_attenuation(phy,PARK_MDB,NULL);
    if (!rc) rc=ad9361_set_tx_atten(phy,BR_TX1_MDB,true,false,true);
    return rc ? rc : verify_latch(phy,BR_TX1_MDB,out);
}

int obc_air_tx_end(struct ad9361_rf_phy *phy,struct obc_tx_readback *out)
{
    if (!out) return -EINVAL;
    *out=(struct obc_tx_readback){0};
    if (!phy || !phy->spi) return -EINVAL;
    int rc=ad9361_set_tx_atten(phy,PARK_MDB,true,true,true);
    return rc ? rc : verify_latch(phy,PARK_MDB,out);
}

int obc_leave_windows(struct ad9361_rf_phy *phy)
{
    int bad=obc_dac_mute()!=0;
    if (!obc_lock_park()) bad=1;
    if (!phy || !phy->spi || !phy->pdata) return -EINVAL;
    if (obc_diag_attenuate(phy)) bad=1;
    for (unsigned d=0;d<2;d++) {
        if ((phy->fastlock.current_profile[d] || phy->fastlock.exit_pending[d]) &&
            ad9361_fastlock_exit(phy,d)) bad=1;
        phy->pdata->trx_fastlock_pinctrl_en[d]=false;
    }
    if (obc_dac_idle()) bad=1;
    return bad ? -EIO : 0;
}

static int check_pll(struct ad9361_rf_phy *phy,unsigned d)
{
    int v=ad9361_spi_read(phy->spi,d ? REG_TX_CP_OVERRANGE_VCO_LOCK : REG_RX_CP_OVERRANGE_VCO_LOCK);
    return v<0 ? v : (v&VCO_LOCK) ? 0 : -EAGAIN;
}

static int drive_locks(struct spi_device *spi)
{
    int en=ad9361_spi_read(spi,REG_CTRL_OUTPUT_ENABLE);
    if (en<0) return en;
    int rc=ad9361_spi_write(spi,REG_CTRL_OUTPUT_POINTER,1);
    if (!rc) rc=ad9361_spi_write(spi,REG_CTRL_OUTPUT_ENABLE,en|0xc0);
    if (rc) return rc;
    if (ad9361_spi_read(spi,REG_CTRL_OUTPUT_POINTER)!=1 ||
        ad9361_spi_read(spi,REG_CTRL_OUTPUT_ENABLE)!=(en|0xc0)) return -EIO;
    return 0;
}

static int prepare(struct ad9361_rf_phy *phy,struct obc_load *s)
{
    struct obc_profiles p;
    struct refclk_scale *pll[]={phy->ref_clk_scale[RX_RFPLL_INT],phy->ref_clk_scale[TX_RFPLL_INT]};
    struct clk *ref[]={phy->clks[RX_REFCLK],phy->clks[TX_REFCLK]};
    if (!obc_lock_park() || obc_dac_idle()) return -EIO;
    for (unsigned d=0;d<2;d++) {
        s->dir=d;
        if (!pll[d] || !ref[d] || !ref[d]->rate || phy->fastlock.current_profile[d] ||
            phy->fastlock.exit_pending[d] || phy->pdata->trx_fastlock_pinctrl_en[d]) return -EINVAL;
    }
    s->phase=ATTEN;
    int rc=obc_diag_attenuate(phy);
    if (rc) return rc;
    for (unsigned i=0;i<=6;i++) {
        unsigned w=i==6 ? 0 : i;
        uint64_t hz=2408000000ULL+13000000ULL*w;
        s->slot=i==6 ? 7 : i;
        s->phase=TUNE;
        for (unsigned d=0;d<2;d++) {
            s->dir=d;
            rc=ad9361_rfpll_int_set_rate(pll[d],ad9361_to_clk(hz),ref[d]->rate);
            if (rc) return rc;
        }
        s->phase=CAPTURE;
        for (unsigned d=0;d<2;d++) {
            s->dir=d;
            uint8_t park[16];
            uint8_t *v=i==6 ? park : p.data[d][w];
            if ((rc=ad9361_fastlock_capture(phy,d,v))) return rc;
            if ((rc=check_pll(phy,d))) return rc;
            uint64_t actual=ad9361_fastlock_frequency(ref[d]->rate,v);
            if (actual<hz-8 || actual>hz+8) return -EIO;
        }
    }
    s->phase=LOCK_OUTPUT;
    if ((rc=drive_locks(phy->spi))) return rc;
    for (unsigned i=0;i<=6;i++) {
        s->phase=i==6 ? PARK : STORE;
        s->slot=i==6 ? 7 : i;
        for (unsigned d=0;d<2;d++) {
            s->dir=d;
            rc=ad9361_fastlock_load(phy,d,s->slot,p.data[d][i==6 ? 0 : i]);
            if (rc) return rc;
        }
    }
    s->phase=RECALL;
    for (unsigned d=0;d<2;d++) {
        s->dir=d;
        phy->pdata->trx_fastlock_pinctrl_en[d]=true;
        if ((rc=ad9361_fastlock_recall(phy,d,7))) return rc;
    }
    s->phase=CHECK;
    for (unsigned d=0;d<2;d++) {
        s->dir=d;
        if ((rc=check_pll(phy,d))) return rc;
    }
    if (obc_dac_idle() || !obc_lock_park()) return -EIO;
    return obc_profiles_check(phy,&p,&s->matches);
}

int obc_load_windows(struct ad9361_rf_phy *phy,struct obc_load *s)
{
    if (!s || !phy || !phy->pdata || !phy->spi) return -EINVAL;
    *s=(struct obc_load){.phase=PRECHECK};
    int rc=prepare(phy,s);
    if (rc) s->cleanup=obc_leave_windows(phy);
    else s->phase=READY;
    return rc;
}

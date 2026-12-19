#include "obc_temp.h"
#include "xadcps.h"
#include "xparameters.h"
#include "sleep.h"
#include <errno.h>
static XAdcPs xadc;
int obc_sensor_init(void)
{
    XAdcPs_Config *cfg=XAdcPs_LookupConfig(XPAR_XADCPS_0_DEVICE_ID);
    if (!cfg || XAdcPs_CfgInitialize(&xadc,cfg,cfg->BaseAddress)!=XST_SUCCESS) return -ENODEV;
    XAdcPs_SetSequencerMode(&xadc,XADCPS_SEQ_MODE_SAFE);
    XAdcPs_SetAdcClkDivisor(&xadc,32);
    XAdcPs_SetAvg(&xadc,XADCPS_AVG_16_SAMPLES);
    if (XAdcPs_SetSeqChEnables(&xadc,XADCPS_SEQ_CH_TEMP|XADCPS_SEQ_CH_CALIB)!=XST_SUCCESS ||
        XAdcPs_SetSeqAvgEnables(&xadc,XADCPS_SEQ_CH_TEMP)!=XST_SUCCESS) return -EIO;
    XAdcPs_SetSequencerMode(&xadc,XADCPS_SEQ_MODE_CONTINPASS);
    usleep(100000);
    return 0;
}
int obc_sensor_read(int32_t *mc)
{
    if (XAdcPs_GetSequencerMode(&xadc)!=XADCPS_SEQ_MODE_CONTINPASS ||
        !(XAdcPs_GetSeqChEnables(&xadc)&XADCPS_SEQ_CH_TEMP)) return -EIO;
    uint16_t raw=XAdcPs_GetAdcData(&xadc,XADCPS_CH_TEMP);
    if (!raw || raw==UINT16_MAX) return -EIO;
    *mc=(int32_t)(XAdcPs_RawToTemperature(raw)*1000.0f);
    return 0;
}

#include "obc_ref.h"
#include "xgpiops.h"
extern XGpioPs gpio_instance;
int obc_pad(unsigned pin)
{
    return (int)XGpioPs_ReadPin(&gpio_instance,pin);
}

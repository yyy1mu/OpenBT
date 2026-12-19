#include "obc_ref.h"
#include "obc_board.h"
#include "platform.h"
#include "parameters.h"
int obc_peripherals_init(void)
{
    if (gpio_init(GPIO_DEVICE_ID) != 0) return -EIO;
    gpio_set_value(GPIO_RESET_PIN, 0);
    gpio_direction(GPIO_RESET_PIN, 1);
    int rc = spi_init(SPI_DEVICE_ID, 1, 0);
    return rc ? rc : obc_ref_init();
}

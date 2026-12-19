#include "service.h"
#include "obc_safe.h"

int main(void)
{
    if (!obc_boot()) {
        while (!obc_service()) {}
    }
    for (;;) {
        if (obc_safe_check()) obc_safe_init();
    }
}

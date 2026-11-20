#include <stdio.h>
#include "pico/stdlib.h"
#include "ssd1309.h"
#include "hardware/adc.h"

void init_adc() {
    adc_init();
    // Make sure GPIO is high-impedance, no pullups etc
    adc_gpio_init(26); // ADC0
    adc_gpio_init(27); // ADC1
    adc_gpio_init(28); // ADC2
}

int main()
{
    stdio_init_all();

    // Configure Feather ADCs
    init_adc();

    // Feather VCC and GND pins used for pot VCC and GND

    // initialise the interface and reset the display
    uint8_t height = 64;
    uint8_t width = 128;
    SSD1309 oled(height, width);

    if (!oled.init()) {
        printf("OLED init failed!!\n");
        return 1;
    }

    int previous_percentage0 = -1;
    int previous_percentage1 = -1;
    int previous_percentage2 = -1;

    while (true) {

        // Read pot value from ADC 0
        adc_select_input(0);
        uint16_t result0 = adc_read();

        // Read pot value from ADC 1
        adc_select_input(1);
        uint16_t result1 = adc_read();

        // Read pot value from ADC 2
        adc_select_input(2);
        uint16_t result2 = adc_read();

        // Convert to percentage and store
        int percentage0 = (int)((result0 / 4095.0) * 100);
        int percentage1 = (int)((result1 / 4095.0) * 100);
        int percentage2 = (int)((result2 / 4095.0) * 100);

        // Buffer used to write to OLED
        char buf0[5];
        char buf1[5];
        char buf2[5];

        // Avoid unnecessary SPI writes
        if (percentage0 != previous_percentage0 ||
            percentage1 != previous_percentage1 ||
            percentage2 != previous_percentage2) {

            oled.clear_buffer();

            // Draw all three percentages
            snprintf(buf0, 5, "%3d%%", percentage0);
            oled.draw_string(buf0, 5, 48);
            snprintf(buf1, 5, "%3d%%", percentage1);
            oled.draw_string(buf1, 48, 48);
            snprintf(buf2, 5, "%3d%%", percentage2);
            oled.draw_string(buf2, 91, 48);

            // Draw all three gauges
            oled.draw_gauge(percentage0, 21, 35, 17);
            oled.draw_gauge(percentage1, 64, 35, 17);
            oled.draw_gauge(percentage2, 107, 35, 17);

            if (oled.update_display()) {
                previous_percentage0 = percentage0;
                previous_percentage1 = percentage1;
                previous_percentage2 = percentage2;
            }
        }

        // Short delay to ensure smooth and complete transmission to OLED
        sleep_ms(20);
    }
    
}


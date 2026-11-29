// spi_test.cpp - Pico 2 sends 16-bit SPI words to zybo_codec/spi_test
//
//   signal  Pico pin  GPIO   Zybo
//   CS      pin 22    GP17   JE1
//   MOSI    pin 25    GP19   JE2
//   SCK     pin 24    GP18   JE4
//   GND     pin 23    GND    JE5
//
// spi0, mode 0, MSB first. CS is a plain GPIO, not the SPI peripheral's CSn,
// which would rise between words in mode 0 and split multi-word frames.
//
// USB serial console:
//   a   send 0x00AF (LD0 should flash)
//   x   send 0x1234 (LD1 should flash)
//   r   repeat 0x00AF every 500 ms on/off
//   f   SCK 1 MHz / 10 MHz

#include <cstdio>
#include "pico/stdlib.h"
#include "hardware/spi.h"

constexpr uint kCs   = 17;
constexpr uint kSck  = 18;
constexpr uint kMosi = 19;

static spi_inst_t *const kSpi = spi0;

static void send(uint16_t w) {
    gpio_put(kCs, 0);
    spi_write16_blocking(kSpi, &w, 1);
    gpio_put(kCs, 1);
    printf("0x%04X\n", w);
}

int main() {
    stdio_init_all();

    gpio_init(kCs);
    gpio_put(kCs, 1);
    gpio_set_dir(kCs, GPIO_OUT);

    uint baud = spi_init(kSpi, 1000000);
    spi_set_format(kSpi, 16, SPI_CPOL_0, SPI_CPHA_0, SPI_MSB_FIRST);
    gpio_set_function(kSck, GPIO_FUNC_SPI);
    gpio_set_function(kMosi, GPIO_FUNC_SPI);

    bool repeating = false;
    absolute_time_t next = get_absolute_time();

    while (true) {
        int c = getchar_timeout_us(0);

        if (c == 'a') {
            send(0x00AF);
        } else if (c == 'x') {
            send(0x1234);
        } else if (c == 'r') {
            repeating = !repeating;
            printf(repeating ? "repeat on\n" : "repeat off\n");
        } else if (c == 'f') {
            baud = spi_set_baudrate(kSpi, baud < 5000000 ? 10000000 : 1000000);
            printf("SCK %u Hz\n", baud);
        }

        if (repeating && time_reached(next)) {
            send(0x00AF);
            next = make_timeout_time_ms(500);
        }
    }
}

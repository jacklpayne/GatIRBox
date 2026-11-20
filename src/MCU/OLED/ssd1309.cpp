// Referenced ssd1309_spi example code from pico-examples repo (most functions are copied from this repo code):
// https://github.com/raspberrypi/pico-examples/tree/master/spi/ssd1309_spi

#include "ssd1309.h"
#include "pico/stdlib.h"
#include "hardware/spi.h"
#include "ctype.h"
#include "ssd1309_font.h"
#include <cmath> // For trigonometric functions
#include <cstring> // For memset

// GPIO Pins
#define SPI_DEVICE      spi0
#define PIN_CS          1           // chip select (active low)
#define PIN_SCK         18          // SPI clock
#define PIN_MOSI        19          // SPI data transmit (MOSI)
#define PIN_DC          10          // data/command mode (low for command)
#define PIN_R           11          // reset (active low)

// ssd1309 accepts a maximum SPI clock rate of 10 Mbit/sec
#define SPI_BITRATE     1 * 1000 * 1000

// modes for the data/command pin
#define DC_COMMAND_MODE 0
#define DC_DATA_MODE    1

constexpr double PI = 3.14159265358979323846; // Define PI constant for angle calculations

SSD1309::SSD1309(uint8_t height, uint8_t width) {
    this->height = height;
    this->width = width;

    memset(framebuffer, 0, sizeof(framebuffer));
}

bool SSD1309::send_command(uint8_t cmd_byte) {
    gpio_put(PIN_DC, DC_COMMAND_MODE);

    int bytes_written = spi_write_blocking(SPI_DEVICE, &cmd_byte, 1);

    return bytes_written == 1;
}

bool SSD1309::send_data(uint8_t data_byte) {
    gpio_put(PIN_DC, DC_DATA_MODE);

    int result = spi_write_blocking(SPI_DEVICE, &data_byte, 1);

    return result == 1;
}

bool SSD1309::set_cursor_pos(unsigned int text_row, unsigned int text_col) {  
    // Make sure requested values are within bounds
    if (text_row >= height / 8 ||
        text_col >= width / 8) {
        return false;
    }

    uint col = text_col * 8;

    if (!send_command(0xb0 + (text_row & 0x07))) {      // set the text row ('page') start address
        return false;
    }

    if (!send_command(col & 0x0f)) {                    // set the column start address (low nibble)
        return false;
    }

    if (!send_command(0x10 + ((col & 0xf0) >> 4))) {    // set the column start address (high nibble)
        return false;
    }

    return true;
}

bool SSD1309::display_char(char c) {
    uint font_index = FONT_INDEX_SPACE;             // default (space)
    c = toupper(c);
    if (isalpha(c)) {
        font_index = c - 'A' + FONT_INDEX_A;        // a-z and A-Z
    } else if (isdigit(c)) {
        font_index = c - '0' + FONT_INDEX_0;        // 0-9
    }
    else if (c == '%') {                            
        font_index = FONT_INDEX_PERCENT;            // %
    }

    gpio_put(PIN_DC, DC_DATA_MODE);

    int result = spi_write_blocking(SPI_DEVICE, &(font[font_index * 8]), 8);

    return result == 8;
}

bool SSD1309::display_string(const char *str) {
    if (str == nullptr) {
        return false;
    }

    while (*str) {
        if (!display_char(*str)) {
            return false;
        }
        str++;
    }

    return true;
}

bool SSD1309::clear(void) {
    const uint8_t buffer[128] = {}; // Empty buffer used to clear rows

    // Iterate through rows
    for (int text_row = 0; text_row < (this->height / 8); text_row += 1) {
        if (!set_cursor_pos(text_row, 0)) {
            return false;
        }
        
        // Clear row
        gpio_put(PIN_DC, DC_DATA_MODE);
        int result = spi_write_blocking(SPI_DEVICE, buffer, sizeof(buffer));
        if (result != static_cast<int>(sizeof(buffer))) {
            return false;
        }
    }

    // Reset cursor back to origin
    if (!set_cursor_pos(0, 0)) {
        return false;
    }

    return true;
}

bool SSD1309::init(void) {
    // Initialize SPI and check configured baud rate
    uint actual_baudrate = spi_init(SPI_DEVICE, SPI_BITRATE);

    if (actual_baudrate == 0 || actual_baudrate > SPI_BITRATE) {
        return false;
    }

    // Configure SPI mode 0, 8-bit data, MSB first
    spi_set_format(SPI_DEVICE, 8, SPI_CPOL_0, SPI_CPHA_0, SPI_MSB_FIRST); // mode 0

    // Configure and initialise our interface pins
    gpio_set_function(PIN_CS,   GPIO_FUNC_SPI);
    gpio_set_function(PIN_SCK,  GPIO_FUNC_SPI);
    gpio_set_function(PIN_MOSI, GPIO_FUNC_SPI);
    gpio_init(PIN_R);
    gpio_set_dir(PIN_R, GPIO_OUT);
    gpio_init(PIN_DC);
    gpio_set_dir(PIN_DC, GPIO_OUT);

    // Send an active-low reset pulse to the display
    gpio_put(PIN_R, 0);
    sleep_ms(1);
    gpio_put(PIN_R, 1);

    // Allow time for the OLED to recover from reset
    sleep_ms(1);

    // Got these commands from the ssd1309 datasheet w help from AI.
    // Display OFF
    if (!send_command(0xAE)) return false;

    // Disable scrolling
    if (!send_command(0x2E)) return false;

    // Explicitly select page addressing mode
    if (!send_command(0x20)) return false;
    if (!send_command(0x02)) return false;

    // Set display start line to 0
    if (!send_command(0x40)) return false;

    // Set display offset to 0
    if (!send_command(0xD3)) return false;
    if (!send_command(0x00)) return false;

    // Set multiplex ratio for 64-pixel height
    if (!send_command(0xA8)) return false;
    if (!send_command(0x3F)) return false;

    // Follow RAM contents
    if (!send_command(0xA4)) return false;

    // Normal display (not inverted)
    if (!send_command(0xA6)) return false;

    // Initialize GDDRAM with cleared framebuffer
    clear_buffer();
    if (!update_display()) return false;

    // Display ON
    if (!send_command(0xAF)) return false;

    return true;
}

// --------- Experimenting with framebuffer drawing functions ---------

// Referenced: https://github.com/mbober1/RPi-Pico-SSD1309-library/blob/master/SSD1309.cpp#L125
void SSD1309::draw_pixel(int x, int y, bool on) {
    if (x >= width || x < 0 || y >= height || y < 0) {
        return; // Out of bounds
    }

    uint16_t byte_index = (y / 8) * width + x;
    uint8_t bit_mask = 1 << (y % 8);

    if (on) {
        framebuffer[byte_index] |= bit_mask; // Set the bit
    } else {
        framebuffer[byte_index] &= ~bit_mask; // Clear the bit
    }
}

bool SSD1309::update_display() {
    // Iterate through every 8-pixel-high page
    for (uint8_t page = 0; page < height / 8; page++) {

        // Set the SSD1309 page and reset the column to zero
        if (!set_cursor_pos(page, 0)) {
            return false;
        }

        // Switch from command mode to data mode
        gpio_put(PIN_DC, DC_DATA_MODE);

        // Pointer to the beginning of the current page
        const uint8_t *page_ptr = &framebuffer[page * width];

        // Transmit the current page to the OLED
        int result = spi_write_blocking(
            SPI_DEVICE,
            page_ptr,
            width
        );

        // Verify that the entire page was written
        if (result != width) {
            return false;
        }
    }

    // All pages successfully transmitted
    return true;
}

void SSD1309::clear_buffer() {
    memset(framebuffer, 0, sizeof(framebuffer));
}


// Reformat functions for displaying char/string to work with framebuffer

void SSD1309::draw_char(char c, uint16_t x, uint16_t y) {
    if (x + 8 > width || y + 8 > height) { // Need to update to prevent clipping of characters that are partially off-screen
        return; // Out of bounds
    }

    uint font_index = FONT_INDEX_SPACE;             // default (space)
    c = toupper(c);
    if (isalpha(c)) {
        font_index = c - 'A' + FONT_INDEX_A;        // a-z and A-Z
    } else if (isdigit(c)) {
        font_index = c - '0' + FONT_INDEX_0;        // 0-9
    }
    else if (c == '%') {                            
        font_index = FONT_INDEX_PERCENT;            // %
    }

    // Draw the character to the framebuffer
    for (int i = 0; i < 8; i++) {
        uint8_t column_data = font[font_index * 8 + i];
        for (int j = 0; j < 8; j++) {
            bool pixel_on = (column_data >> j) & 0x01;
            draw_pixel(x + i, y + j, pixel_on);
        }
    }
}

void SSD1309::draw_string(const char *str, uint16_t x, uint16_t y) {
    if (str == nullptr) {
        return;
    }

    while (*str) {
        draw_char(*str, x, y);
        x += 8; // Move to the next character position
        str++;
    }
}

// GFX functions

// Used Bresenham's line algorithm found while reading: https://gamedev.stackexchange.com/questions/71299/how-do-you-draw-a-straight-line-between-two-points-in-a-bitmap
void SSD1309::draw_line(int x0, int y0, int x1, int y1) {

    int dx = abs(x1 - x0);
    int sx = x0 < x1 ? 1 : -1;

    int dy = -abs(y1 - y0);
    int sy = y0 < y1 ? 1 : -1;

    int error = dx + dy;

    while (true) {

        draw_pixel(x0, y0, true);

        if (x0 == x1 && y0 == y1) {
            break;
        }

        int e2 = 2 * error;

        if (e2 >= dy) {
            error += dy;
            x0 += sx;
        }

        if (e2 <= dx) {
            error += dx;
            y0 += sy;
        }
    }
}


// Reference: https://www.geeksforgeeks.org/computer-graphics/scan-conversion-methods-of-circle-and-circle-generation-algorithms/
void SSD1309::draw_arch(uint16_t x_centre, uint16_t y_centre, uint16_t r) {
    int x = 0;
    int y = r;
    int d = 3 - 2 * r;

    while (x <= y) {

        // Draw the four symmetric points
        // belonging to the upper semicircle
        draw_pixel(x_centre + x, y_centre - y, true);
        draw_pixel(x_centre - x, y_centre - y, true);

        draw_pixel(x_centre + y, y_centre - x, true);
        draw_pixel(x_centre - y, y_centre - x, true);

        if (d < 0) {
            d += 4 * x + 6;
        } else {
            d += 4 * (x - y) + 10;
            y--;
        }

        x++;
    }
}

void SSD1309::draw_gauge(int percentage, int x_centre, int y_centre, int r) {
    // Draw the gauge background (arch)
    draw_arch(x_centre, y_centre, r);

    // Calculate the angle for the percentage
    float angle = 180.0f - (percentage / 100.0f) * 180.0f; // Convert percentage to angle (0-180 degrees)

    int needle_r = r - 4; // Needle length slightly shorter than the radius of the gauge

    // Calculate the end point of the needle
    int x_end = x_centre + needle_r * cos(angle * PI / 180.0);
    int y_end = y_centre - needle_r * sin(angle * PI / 180.0); // Subtract because y increases downwards

    // Draw the needle
    draw_line(x_centre, y_centre, x_end, y_end);
}

// Referenced ssd1309_spi example code from pico-examples repo:
// https://github.com/raspberrypi/pico-examples/tree/master/spi/ssd1309_spi

#include <stdint.h>
#include <cstdint>

#ifndef SSD1309_H
#define SSD1309_H

class SSD1309 {

    private:

        // Display dimensions (For our OLED, 128x64)
        uint8_t height, width;
        uint8_t framebuffer[1024]; // Assuming 128x64 display with 1-bit per pixel

    public:

        // Constructor
        SSD1309(uint8_t height, uint8_t width);

        // initialise the SPI interface and reset the display
        bool init(void);

        // clear the display
        bool clear(void);

        // display a single text character at the cursor position
        bool display_char(char c);

        // display a null-terminated string at the cursor position
        bool display_string(const char *str);

        // set the text cursor position (row, col)
        //
        // `row` is the text row, from 0 (top) to (this->height / 8) - 1
        // `col` is the text column, from 0 (left) to (this->width / 8) - 1
        bool set_cursor_pos(unsigned int text_row, unsigned int text_col);

        // send a data byte to the display
        bool send_data(uint8_t data_byte);

        // send a command byte to the display
        bool send_command(uint8_t cmd_byte);

        // Experimenting with framebuffer drawing functions

        // Draw to a pixel in the framebuffer (0,0 is top left)
        void draw_pixel(int x, int y, bool on);

        // Update the display with the contents of the framebuffer
        bool update_display();

        // Clear the framebuffer
        void clear_buffer();

        // Draw a character at a specific pixel position
        void draw_char(char c, uint16_t x, uint16_t y);

        // Draw a string at a specific pixel position
        void draw_string(const char *str, uint16_t x, uint16_t y);

        // Draw a line between two points
        void draw_line(int x0, int y0, int x1, int y1);

        // Draw an arch with a given center and radius
        void draw_arch(uint16_t x_centre, uint16_t y_centre, uint16_t r);

        // Draw a gauge with a given percentage
        void draw_gauge(int percentage, int x_centre, int y_centre, int r);

        // Getter for framebuffer
        const uint8_t* get_framebuffer() const {
            return framebuffer;
        }
};

#endif

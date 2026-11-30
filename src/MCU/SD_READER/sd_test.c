#include <stdio.h>
#include <stdlib.h>
#include "f_util.h"
#include "ff.h"
#include "pico/stdlib.h"
#include "my_rtc.h"
#include "hw_config.h"
#include "pico/stdio_usb.h"

#define CS = 21;
//TODO create functions for transfer logic, add functionality for the new struct, generally clean up code
struct currentIr{
    char name;
    bool mixChanged;
    uint16_t newMixed;
    bool irChanged;
    uint16_t newIr;
};


int main() {
    stdio_init_all();

    while (!stdio_usb_connected()) {  // need to comment out when running uart or just without pUTTY in general
        sleep_ms(100);
    }
    sleep_ms(500);

    time_init();


    gpio_init(CS);
    gpio_set_dir(CS, GPIO_OUT);
    gpio_put(CS, 1);

    //spi_set_format(spi1, 16, SPI_CPOL_0, SPI_CPHA_0, SPI_MSB_FIRST);


    sd_card_t *pSD = sd_get_by_num(0);
    FRESULT fr = f_mount(&pSD->state.fatfs, "", 1);
    if (FR_OK != fr) panic("f_mount error: %s (%d)\n", FRESULT_str(fr), fr);;

    DIR dir;
    FILINFO info;

    FILINFO saved_dir[64] = {0};
    int saved_count = 0;

    fr = f_opendir(&dir, "/");
    if (fr != FR_OK) {
        printf("f_opendir error: %s (%d)\n", FRESULT_str(fr), fr);
    }
    else {
        fr = f_readdir(&dir, &info);
        while (true) {
            fr = f_readdir(&dir, &info);
            if (fr != FR_OK || info.fname[0] == 0) break;
            saved_dir[saved_count] = info;
            saved_count++;
        }
        f_closedir(&dir);
    }
    
        printf("File options:\n");
        for(int i = 0; i < saved_count; i++){
            printf("%d. %s\n", i + 1, saved_dir[i].fname);
        }
    while(true){
        int choice = -1;
        while(true){
            printf("Enter file number: \n");
            fflush(stdout);

            if (scanf("%d", &choice) != 1) {
                printf("\nInvalid input\n");
                choice = -1;
            } else {
                choice--;
                info = saved_dir[choice];
                break;
            }

            if (choice < 0 || choice >= saved_count) {
                printf("\nInvalid choice\n");
            }
        }

        FIL fil;
        uint8_t buf[300*1024];
        UINT bytes_read = 0;

        if (info.fsize > 300*1024) {
            printf("file too big (%lu)\n", (unsigned long)info.fsize);
            continue;
        }
        fr = f_open(&fil, info.fname, FA_READ);
        if(fr != FR_OK) {
            printf("f_open error: %s (%d)\n", FRESULT_str(fr), fr);
        }
        else {
            fr = f_read(&fil, buf, info.fsize, &bytes_read);
            // printf("Header");
            // for (UINT i = 44; i < bytes_read-44; i++) {
            //     printf("%02X ", buf[i]);  // dont need to print when not using any kind of serial monitor
            //     if ((i + 1) % 4 == 0) printf("\n");
            // }

            UINT nz = 0;
            for (UINT i = 44; i < bytes_read; i++) if (buf[i]) nz++;
            printf("read %u bytes, %u nonzero\n", bytes_read, nz);

            uint16_t testBuf[2] = {0x00, 0xAF};
            gpio_put(CS, 0);
            //spi_write16_blocking(spi0, testBuf, 2);
            buf[43] = 0b10101010;
            spi_write_blocking(spi0, buf + 43, 1);
            spi_write_blocking(spi0, buf + 44, bytes_read - 44);
            gpio_put(CS, 1);
        }
        f_close(&fil);
    }
    f_unmount("");
}

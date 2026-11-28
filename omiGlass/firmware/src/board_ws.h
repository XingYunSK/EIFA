#ifndef BOARD_WS_H
#define BOARD_WS_H

// Waveshare ESP32-S3-CAM-OV5640 support: shared I2C bus and CH32V003 IO
// expander (camera power-down, amplifier, SD DAT3/CS, status LED).

#include <stdbool.h>
#include <stdint.h>

#include "config.h"

#ifdef BOARD_WAVESHARE_S3_CAM

// Creates the shared I2C master bus on BOARD_I2C_PORT and writes the expander's
// initial levels. Must run before the camera and microphone are started.
bool board_init();

bool board_i2c_write(uint8_t addr, uint8_t reg, uint8_t value);
bool board_i2c_read(uint8_t addr, uint8_t reg, uint8_t *value);

// Camera power through EXIO3 (high = power-down).
bool board_camera_power(bool on);

// Status LED through EXIO6 (high = on).
void board_led(bool on);

#endif // BOARD_WAVESHARE_S3_CAM

#endif // BOARD_WS_H

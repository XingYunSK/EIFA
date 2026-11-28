#include "board_ws.h"

#ifdef BOARD_WAVESHARE_S3_CAM

#include <Arduino.h>
#include <driver/i2c_master.h>

// CH32V003 register protocol from Waveshare's io_extension example.
static const uint8_t kExpanderAddr = 0x24;
static const uint8_t kDirectionReg = 0x02;
static const uint8_t kOutputReg = 0x03;
static const uint8_t kPwmReg = 0x05;

static const uint8_t kResetPins = BIT0 | BIT1;
static const uint8_t kSdCsPin = BIT2;     // EXIO2: keep high so the SD card stays idle
static const uint8_t kCameraPwdnPin = BIT3; // EXIO3: high = camera powered down
static const uint8_t kAmpPin = BIT4;      // EXIO4: amplifier, unused (low = off)
static const uint8_t kLedPin = BIT6;      // EXIO6: status LED

static i2c_master_bus_handle_t i2c_bus = nullptr;
static struct {
    uint8_t address;
    i2c_master_dev_handle_t handle;
} i2c_devices[] = {{kExpanderAddr, nullptr}, {ES7210_I2C_ADDR, nullptr}};
static uint8_t expander_output = 0;
static SemaphoreHandle_t expander_lock = nullptr;

static i2c_master_dev_handle_t device_handle(uint8_t addr)
{
    for (const auto &device : i2c_devices) {
        if (device.address == addr) {
            return device.handle;
        }
    }
    return nullptr;
}

bool board_i2c_write(uint8_t addr, uint8_t reg, uint8_t value)
{
    const auto device = device_handle(addr);
    if (device == nullptr) {
        return false;
    }
    const uint8_t data[2] = {reg, value};
    return i2c_master_transmit(device, data, sizeof(data), 50) == ESP_OK;
}

bool board_i2c_read(uint8_t addr, uint8_t reg, uint8_t *value)
{
    const auto device = device_handle(addr);
    if (device == nullptr) {
        return false;
    }
    return i2c_master_transmit_receive(device, &reg, 1, value, 1, 50) == ESP_OK;
}

static bool write_output(uint8_t value)
{
    if (!board_i2c_write(kExpanderAddr, kOutputReg, value)) {
        return false;
    }
    expander_output = value;
    return true;
}

static bool update_output(uint8_t mask, bool high)
{
    if (expander_lock == nullptr) {
        return false;
    }
    xSemaphoreTake(expander_lock, portMAX_DELAY);
    const uint8_t next = high ? (expander_output | mask) : (expander_output & ~mask);
    const bool ok = next == expander_output || write_output(next);
    xSemaphoreGive(expander_lock);
    return ok;
}

bool board_init()
{
    i2c_master_bus_config_t conf = {};
    conf.i2c_port = BOARD_I2C_PORT;
    conf.sda_io_num = (gpio_num_t) BOARD_I2C_SDA;
    conf.scl_io_num = (gpio_num_t) BOARD_I2C_SCL;
    conf.clk_source = I2C_CLK_SRC_DEFAULT;
    conf.glitch_ignore_cnt = 7;
    conf.flags.enable_internal_pullup = true;
    esp_err_t err = i2c_new_master_bus(&conf, &i2c_bus);
    if (err != ESP_OK) {
        Serial.printf("Board: I2C init failed: %s\n", esp_err_to_name(err));
        return false;
    }

    for (auto &device : i2c_devices) {
        i2c_device_config_t device_config = {};
        device_config.dev_addr_length = I2C_ADDR_BIT_LEN_7;
        device_config.device_address = device.address;
        device_config.scl_speed_hz = 400000;
        err = i2c_master_bus_add_device(i2c_bus, &device_config, &device.handle);
        if (err != ESP_OK) {
            Serial.printf("Board: I2C device 0x%02x init failed: %s\n", device.address, esp_err_to_name(err));
            return false;
        }
    }

    expander_lock = xSemaphoreCreateMutex();
    if (expander_lock == nullptr) {
        Serial.println("Board: IO expander mutex allocation failed");
        return false;
    }

    // Same sequence the xiaozhi creator-recorder-s3 board uses: pulse
    // EXIO0/1 reset while EXIO2 (SD CS) and the LED stay high, camera on.
    const uint8_t enable = kSdCsPin | kLedPin;
    bool ok = board_i2c_write(kExpanderAddr, kDirectionReg, 0xff);
    ok = ok && write_output(kResetPins | enable);
    delay(10);
    ok = ok && write_output(enable);
    delay(10);
    ok = ok && write_output(kResetPins | enable);
    ok = ok && board_i2c_write(kExpanderAddr, kPwmReg, 0);
    if (!ok) {
        Serial.println("Board: IO expander init failed");
        return false;
    }
    Serial.printf("Board: IO expander ready (output=0x%02x)\n", expander_output);
    return true;
}

bool board_camera_power(bool on)
{
    const bool ok = update_output(kCameraPwdnPin, !on);
    if (ok && on) {
        delay(10);
    }
    return ok;
}

void board_led(bool on)
{
    update_output(kLedPin, on);
}

#endif // BOARD_WAVESHARE_S3_CAM

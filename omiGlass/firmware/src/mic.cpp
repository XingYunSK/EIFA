#include "mic.h"

#include <driver/i2s.h>

#include "config.h"

// I2S configuration for PDM microphone
#define I2S_PORT I2S_NUM_0

// Static variables
static volatile bool mic_running = false;
static mic_data_handler audio_callback = nullptr;
static int16_t *i2s_read_buffer = nullptr;

#ifdef BOARD_WAVESHARE_S3_CAM
#include "board_ws.h"

// ES7210 runs as I2S slave in normal (non-TDM) mode with MIC1/MIC2 on the
// left/right slots. Register sequence follows esp_codec_dev's es7210.c
// (open, set_fs for 16-bit I2S, start). The left slot (MIC1) is used.
static bool es7210_write(uint8_t reg, uint8_t value)
{
    return board_i2c_write(ES7210_I2C_ADDR, reg, value);
}

static bool es7210_update(uint8_t reg, uint8_t mask, uint8_t value)
{
    uint8_t current = 0;
    if (!board_i2c_read(ES7210_I2C_ADDR, reg, &current)) {
        return false;
    }
    return es7210_write(reg, (current & ~mask) | (value & mask));
}

// mic_select(MIC1 | MIC2) without TDM.
static bool es7210_select_mic12()
{
    bool ok = true;
    for (uint8_t reg = 0x43; reg <= 0x46; reg++) {
        ok &= es7210_update(reg, 0x10, 0x00);
    }
    ok &= es7210_write(0x4b, 0xff);
    ok &= es7210_write(0x4c, 0xff);
    ok &= es7210_update(0x01, 0x0b, 0x00);
    ok &= es7210_write(0x4b, 0x00);
    ok &= es7210_update(0x43, 0x10, 0x10);
    ok &= es7210_update(0x44, 0x10, 0x10);
    ok &= es7210_write(0x12, 0x00);
    return ok;
}

static bool es7210_init()
{
    const uint8_t gain = ES7210_MIC_GAIN_DB / 3; // 3 dB steps up to 30 dB
    bool ok = true;
    // open()
    ok &= es7210_write(0x00, 0xff);
    ok &= es7210_write(0x00, 0x41);
    ok &= es7210_write(0x01, 0x3f);
    ok &= es7210_write(0x09, 0x30);
    ok &= es7210_write(0x0a, 0x30);
    ok &= es7210_write(0x23, 0x2a);
    ok &= es7210_write(0x22, 0x0a);
    ok &= es7210_write(0x20, 0x0a);
    ok &= es7210_write(0x21, 0x2a);
    ok &= es7210_update(0x08, 0x01, 0x00); // slave mode
    ok &= es7210_write(0x40, 0x43);
    ok &= es7210_write(0x41, 0x70); // MIC1/2 bias 2.87 V
    ok &= es7210_write(0x42, 0x70);
    ok &= es7210_write(0x07, 0x20);
    ok &= es7210_write(0x02, 0xc1);
    ok &= es7210_select_mic12();
    uint8_t clock_off = 0x34;
    ok &= board_i2c_read(ES7210_I2C_ADDR, 0x01, &clock_off);
    // set_fs(): 16-bit samples, standard I2S format
    ok &= es7210_update(0x11, 0xe3, 0x60);
    // start()
    ok &= es7210_write(0x01, clock_off);
    ok &= es7210_write(0x06, 0x00);
    ok &= es7210_write(0x40, 0x43);
    ok &= es7210_write(0x47, 0x08);
    ok &= es7210_write(0x48, 0x08);
    ok &= es7210_write(0x49, 0x08);
    ok &= es7210_write(0x4a, 0x08);
    ok &= es7210_select_mic12();
    ok &= es7210_write(0x40, 0x43);
    ok &= es7210_write(0x00, 0x71);
    ok &= es7210_write(0x00, 0x41);
    // set_in_channel_gain(MIC1, MIC2)
    ok &= es7210_update(0x43, 0x0f, gain);
    ok &= es7210_update(0x44, 0x0f, gain);
    return ok;
}

static void es7210_power_down()
{
    es7210_write(0x47, 0xff);
    es7210_write(0x48, 0xff);
    es7210_write(0x49, 0xff);
    es7210_write(0x4a, 0xff);
    es7210_write(0x4b, 0xff);
    es7210_write(0x4c, 0xff);
    es7210_write(0x40, 0xc0);
    es7210_write(0x01, 0x7f);
    es7210_write(0x06, 0x07);
}

// Stereo frames read from I2S before taking the left slot.
static int16_t *i2s_stereo_buffer = nullptr;
#endif

bool mic_start()
{
    if (mic_running) {
        Serial.println("Microphone already running");
        return true;
    }

#ifdef BOARD_WAVESHARE_S3_CAM
    Serial.println("Initializing ES7210 I2S microphone...");
    Serial.printf("  MCLK Pin: GPIO%d\n", MIC_I2S_MCLK_PIN);
    Serial.printf("  BCLK Pin: GPIO%d\n", MIC_I2S_BCLK_PIN);
    Serial.printf("  WS Pin: GPIO%d\n", MIC_I2S_WS_PIN);
    Serial.printf("  DATA Pin: GPIO%d\n", MIC_I2S_DIN_PIN);
#else
    Serial.println("Initializing I2S PDM microphone...");
    Serial.printf("  CLK Pin: GPIO%d\n", MIC_CLK_PIN);
    Serial.printf("  DATA Pin: GPIO%d\n", MIC_DATA_PIN);
#endif
    Serial.printf("  Sample Rate: %d Hz\n", MIC_SAMPLE_RATE);

    // Allocate buffer in PSRAM for better performance
    if (i2s_read_buffer == nullptr) {
        i2s_read_buffer = (int16_t *) ps_malloc(MIC_BUFFER_SAMPLES * sizeof(int16_t));
        if (i2s_read_buffer == nullptr) {
            Serial.println("Failed to allocate mic buffer in PSRAM!");
            // Try regular malloc as fallback
            i2s_read_buffer = (int16_t *) malloc(MIC_BUFFER_SAMPLES * sizeof(int16_t));
            if (i2s_read_buffer == nullptr) {
                Serial.println("Failed to allocate mic buffer!");
                return false;
            }
            Serial.println("Using regular RAM for mic buffer");
        } else {
            Serial.println("Using PSRAM for mic buffer");
        }
    }

#ifdef BOARD_WAVESHARE_S3_CAM
    if (i2s_stereo_buffer == nullptr) {
        i2s_stereo_buffer = (int16_t *) ps_malloc(MIC_BUFFER_SAMPLES * 2 * sizeof(int16_t));
        if (i2s_stereo_buffer == nullptr) {
            Serial.println("Failed to allocate stereo mic buffer!");
            return false;
        }
    }

    // ESP32 is I2S master and drives MCLK (256 * fs) for the ES7210.
    i2s_config_t i2s_config = {
        .mode = (i2s_mode_t) (I2S_MODE_MASTER | I2S_MODE_RX),
        .sample_rate = MIC_SAMPLE_RATE,
        .bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT,
        .channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT,
        .communication_format = I2S_COMM_FORMAT_STAND_I2S,
        .intr_alloc_flags = ESP_INTR_FLAG_LEVEL1,
        .dma_buf_count = 8,
        .dma_buf_len = 256,
        .use_apll = false,
        .tx_desc_auto_clear = false,
        .fixed_mclk = 0,
        .mclk_multiple = I2S_MCLK_MULTIPLE_256,
    };

    i2s_pin_config_t pin_config = {
        .mck_io_num = MIC_I2S_MCLK_PIN,
        .bck_io_num = MIC_I2S_BCLK_PIN,
        .ws_io_num = MIC_I2S_WS_PIN,
        .data_out_num = I2S_PIN_NO_CHANGE,
        .data_in_num = MIC_I2S_DIN_PIN,
    };
    Serial.printf("  ES7210 I2S: MCLK=%d BCLK=%d WS=%d DIN=%d\n", MIC_I2S_MCLK_PIN, MIC_I2S_BCLK_PIN,
                  MIC_I2S_WS_PIN, MIC_I2S_DIN_PIN);
#else
    // I2S configuration for PDM microphone
    i2s_config_t i2s_config = {
        .mode = (i2s_mode_t) (I2S_MODE_MASTER | I2S_MODE_RX | I2S_MODE_PDM),
        .sample_rate = MIC_SAMPLE_RATE,
        .bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT,
        .channel_format = I2S_CHANNEL_FMT_ONLY_LEFT,
        .communication_format = I2S_COMM_FORMAT_STAND_I2S,
        .intr_alloc_flags = ESP_INTR_FLAG_LEVEL1,
        .dma_buf_count = 8,
        .dma_buf_len = 256,
        .use_apll = false,
        .tx_desc_auto_clear = false,
        .fixed_mclk = 0,
    };

    // I2S pin configuration for XIAO ESP32S3 Sense PDM microphone
    i2s_pin_config_t pin_config = {
        .bck_io_num = I2S_PIN_NO_CHANGE,
        .ws_io_num = MIC_CLK_PIN,   // PDM CLK
        .data_out_num = I2S_PIN_NO_CHANGE,
        .data_in_num = MIC_DATA_PIN, // PDM DATA
    };
#endif

    // Install and configure I2S driver
    esp_err_t err = i2s_driver_install(I2S_PORT, &i2s_config, 0, NULL);
    if (err != ESP_OK) {
        Serial.printf("Failed to install I2S driver: %s\n", esp_err_to_name(err));
        return false;
    }

    err = i2s_set_pin(I2S_PORT, &pin_config);
    if (err != ESP_OK) {
        Serial.printf("Failed to set I2S pins: %s\n", esp_err_to_name(err));
        i2s_driver_uninstall(I2S_PORT);
        return false;
    }

    // Clear DMA buffers
    i2s_zero_dma_buffer(I2S_PORT);

#ifdef BOARD_WAVESHARE_S3_CAM
    // Configure the ADC after MCLK/BCLK are running.
    delay(10);
    if (!es7210_init()) {
        Serial.println("Failed to initialize ES7210!");
        i2s_driver_uninstall(I2S_PORT);
        return false;
    }
    Serial.println("ES7210 initialized");
#endif

    mic_running = true;
    Serial.println("Microphone started successfully");
    return true;
}

void mic_stop()
{
    if (!mic_running) {
        return;
    }

    Serial.println("Stopping microphone...");

#ifdef BOARD_WAVESHARE_S3_CAM
    es7210_power_down();
#endif
    i2s_stop(I2S_PORT);
    i2s_driver_uninstall(I2S_PORT);

    mic_running = false;
    Serial.println("Microphone stopped");
}

bool mic_is_running()
{
    return mic_running;
}

void mic_set_callback(mic_data_handler callback)
{
    audio_callback = callback;
}

void mic_process()
{
    if (!mic_running || i2s_read_buffer == nullptr) {
        return;
    }

    size_t bytes_read = 0;
#ifdef BOARD_WAVESHARE_S3_CAM
    esp_err_t err = i2s_read(I2S_PORT, i2s_stereo_buffer, MIC_BUFFER_SAMPLES * 2 * sizeof(int16_t), &bytes_read,
                             pdMS_TO_TICKS(20));
    if (err == ESP_OK && bytes_read > 0) {
        // Keep the left slot (MIC1) of each stereo frame.
        const size_t frames = bytes_read / (2 * sizeof(int16_t));
        for (size_t i = 0; i < frames; i++) {
            i2s_read_buffer[i] = i2s_stereo_buffer[2 * i];
        }
        bytes_read = frames * sizeof(int16_t);
    }
#else
    esp_err_t err =
        i2s_read(I2S_PORT, i2s_read_buffer, MIC_BUFFER_SAMPLES * sizeof(int16_t), &bytes_read, pdMS_TO_TICKS(20));
#endif

    if (err == ESP_OK && bytes_read > 0) {
        size_t samples_read = bytes_read / sizeof(int16_t);

        // Apply gain if needed
        if (MIC_GAIN != 1) {
            for (size_t i = 0; i < samples_read; i++) {
                int32_t sample = (int32_t) i2s_read_buffer[i] * MIC_GAIN;
                // Clamp to 16-bit range
                if (sample > 32767)
                    sample = 32767;
                if (sample < -32768)
                    sample = -32768;
                i2s_read_buffer[i] = (int16_t) sample;
            }
        }

        if (audio_callback != nullptr) {
            audio_callback(i2s_read_buffer, samples_read);
        }
    }
}

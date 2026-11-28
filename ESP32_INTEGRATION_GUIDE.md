# Omi 项目详细分析 & ESP32 对接指南

## 一、项目概述

**Omi** 是一款 AI 可穿戴设备，采用 nRF5340 SoC（双核 ARM Cortex-M33）架构。项目包含多个组件的固件和应用程序。

### 核心特性
- **音频处理**：使用 OPUS 1.2.1 编解码器进行实时音频压缩
- **蓝牙通信**：BLE 5.0 with 2M PHY，支持 MCUmgr OTA 固件升级
- **麦克风采集**：PDM 数字麦克风 + 硬件 AAD（T5838 活动检测）
- **存储方案**：
  - 生产版本：4 Gbit / 512 MB 焊接 SD NAND（原始扇区环形存储，无文件系统）
  - DevKit：SPI SD 卡（文件系统）
- **用户交互**：LED 指示灯、震动反馈、按键控制
- **电源管理**：电池监控、充电支持、深度睡眠

---

## 二、项目结构分析

```
omi/firmware/
├── omi/                      # 生产版本（nRF5340 CV1）
│   ├── src/                  # 源代码
│   │   ├── main.c           # 主程序入口
│   │   ├── mic.c            # PDM 麦克风处理
│   │   ├── led.c            # LED 控制
│   │   ├── haptic.c         # 震动控制
│   │   ├── battery.c        # 电池管理
│   │   ├── sd_card.c        # SD NAND 存储
│   │   ├── transport.c      # BLE 传输（蓝牙音频流）
│   │   ├── imu.c            # IMU 惯性传感器
│   │   ├── rtc.c            # 实时时钟
│   │   └── lib/             # 共享库（OPUS 编解码、事件系统等）
│   ├── omi.conf             # 编译配置
│   └── CMakeLists.txt       # 构建配置
│
├── devkit/                   # 开发套件版本（XIAO BLE Sense nRF52840）
│   ├── src/                  # DevKit 特定源代码
│   ├── overlay/              # DTS 覆盖文件（设备树）
│   ├── prj_*.conf           # 不同硬件配置
│   └── CMakePresets.json    # 构建预设
│
├── boards/                   # 自定义板卡定义
│   └── omi/
│       ├── omi_nrf5340_cpuapp.dts    # 应用核心设备树
│       ├── omi_nrf5340_cpunet.dts    # 网络核心设备树
│       └── pm_static.yml             # 分区管理
│
├── bootloader/               # MCUboot 引导程序
├── scripts/                  # 构建和 CI 脚本
├── test/                     # 测试项目
└── BUILD_AND_OTA_FLASH.md   # 构建和 OTA 指南
```

### 关键配置文件位置
- **构建系统**：Zephyr RTOS + nRF Connect SDK 2.9.0
- **编译工具**：CMake + Ninja + GCC ARM
- **主配置**：`omi/firmware/omi/omi.conf`（nRF5340）
- **DevKit 配置**：`omi/firmware/devkit/prj_xiao_ble_sense_devkitv2-adafruit.conf`

---

## 三、硬件架构详解

### 3.1 生产版本（CV1 - nRF5340）

```
┌─────────────────────────────────────────┐
│       nRF5340 DK Dual-Core SoC          │
├────────────────┬────────────────────────┤
│  App Core      │   Network Core         │
│  (Cortex-M33)  │   (Cortex-M33)         │
│  Main Logic    │   Bluetooth Stack      │
└────────────────┴────────────────────────┘
         │                      │
    ┌────▼─────────────────────▼────┐
    │  Shared SRAM (440 KB)          │
    │  Flash (1 MB)                  │
    └───────────────────────────────┘
         │
    ┌────▼─────────────────────────────────┐
    │  外部存储设备                         │
    ├─────────────────────────────────────┤
    │ • QSP NOR Flash (2 MB) - OTA 分区   │
    │ • SD NAND (4 Gbit) - 原始音频环     │
    │ • SPI NOR Flash - 配置存储          │
    └─────────────────────────────────────┘
         │
    ┌────▼─────────────────────────────────┐
    │  外设接口                            │
    ├─────────────────────────────────────┤
    │ • PDM (麦克风) → LSM6DS3TR-C (IMU) │
    │ • I2C2 → 传感器                     │
    │ • SPI3 → SD 卡、SPI Flash          │
    │ • GPIO → LED、按键、马达、电池      │
    │ • UART → 调试输出                   │
    └─────────────────────────────────────┘
```

#### 引脚映射（omi_nrf5340_cpuapp.dts）

| 功能 | 引脚 | 类型 | 说明 |
|------|------|------|------|
| LED (Red) | P0.2 | PWM | 充电状态 |
| LED (Green) | P0.1 | PWM | BLE 连接状态 |
| LED (Blue) | P0.0 | PWM | 启动/工作状态 |
| 按键 (User) | P0.26 | GPIO | 电源按钮（长按3s关机） |
| 电源控制 | P0.5 | GPIO | 深度睡眠关闭 |
| 马达 | P0.25 | GPIO | 震动反馈 |
| 电池读取 | P0.6 | ADC | 电池电压采样 |
| 充电状态 | P0.7 | GPIO | 充电检测 |
| PDM CLK | P1.4 | GPIO | 麦克风时钟控制 |
| PDM 阈值选择 | P1.5 | GPIO | 麦克风增益选择 |
| PDM 唤醒 | P1.2 | GPIO | 麦克风唤醒 |
| SD 卡电源 | P1.10 | GPIO | SD NAND 电源使能 |
| I2C2 (SCL/SDA) | P1.7/P1.6 | I2C | 传感器总线 |
| SPI3 (CLK/MOSI/MISO) | P1.14/P1.15/P1.14 | SPI | Flash 和 SD 通信 |
| UART0 | P1.1/P1.0 | UART | 调试串口 |

### 3.2 DevKit 版本（XIAO BLE Sense - nRF52840）

更小、更经济的开发板，使用 Seeed XIAO 基础架构：
- **处理器**：nRF52840（单核）
- **外部 SD**：通过 SPI 连接（不是焊接 NAND）
- **麦克风**：Adafruit BFF Audio 模块
- **调试**：USB 串口调试

配置文件：`devkit/prj_xiao_ble_sense_devkitv2-adafruit.conf`

---

## 四、关键代码模块解析

### 4.1 音频管道（Audio Pipeline）

```
PDM 麦克风采集
    ↓
Hardware AAD (T5838 - 活动检测)
    ↓
PCM 缓冲区 (int16_t)
    ↓
mic_handler() 回调
    ↓
OPUS 编解码 (codec_receive_pcm)
    ↓
BLE 数据包传输 (broadcast_audio_packets)
    ↓
离线存储 SD NAND (可选)
```

**关键函数**：
- `mic.c::mic_handler()` - 麦克风回调处理
- `codec.c::codec_receive_pcm()` - PCM 到 OPUS 编码
- `transport.c::broadcast_audio_packets()` - BLE 发送

### 4.2 蓝牙传输层

**文件**：`omi/src/lib/evt/ble.c` 和 `omi/src/transport.c`

特点：
- BLE 5.0 Peripheral（外设模式）
- MCUmgr SMP 协议支持 OTA 固件升级
- 自定义 GATT 特性用于音频流
- 动态连接间隔调整（iOS 15ms，Android 7ms）

### 4.3 存储系统

#### 生产版本（原始扇区环形存储）
- **位置**：SD NAND 原始扇区
- **格式**：444 字节记录，包含时间戳和打包的 OPUS 帧
- **操作**：INFO、READ、ADVANCE 命令
- **文件**：`omi/src/sd_card.c`（48K 代码）

#### DevKit 版本（文件系统）
- **位置**：SPI SD 卡
- **格式**：标准文件系统（EXT2 或 FAT）
- **操作**：标准文件 API

### 4.4 电源管理

**电池管理**：
- ADC 采样电压
- BLE 广播电池百分比
- 充电检测 GPIO
- 深度睡眠模式支持

**文件**：`omi/src/battery.c`

---

## 五、构建和编译流程

### 5.1 编译环境设置

```bash
# 1. 安装 nRF Connect SDK 2.9.0
nrfutil install toolchain-manager
nrfutil toolchain-manager install --ncs-version v2.9.0

# 2. 初始化工作空间
cd omi/firmware
mkdir -p v2.9.0 && cd v2.9.0
west init -m https://github.com/nrfconnect/sdk-nrf --mr v2.9.0
west update  # 下载约 1.5 GB

# 3. 返回固件目录
cd ../omi
cp omi.conf prj.conf
```

### 5.2 编译命令

```bash
# 进入 SDK 环境
nrfutil toolchain-manager launch --ncs-version v2.9.0 --shell

# 编译生产版本
west build -b omi/nrf5340/cpuapp ../omi --sysbuild \
  -- -DBOARD_ROOT=/full/path/to/firmware

# 编译 DevKit 版本
west build -b xiao_ble_sense ../devkit --sysbuild
```

### 5.3 编译输出

```
build/
├── dfu_application.zip        # OTA 包（用于 nRF Connect 应用）
├── merged.hex                 # 完整固件映像
├── merged_CPUNET.hex          # 网络核心固件
├── partitions.yml             # 内存分区布局
└── build_info.yml             # 构建配置摘要
```

---

## 六、ESP32 对接指南

### 6.1 为什么选择 ESP32？

**优势**：
- 成本低、资源丰富（Wi-Fi、BLE、更多 GPIO）
- 完善的开发生态（Arduino IDE、PlatformIO 支持）
- 易于原型设计和快速迭代
- 官方支持多个变体（ESP32、ESP32-S3、ESP32-C3）

**劣势相比 nRF5340**：
- 功耗略高（但仍可接受）
- 需要适配音频处理管道
- 缺少硬件 AAD（需软件实现）

### 6.2 对接架构（推荐方案）

```
┌──────────────────────────────┐
│    ESP32-S3 / ESP32-S3-Box   │  <- 选择有麦克风的变体
├──────────────────────────────┤
│  Processor: Dual-core, 240MHz │
│  RAM: 512 KB SRAM             │
│  Flash: 4-16 MB (PSRAM 可选)  │
└──────────────────────────────┘
         │
    ┌────▼──────────────────────────────┐
    │  外设接口                          │
    ├────────────────────────────────────┤
    │ • I2S/PDM -> MEMS 麦克风           │
    │ • I2C -> IMU / 电池管理            │
    │ • SPI -> SD 卡 / 外部 Flash       │
    │ • GPIO -> LED、按键、马达、电池     │
    │ • BLE + Wi-Fi (内置)              │
    └────────────────────────────────────┘
         │
    ┌────▼──────────────────────────────┐
    │  固件/应用框架                      │
    ├────────────────────────────────────┤
    │ • FreeRTOS (内置)                 │
    │ • ESP-IDF (官方 SDK)              │
    │ • Bluetooth/BLE 栈                │
    └────────────────────────────────────┘
```

### 6.3 硬件连接示例

**推荐 ESP32-S3-Box / ESP32-S3 DevKit**

| 功能 | 引脚 | 替代品 |
|------|------|--------|
| 麦克风 (I2S CLK) | GPIO 41 | GPIO 0/GPIO 1 |
| 麦克风 (I2S WS) | GPIO 42 | GPIO 1/GPIO 2 |
| 麦克风 (I2S DIN) | GPIO 2 | GPIO 3/GPIO 4 |
| LED (RGB) | GPIO 21/22/23 | GPIO 16/17/18 |
| 按键 | GPIO 0 (BOOT) | GPIO 3/GPIO 9 |
| 马达 | GPIO 16 (PWM) | GPIO 9/GPIO 11 |
| 电池 ADC | GPIO 1 (ADC1_CH0) | GPIO 2/GPIO 3 |
| SD 卡 CLK | GPIO 39 | GPIO 35/GPIO 36 |
| SD 卡 CMD | GPIO 38 | GPIO 34/GPIO 37 |
| SD 卡 D0/D1/D2/D3 | GPIO 46/GPIO 40/GPIO 37/GPIO 35 | 可配置 |

### 6.4 代码对接步骤

#### 步骤 1：创建 ESP32 固件框架

```bash
cd omi/firmware
mkdir -p esp32
touch esp32/CMakeLists.txt
touch esp32/main.c
```

#### 步骤 2：适配音频采集

创建 `esp32/src/mic_esp32.c`：

```c
#include <driver/i2s_std.h>
#include <driver/gpio.h>

#define MIC_SAMPLE_RATE 16000
#define MIC_CHANNELS 1
#define MIC_BUFFER_SIZE 512

static i2s_chan_handle_t rx_handle;

int mic_init(void) {
    i2s_chan_config_t chan_cfg = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_0, I2S_ROLE_MASTER);
    i2s_std_config_t std_cfg = {
        .clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG(MIC_SAMPLE_RATE),
        .slot_cfg = I2S_STD_PCM_SLOT_DEFAULT_CONFIG(
            I2S_DATA_BIT_WIDTH_16BIT, 
            I2S_SLOT_MODE_MONO
        ),
        .gpio_cfg = {
            .mclk = GPIO_NUM_0,      // MCLK
            .bclk = GPIO_NUM_41,     // BCK
            .ws = GPIO_NUM_42,       // WS
            .dout = GPIO_NUM_NC,     // 不用（RX 模式）
            .din = GPIO_NUM_2,       // DIN
            .invert_flags = {
                .mclk_inv = false,
                .bclk_inv = false,
                .ws_inv = false,
            },
        },
    };
    
    ESP_ERROR_CHECK(i2s_new_std_rx_channel(&chan_cfg, &std_cfg, &rx_handle));
    ESP_ERROR_CHECK(i2s_channel_enable(rx_handle));
    return 0;
}

int mic_read(int16_t *buffer, size_t samples) {
    size_t bytes_read;
    i2s_channel_read(rx_handle, buffer, samples * sizeof(int16_t), 
                     &bytes_read, portMAX_DELAY);
    return bytes_read / sizeof(int16_t);
}
```

#### 步骤 3：适配 OPUS 编解码

```c
// 直接使用现有的 OPUS 库
// omi/firmware/omi/src/lib/core/lib/opus-1.2.1

#include "lib/opus/opus.h"

#define OPUS_FRAME_SIZE 320
#define OPUS_SAMPLE_RATE 16000
#define OPUS_CHANNELS 1
#define OPUS_BITRATE 16000

static OpusEncoder *opus_enc = NULL;

int codec_init(void) {
    int err;
    opus_enc = opus_encoder_create(
        OPUS_SAMPLE_RATE, 
        OPUS_CHANNELS, 
        OPUS_APPLICATION_VOIP, 
        &err
    );
    if (err != OPUS_OK) return -1;
    
    opus_encoder_ctl(opus_enc, OPUS_SET_BITRATE(OPUS_BITRATE));
    return 0;
}

int codec_encode(int16_t *pcm, uint8_t *output, size_t max_len) {
    int len = opus_encode(opus_enc, pcm, OPUS_FRAME_SIZE, output, max_len);
    return len;
}
```

#### 步骤 4：适配 BLE 传输

```c
#include <nimble/nimble_port.h>
#include <host/ble_gatt.h>

// 定义自定义 GATT 特性
static uint16_t audio_char_handle;
static const ble_uuid128_t audio_svc_uuid = BLE_UUID128_INIT(
    0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc, 0xde, 0xf0,
    0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88
);

int broadcast_audio_packets(uint8_t *data, size_t len) {
    struct ble_gatt_chr_def chr[] = {
        {
            .uuid = &audio_svc_uuid.u,
            .access_cb = gatt_audio_access,
            .flags = BLE_GATT_CHR_F_NOTIFY,
            .val_handle = &audio_char_handle,
        },
        { 0 }
    };
    
    // 使用 ble_gatts_chr_updated() 通知数据
    return ble_gatts_chr_updated(audio_char_handle);
}
```

#### 步骤 5：适配存储（SD 卡）

```c
#include <driver/sdspi_host.h>
#include <sdmmc_cmd.h>
#include <esp_vfs_fat.h>

int sd_init(void) {
    esp_vfs_fat_sdmmc_mount_config_t mount_config = {
        .format_if_mount_failed = true,
        .max_files = 5,
    };
    
    sdmmc_host_t host = SDSPI_HOST_DEFAULT();
    sdspi_slot_config_t slot_config = SDSPI_SLOT_CONFIG_DEFAULT();
    slot_config.gpio_mosi = GPIO_NUM_46;
    slot_config.gpio_miso = GPIO_NUM_40;
    slot_config.gpio_sck = GPIO_NUM_39;
    slot_config.gpio_cs = GPIO_NUM_38;
    
    return esp_vfs_fat_sdspi_mount("/sdcard", &host, &slot_config, 
                                   &mount_config, NULL);
}

// 录制到 SD 卡
FILE *f = fopen("/sdcard/audio.opus", "wb");
fwrite(opus_data, 1, opus_len, f);
fclose(f);
```

#### 步骤 6：适配 LED/按键/马达

```c
#include <driver/gpio.h>
#include <driver/ledc.h>

// LED（PWM）
void led_init(void) {
    ledc_timer_config_t timer_conf = {
        .speed_mode = LEDC_LOW_SPEED_MODE,
        .timer_num = LEDC_TIMER_0,
        .duty_resolution = LEDC_TIMER_8_BIT,
        .freq_hz = 5000,
    };
    ledc_timer_config(&timer_conf);
    
    ledc_channel_config_t ch_conf = {
        .gpio_num = GPIO_NUM_21,  // Red LED
        .speed_mode = LEDC_LOW_SPEED_MODE,
        .timer_sel = LEDC_TIMER_0,
        .duty = 100,  // 0-255
        .channel = LEDC_CHANNEL_0,
    };
    ledc_channel_config(&ch_conf);
}

// 按键
void button_handler(void *arg) {
    gpio_event_t *event = (gpio_event_t *)arg;
    if (event->event == GPIO_EVENT_PRESSED) {
        // 设备启动逻辑
    }
}

// 马达
void haptic_feedback(int duration_ms) {
    gpio_set_level(GPIO_NUM_16, 1);
    vTaskDelay(pdMS_TO_TICKS(duration_ms));
    gpio_set_level(GPIO_NUM_16, 0);
}
```

### 6.5 构建配置示例

创建 `esp32/CMakeLists.txt`：

```cmake
cmake_minimum_required(VERSION 3.5)

project(omi_esp32_firmware C CXX ASM)

set(EXTRA_COMPONENT_DIRS
    "${CMAKE_CURRENT_SOURCE_DIR}/components"
    "${CMAKE_CURRENT_SOURCE_DIR}/../omi/src/lib/core/lib"
)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)

project_begin(project_name omi_esp32)

# 添加 OPUS 库
idf_component_register(
    SRCS 
        "src/main.c"
        "src/mic_esp32.c"
        "src/ble_esp32.c"
        "src/storage_esp32.c"
        "src/ui_esp32.c"
    INCLUDE_DIRS 
        "include"
        "../omi/src/lib/core"
    REQUIRES
        esp_driver_i2s
        esp_driver_gpio
        esp_driver_ledc
        esp_driver_spi_master
        app_trace
        nvs_flash
        bt
)

project_end(project_name omi_esp32)
```

### 6.6 CMake 集成

修改根目录 `CMakeLists.txt` 支持 ESP32：

```cmake
# 在现有配置之后添加
if(BOARD STREQUAL "esp32" OR BOARD STREQUAL "esp32-s3")
    add_subdirectory(esp32)
endif()
```

### 6.7 配置文件示例

创建 `esp32/sdkconfig`：

```
# ESP32 构建配置
CONFIG_IDF_TARGET="esp32s3"
CONFIG_ESP32S3_DEFAULT_CPU_FREQ_240=y
CONFIG_SPIRAM=y  # 可选：使用外部 PSRAM
CONFIG_SPIRAM_MEMTEST=y

# BLE 配置
CONFIG_BT_ENABLED=y
CONFIG_BTDM_CTRL_MODE_BLE_ONLY=y
CONFIG_BT_NIMBLE_ENABLED=y
CONFIG_BT_NIMBLE_MAX_CONNECTIONS=4

# I2S 配置
CONFIG_I2S_ENABLE=y

# SD 卡配置
CONFIG_SD_CARD_ENABLE=y

# 日志
CONFIG_LOG_DEFAULT_LEVEL=3  # INFO 级别
```

---

## 七、集成步骤总结

| 步骤 | 任务 | 优先级 |
|------|------|--------|
| 1 | 设置 ESP32-S3 开发板和工具链 | 🔴 必须 |
| 2 | 实现 I2S PDM 麦克风驱动 | 🔴 必须 |
| 3 | 集成 OPUS 编解码库 | 🔴 必须 |
| 4 | 实现 BLE GATT 音频服务 | 🔴 必须 |
| 5 | 适配 SD 卡存储层 | 🟡 重要 |
| 6 | 实现 LED/按键/马达 UI | 🟡 重要 |
| 7 | 电池管理和电源优化 | 🟡 重要 |
| 8 | 调试和性能优化 | 🟢 可选 |
| 9 | OTA 固件升级支持 | 🟢 可选 |
| 10 | Wi-Fi 备用传输 | 🟢 可选 |

---

## 八、常见问题和解决方案

### Q1: 如何处理 ESP32 的低功耗问题？

**A**: 
- 使用深度睡眠模式（deep sleep）
- 配置 ULP 协处理器进行低功耗音频检测
- 优化 BLE 连接参数（连接间隔、扫描参数）

### Q2: OPUS 编解码在 ESP32 上性能如何？

**A**:
- nRF5340 在 64 MHz 下实时处理 16 kHz 单通道
- ESP32-S3 在 240 MHz 下性能更强，有余量
- 需要测试实际 CPU 占用

### Q3: 如何解决 ESP32 内存不足？

**A**:
- 启用 PSRAM（如果可用）
- 使用 DMA 缓冲区减少数据复制
- 优化 OPUS 编解码器参数（降低比特率）

### Q4: 蓝牙连接稳定性问题？

**A**:
- 增加连接间隔（权衡延迟与功耗）
- 实现自动重连机制
- 添加连接状态监控

---

## 九、参考资源

### 官方文档
- [ESP-IDF 官方指南](https://docs.espressif.com/projects/esp-idf/en/latest/)
- [nRF Connect SDK 文档](https://developer.nordicsemi.com/nRF_Connect_SDK/)
- [OPUS 编解码文档](https://tools.ietf.org/html/rfc6716)

### 相关文件
- 原始固件：[omi/firmware/omi/src/](../omi/src/)
- DevKit 参考：[devkit/](../devkit/)
- 构建指南：[BUILD_AND_OTA_FLASH.md](../BUILD_AND_OTA_FLASH.md)

### 硬件选择
- **ESP32-S3-Box**：集成屏幕、麦克风、扬声器
- **ESP32-S3-DevKit**：更多 GPIO 灵活性
- **M5Stack Fire**：集成电池、屏幕

---

## 十、下一步行动计划

1. **选择目标硬件** → 创建硬件原型
2. **搭建开发环境** → 配置 ESP-IDF
3. **实现核心模块** → 按优先级逐个集成
4. **测试和验证** → 单元测试 + 集成测试
5. **优化性能** → 功耗/延迟/精度
6. **文档化** → 为团队提供维护指南

---

*文档最后更新*：2025
*适用硬件*：ESP32-S3 系列、ESP32 DevKit
*参考源*：omi/firmware/ (nRF5340 生产版本)

# Omi 项目架构对比：nRF5340 vs ESP32

## 系统架构对比

```
┌─────────────────────────────────────────────────────┐
│         nRF5340 (生产版)        │  ESP32-S3 (对接)  │
├─────────────────────────────────────────────────────┤
│ 处理器      │ Dual Cortex-M33     │ Dual Cortex-M7  │
│ 频率        │ 64 MHz              │ 240 MHz (3.75x) │
│ 内存        │ 440 KB SRAM         │ 512 KB SRAM     │
│ Flash       │ 1 MB + 2 MB QSPI    │ 4-16 MB         │
│ 架构优化    │ 低功耗 Focus        │ 多功能          │
└─────────────────────────────────────────────────────┘
```

## 功能模块映射表

| 功能模块 | nRF5340 实现 | ESP32 对接方案 | 难度 |
|---------|------------|-------------|------|
| **音频采集** | | | |
| - PDM 麦克风 | NRFX PDM | I2S RX | ⭐⭐ |
| - 硬件 AAD | T5838 专用芯片 | 软件 AAD (ML) | ⭐⭐⭐⭐ |
| **编解码** | | | |
| - OPUS | 库集成 + CPU | 库集成 + CPU | ⭐⭐ |
| - 采样率 | 16 kHz | 16 kHz (可扩展) | ⭐ |
| **蓝牙传输** | | | |
| - BLE Core | nRF 原生支持 | 原生支持 | ⭐ |
| - MCUmgr OTA | MCUboot + 签名 | 类似机制 | ⭐⭐⭐ |
| - 音频特性 | 自定义 GATT | 自定义 GATT | ⭐⭐ |
| **存储** | | | |
| - SD NAND (CV1) | 原始扇区环 | 不适用 (移除) | 🟢 |
| - SD 卡 (DevKit) | SPI SD + FS | SPI SD + FS | ⭐ |
| - 配置存储 | NVS | NVS Flash | ⭐ |
| **用户交互** | | | |
| - LED RGB | PWM × 3 | PWM × 3 | ⭐ |
| - 按键 | GPIO 中断 | GPIO 中断 | ⭐ |
| - 马达 | GPIO PWM | GPIO PWM | ⭐ |
| **电源管理** | | | |
| - 电池采样 | ADC | ADC | ⭐ |
| - 深度睡眠 | Deep Sleep | Deep Sleep | ⭐⭐ |
| - 充电检测 | GPIO | GPIO | ⭐ |
| **传感器** | | | |
| - IMU | LSM6DS3TR-C/I2C | LSM6DS3TR-C/I2C | ⭐ |
| - RTC | 内部 RTC | 内部 RTC | ⭐ |

**难度标准**：⭐ = 直接移植，⭐⭐ = 轻微改进，⭐⭐⭐ = 显著改进，⭐⭐⭐⭐ = 新实现

---

## 内存分布与管理

### nRF5340 内存分布

```
App Core Flash (1 MB):
├── 0x00000000 - 0x0000FFFF  (64 KB)  MCUboot 引导程序
├── 0x00010000 - 0x000F0000  (960 KB) 主应用（插槽 0）
└── 外部 QSPI (2 MB):
    ├── 0x00000000 - 0x000F0000  (960 KB) 应用 OTA 分区
    ├── 0x000F0000 - 0x00100000  (64 KB)  未使用
    └── 0x00100000 - 0x00200000  (1 MB)   配置 + 日志

SRAM (440 KB):
├── 0x20000000 - 0x200FFFFF  (256 KB) 应用
├── 0x20100000 - 0x2014FFFF  (320 KB) 网络栈
└── 0x20150000 - 0x2016FFFF  (128 KB) 共享缓冲

SD NAND (512 MB):
└── 原始扇区环（音频录制）
```

### ESP32-S3 内存分布（推荐）

```
Flash (16 MB 推荐):
├── 0x0000_0000 - 0x0000_FFFF  (64 KB)  SPIFash 引导程序
├── 0x0001_0000 - 0x0020_FFFF  (2 MB)   主应用
├── 0x0021_0000 - 0x0040_FFFF  (2 MB)   OTA 分区 B
├── 0x0041_0000 - 0x0050_FFFF  (1 MB)   NVS (配置)
├── 0x0051_0000 - 0x0060_FFFF  (1 MB)   NVRAM (日志)
└── 0x0061_0000 - 0x00FF_FFFF  (10 MB)  SD 卡镜像 / 扩展存储

SRAM:
├── 0x4037_0000 - 0x403D_FFFF  (384 KB) 内部 SRAM (数据总线)
├── 0x403E_0000 - 0x403F_FFFF  (128 KB) RTC FAST SRAM (可选唤醒)
└── PSRAM (可选, 8 MB):
    └── 0x3000_0000 - 0x3080_0000

内部 SoC 缓冲:
├── I2S RX 缓冲 (64 KB)
├── BLE 缓冲 (80 KB)
└── SD FIFO (4 KB)
```

---

## 关键驱动程序对接

### 1. 音频采集 (I2S PDM)

**nRF5340 现状**：
```c
// omi/firmware/omi/src/mic.c
PDM 处理流程：
NRFX_PDM -> DMA 缓冲区 -> 中断回调 -> mic_handler()

麦克风参数：
- 采样率：16 kHz
- 通道数：2（立体声，后处理为单声道）
- 数据宽度：16 bit PCM
- 缓冲大小：512 样本 = 32 ms
```

**ESP32 适配**：
```c
// esp32/src/mic_esp32.c (需新建)
I2S RX 处理流程：
I2S 接收器 (GPIO) -> DMA 队列 -> 任务回调 -> mic_handler()

关键配置：
i2s_std_config_t {
    .clk_cfg.sample_rate = 16000,
    .slot_cfg.slot_mode = I2S_SLOT_MODE_MONO,
    .slot_cfg.data_bit_width = I2S_DATA_BIT_WIDTH_16BIT,
    .gpio_cfg.din = GPIO_2,          // 数据输入
    .gpio_cfg.bclk = GPIO_41,        // 位时钟
    .gpio_cfg.ws = GPIO_42,          // 字选择时钟
}

DMA 配置：
- 描述符：4 × 4 KB
- 中断间隔：32 ms (512 样本)
- 总延迟：< 50 ms
```

### 2. OPUS 编解码（库共享）

**共享代码**：
```c
// omi/firmware/omi/src/lib/core/lib/opus-1.2.1/
完整集成，无需修改

ESP32 配置：
CONFIG_OPUS_FIXED_POINT=y           // 使用定点运算
CONFIG_OPUS_ENABLE_FLOAT=n          // 禁用浮点
CONFIG_OPUS_FRAME_SIZE=320          // 20 ms @ 16 kHz

编码性能估计：
- 输入：320 × 16bit = 640 byte/20ms
- 输出：20-64 byte/20ms (OPUS 16 kbps)
- CPU 占用：~ 15-20% @ 240 MHz

vs nRF5340 @ 64 MHz: ~ 60-80% → 符合实时需求
```

### 3. BLE 传输

**nRF5340 原生实现** (`omi/src/transport.c`):
```c
BLE 特性配置：
- 主服务 UUID: 0x180A (Device Information)
- 音频 UUID: 自定义 16-bit
- 通知模式: NOTIFY (单向，无重传)
- 包大小: 20 bytes (最大 BLE ATT)
- 更新速率: 50 Hz (20 ms)

网络核心 (nRF5340 M33):
├── Softdevice 6.0 (100 KB)
├── BLE 栈 (150 KB)
└── IPC 通道 → 应用核心
```

**ESP32 NimBLE 迁移** (`esp32/src/ble_esp32.c`):
```c
// NimBLE 是 ESP32 的标准 BLE 栈

host_init() {
    nimble_port_init();
    nimble_port_freertos_init(ble_task);
}

GATT 服务定义：
static const ble_gatt_svc_def gatt_svcs[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = BLE_UUID16_INIT(0x180A),
        .characteristics = (struct ble_gatt_chr_def[]) {
            {
                .uuid = BLE_UUID16_INIT(0x2A29),  // 制造商名称
                .access_cb = gatt_read_fn,
                .flags = BLE_GATT_CHR_F_READ,
            },
            {
                .uuid = BLE_UUID128_INIT({...}),  // 自定义音频特性
                .access_cb = gatt_audio_cb,
                .val_handle = &audio_handle,
                .flags = BLE_GATT_CHR_F_NOTIFY,
            },
            { 0 }
        }
    },
    { 0 }
};

实时通知：
ble_gatts_chr_updated(audio_handle);
```

**性能对比**：
| 指标 | nRF5340 | ESP32-S3 |
|------|---------|---------|
| 连接建立 | < 100 ms | < 200 ms |
| 包吞吐 | 100 pps @ 20 Hz | 200+ pps |
| 延迟 | 20-50 ms | 30-80 ms |
| 功耗 | 4-8 mA | 15-25 mA |

---

## 配置文件交叉参考

### 现有配置文件位置

| 配置项 | nRF5340 路径 | DevKit 路径 | 备注 |
|--------|-----------|-----------|------|
| 蓝牙设置 | `omi/omi.conf` L42-68 | `devkit/prj_xiao_ble_sense_devkitv2-adafruit.conf` L18-47 | BLE 外设配置 |
| 麦克风 | `omi/omi.conf` L35-41 | `devkit/prj_xiao_ble_sense_devkitv2-adafruit.conf` L10-15 | PDM/I2S 选择 |
| 存储 | `omi/omi.conf` L90-100 | `devkit/prj_xiao_ble_sense_devkitv2-adafruit.conf` L50-65 | QSPI/SD SPI 配置 |
| OTA | `omi/omi.conf` L70-85 | 不支持 DevKit | MCUboot 配置 |

### ESP32 配置模板创建

创建 `esp32/sdkconfig` 的关键部分：

```makefile
# 编译器配置
CONFIG_IDF_TARGET="esp32s3"
CONFIG_IDF_TARGET_ESP32S3=y
CONFIG_COMPILER_OPTIMIZATION_SIZE=y  # 空间优化

# CPU 性能
CONFIG_ESP32S3_DEFAULT_CPU_FREQ_240=y
CONFIG_ESP32S3_INSTRUCTION_CACHE_32KB=y
CONFIG_ESP32S3_DATA_CACHE_64KB=y

# 内存
CONFIG_SPIRAM=y
CONFIG_SPIRAM_MODE_QUAD=y
CONFIG_SPIRAM_SPEED_40M=y

# 蓝牙
CONFIG_BT_ENABLED=y
CONFIG_BTDM_CTRL_MODE_BLE_ONLY=y
CONFIG_BT_NIMBLE_ENABLED=y
CONFIG_BT_NIMBLE_MAX_CONNECTIONS=4
CONFIG_BT_NIMBLE_EXT_ADV=y
CONFIG_BT_NIMBLE_EXT_ADV_MAX_NUM_ADV=2

# 存储
CONFIG_FATFS_USE_SDMMC=y
CONFIG_FATFS_USE_SDSPI=y
CONFIG_SDSPI_USE_GPIO_MATRIX=y

# 调试
CONFIG_LOG_DEFAULT_LEVEL=3  # INFO
CONFIG_LOG_COLORS=y
```

---

## 关键性能指标 (KPI) 目标

| 指标 | nRF5340 实测 | ESP32 目标 | 优先级 |
|------|-----------|---------|--------|
| **音频质量** | | | |
| 采样率 | 16 kHz ✓ | 16 kHz | 🔴 |
| 延迟 | < 100 ms | < 150 ms | 🔴 |
| 丢包率 | < 1% | < 2% | 🔴 |
| **功耗** | | | |
| 连接待机 | 4 mA | 12-18 mA | 🟡 |
| 活跃录制 | 30-50 mA | 80-120 mA | 🟡 |
| 深度睡眠 | < 50 μA | < 100 μA | 🟢 |
| **可靠性** | | | |
| 运行时间 | > 24h | > 12h | 🟡 |
| 重启频率 | < 1 次/周 | < 1 次/周 | 🟡 |
| 连接稳定性 | 99.5% | 99% | 🟢 |

---

## 开发环境配置

### 工具链对比

| 工具 | nRF5340 | ESP32 |
|------|--------|-------|
| IDE | nRF Connect for VS Code | VS Code + PlatformIO |
| SDK | nRF Connect SDK 2.9.0 | ESP-IDF 5.1+ |
| 构建系统 | CMake + Ninja + West | CMake + Ninja (idf) |
| 编译器 | GCC ARM v12 | GCC RISC-V |
| 调试器 | J-Link (可选) | USB JTAG (内置) |
| 编程方式 | nrfutil + OTA | esptool.py + OTA |

### 快速启动命令

**nRF5340**:
```bash
nrfutil toolchain-manager launch --ncs-version v2.9.0 --shell
cd firmware/omi
west build --board omi/nrf5340/cpuapp --sysbuild
```

**ESP32-S3**:
```bash
source $IDF_PATH/export.sh
cd firmware/esp32
idf.py build
idf.py -p /dev/ttyUSB0 flash
```

---

## 下一步任务列表

- [ ] 评估 OPUS 库在 ESP32 上的 CPU 占用
- [ ] 实现 I2S 麦克风采集驱动
- [ ] 移植 BLE GATT 音频特性
- [ ] 实现 SD 卡存储适配层
- [ ] 集成电池管理系统
- [ ] 压力测试：8h 连续录制
- [ ] 功耗分析和优化
- [ ] 对比测试报告

*文档版本*：1.0  
*最后更新*：2025-01-15  
*适用范围*：omi/firmware → ESP32 迁移项目

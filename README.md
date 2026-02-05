# Gowin FPGA OLED Driver with Dual-Buffering (SSD1306)

这是一个基于高云 (Gowin) FPGA 的 OLED 屏幕驱动控制器，专为 128x64 分辨率的 SSD1306 屏幕设计。

该项目的主要特点是使用了 **Gowin SDPB (伪双端口 BSRAM)** 实现了 **双缓冲区 (Double Buffering/Ping-Pong Buffer)** 机制，能够有效防止画面撕裂，并利用硬件 IP 核实现高效的 SPI 数据传输。

## 📖 项目特性

* **分辨率**: 128 x 64 (单色)。
* **通信接口**: 4-wire SPI (CS, DC, RES, SCLK, MOSI)。
* **显存架构**: 使用 FPGA 内部 Block RAM (BSRAM) 实现双缓冲。
    * Buffer 0 地址: `0 ~ 1023`
    * Buffer 1 地址: `1024 ~ 2047`
* **防撕裂机制**: 内部集成影子寄存器 (Shadow Register/Latch)，仅在帧刷新开始瞬间锁存缓冲区选择信号。
* **IP核使用**:
    * `Gowin_SDPB`: 视频显存。
    * `SPI_MASTER`: 底层通信。

---

## 🛠️ 系统架构与实现逻辑

### 1. 模块框图

```mermaid
graph TD
    User_Logic[用户逻辑/摄像头] -->|写接口 (Clk, En, Addr, Data)| OLED_Driver
    
    subgraph OLED_Driver [OLED 驱动模块]
        Direction_Logic[缓冲区控制逻辑]
        SDPB_RAM[Gowin SDPB (2KB RAM)]
        FSM[主状态机]
        CMD_ROM[初始化命令 ROM]
        SPI_IP[Gowin SPI Master IP]
        
        Direction_Logic -->|Port A Write| SDPB_RAM
        FSM -->|Port B Read Addr| SDPB_RAM
        SDPB_RAM -->|Pixel Data| FSM
        CMD_ROM -->|Init Data| FSM
        FSM -->|Tx Data/Ctrl| SPI_IP
    end
    
    SPI_IP -->|SPI Protocol| OLED_Screen[SSD1306 OLED]
```

### 2. 双缓冲工作原理
为了避免在写入显存的同时屏幕正在读取导致显示“花屏”或“撕裂”，本设计采用 2048 字节的 RAM 分为两个区域：

1.  **写入阶段**: 用户逻辑向 **非显示** 的缓冲区写入下一帧图像数据。
    * 如果当前显示 Buffer 0，用户向 Buffer 1 (Addr 1024+) 写入。
    * 如果当前显示 Buffer 1，用户向 Buffer 0 (Addr 0+) 写入。
2.  **切换请求**: 数据写入完成后，用户翻转 `i_disp_buffer_sel` 信号，并发送 `i_refresh_start` 脉冲。
3.  **锁存与刷新**:
    * 驱动模块在 `IDLE` 状态收到开始脉冲。
    * **立即锁存** `i_disp_buffer_sel` 到内部寄存器。
    * 状态机开始读取对应的 RAM 区域，并通过 SPI 发送给 OLED。
    * 在此期间，即使用户再次改变 `i_disp_buffer_sel`，也不会影响当前正在刷新的这一帧画面。

---

## ⚙️ Gowin IP 核配置

本项目依赖两个高云 IP 核，请在 **IP Core Generator** 中按如下参数生成：

### 1. 视频显存 (SDPB)
* **IP Name**: `Gowin_SDPB_VideoRAM`
* **Type**: Semi-Dual Port Block SRAM (SDPB)
* **Read Mode**: **Bypass** (关键！低延迟)
* **Port A (Write)**:
    * Address Depth: **2048**
    * Data Width: **8**
* **Port B (Read)**:
    * Address Depth: **2048**
    * Data Width: **8**

### 2. SPI 控制器 (SPI Master)
* **IP Name**: `SPI_MASTER_Top`
* **Type**: SPI Master
* **Data Width**: 8
* **Address Width**: 根据默认配置即可 (通常为 3)
* **Clock Divider**: 根据您的 `clk` 频率设置，确保 SPI `SCLK` 输出在 10MHz~20MHz 之间 (SSD1306 标称上限)。

---

## 📂 文件说明

| 文件名 | 描述 |
| :--- | :--- |
| `oled_driver.sv` | **核心驱动模块**。包含状态机、RAM 实例化和 SPI 控制逻辑。 |
| `oled_cmd_rom.sv` | 存储 OLED 上电初始化所需的 hex 命令序列。 |
| `oled_demo_top.sv` | **演示顶层模块**。无需外部输入，自动生成条纹图案并演示双缓冲切换。 |
| `tb_oled_driver.sv` | **仿真测试平台**。模拟写入数据、切换缓冲区并监控 SPI 输出波形。 |

---

## 🚀 仿真与测试

项目包含完整的 Testbench，推荐使用 ModelSim 或 Icarus Verilog 进行仿真。

### 仿真步骤
1.  将所有 `.sv` 文件及 IP 核生成的 `.v` 文件加入仿真工程。
2.  编译 `Gowin 仿真库` (如 `prim_sim.v`)。
3.  运行 `tb_oled_driver`。

### 预期波形
在仿真波形中，您将看到：
1.  **初始化**: SPI 发送一系列配置命令 (0xAE, 0xD5...)。
2.  **第一帧**:
    * 用户向 RAM 0-1023 地址写入 `0xAA`。
    * `i_refresh_start` 拉高。
    * SPI 数据线输出连续的 `0xAA`。
3.  **第二帧**:
    * 用户向 RAM 1024-2047 地址写入 `0xFF`。
    * `i_disp_buffer_sel` 翻转，`i_refresh_start` 拉高。
    * SPI 数据线输出连续的 `0xFF`。

---

## 🔌 如何集成到您的项目

### 接口定义

```verilog
oled_driver u_oled (
    .clk              (sys_clk),
    .rst_n            (sys_rst_n),
    
    // --- 控制接口 ---
    .i_refresh_start  (start_pulse),      // 脉冲：开始刷新
    .i_disp_buffer_sel(buf_sel),          // 电平：0显示前半部，1显示后半部
    .o_frame_done     (frame_done_flag),  // 脉冲：刷新完成
    .o_init_done      (init_done_flag),   // 电平：初始化完成
    
    // --- 写显存接口 (连接摄像头/图像处理) ---
    .i_wr_clk         (pclk),             // 写时钟
    .i_wr_en          (data_valid),       // 写使能
    .i_wr_addr        (pixel_addr),       // 0~2047
    .i_wr_data        (pixel_data),       // 8-bit 亮度/二值化数据
    
    // --- 物理接口 ---
    .oled_cs_n        (OLED_CS),
    .oled_d0          (OLED_CLK),
    .oled_d1          (OLED_MOSI),
    .oled_dc          (OLED_DC),
    .oled_res         (OLED_RES)
);
```

### 控制流程示例 (伪代码)

```verilog
// 假设当前正在显示 Buffer 0 (buf_sel = 0)
// 我们向 Buffer 1 写入数据

always @(posedge clk) begin
    if (camera_data_valid) begin
        // 写入 Buffer 1 (地址偏移 1024)
        driver_wr_en   <= 1;
        driver_wr_addr <= 1024 + current_pixel_index;
        driver_wr_data <= camera_pixel_value;
    end
    
    // 当一帧图像写完后
    if (image_capture_done) begin
        // 等待上一帧刷新结束 (可选，防止过快切换)
        wait (driver_frame_done); 
        
        // 切换显示到 Buffer 1
        driver_buf_sel      <= 1;
        driver_refresh_start <= 1; // 触发脉冲
    end
end
```

---

## ⚠️ 注意事项

1.  **时序约束**: 确保 `oled_d0` (SPI CLK) 的频率在 OLED 屏幕支持的范围内。
2.  **复位**: 模块上电后会自动执行 OLED 硬件复位和初始化序列，请等待 `o_init_done` 变高后再发送刷新指令。
3.  **地址管理**: SSD1306 在本驱动中配置为 **水平寻址模式 (Horizontal Addressing)**，这意味着你只需要连续发送 1024 个字节，屏幕会自动换行，无需手动管理 Page 地址。

# 踩坑

ssd1306 OLED不支持1.8v和2.5v，在这个问题上卡了两天

Gowin的GW1NSR-4C芯片的引脚电压电路怎么设计就是多少，软件必须和硬件一样，**不是**软件可调电压
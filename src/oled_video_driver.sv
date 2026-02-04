`default_nettype wire

module oled_video_driver (
    input logic clk,   // 系统时钟 (27MHz)
    input logic rst_n, // 全局复位

    // 物理接口
    output logic oled_cs_n,  // OLED片选
    output logic oled_d0,    // OLED时钟 (SPI CLK)
    output logic oled_d1,    // OLED数据 (SPI MOSI)
    output logic oled_dc,    // OLED数据/命令控制 (0:Cmd, 1:Data)
    output logic oled_res    // OLED复位
);

  //==========================================================================
  // 内部信号定义
  //==========================================================================
  logic       clk_pll;  // PLL输出时钟
  logic       spi_tx_en;  // SPI发送使能
  logic [2:0] spi_waddr;  // SPI写地址
  logic [7:0] spi_wdata;  // SPI写数据
  logic       spi_rx_en;  // SPI接收使能
  logic [2:0] spi_raddr;  // SPI读地址
  logic [7:0] spi_rdata;  // SPI读数据
  logic       spi_int;  // SPI中断

  logic [4:0] init_rom_addr;  // 初始化命令ROM地址
  logic [7:0] init_rom_data;  // 初始化命令ROM数据

  logic [9:0] video_rom_addr;  // 视频数据ROM地址
  logic [7:0] video_rom_data;  // 视频数据ROM数据

  logic       oled_clk;  // SPI时钟
  logic       oled_mosi;  // SPI数据输出

  // 状态机常量
  typedef enum logic [4:0] {
    ST_POWER_UP       = 5'd0,
    ST_OLED_RESET     = 5'd1,
    ST_SPI_CONFIG     = 5'd2,
    ST_SPI_SS         = 5'd3,   // 在这里手动拉低CS
    ST_CHK_TRDY_CMD   = 5'd4,
    ST_CHK_WAIT_CMD   = 5'd5,
    ST_SEND_CMD       = 5'd6,
    ST_POLL_TMT_REQ   = 5'd7,
    ST_POLL_TMT_WAIT  = 5'd8,
    ST_VIDEO_PREP     = 5'd9,
    ST_VIDEO_CS_START = 5'd10,
    ST_CHK_TRDY_DATA  = 5'd11,
    ST_CHK_WAIT_DATA  = 5'd12,
    ST_SEND_VIDEO     = 5'd13,
    ST_VIDEO_DONE_REQ = 5'd14,
    ST_VIDEO_DONE_CHK = 5'd15,
    ST_CS_DISABLE     = 5'd16,
    ST_FRAME_DELAY    = 5'd17
  } state_t;

  state_t        state;  // 状态寄存器

  logic   [15:0] delay_cnt;  // 延时计数器
  logic   [ 4:0] cmd_index;  // 命令索引
  logic   [ 9:0] pixel_index;  // 像素索引

  localparam integer CmdLen = 25;  // 命令长度
  localparam integer FrameLen = 1024;  // 帧数据长度

  //==========================================================================
  // 时钟处理
  //==========================================================================
  // PLL实例化（如果可用）
  // Gowin_PLLVR pllvr_instance(
  //     .clkout(clk_pll),
  //     .clkin(clk)
  // );
  // 片内时钟
  // Gowin_OSC your_instance_name(
  //     .oscout(oscout), //output oscout
  //     .oscen(oscen) //input oscen
  // );
  // 暂时直接使用输入时钟
  assign clk_pll = clk;

  // 输出引脚连接
  assign oled_d0 = oled_clk;
  assign oled_d1 = oled_mosi;

  //==========================================================================
  // 存储器IP实例化
  //==========================================================================
  // Gowin_pROM_SSD1306_CMD ssd1306_cmd_instance (
  //     .dout (init_rom_data),
  //     .clk  (clk_pll),
  //     .oce  (1'b1),
  //     .ce   (1'b1),
  //     .reset(~rst_n),
  //     .ad   (init_rom_addr)
  // );
  oled_cmd_rom ssd1306_cmd_instance (
      .clk (clk_pll),
      .addr (init_rom_addr),
      .odat (init_rom_data)
  );

  Gowin_pROM_SSD1306_Data ssd1306_data_instance (
      .dout (video_rom_data),
      .clk  (clk_pll),
      .oce  (1'b1),
      .ce   (1'b1),
      .reset(~rst_n),
      .ad   (video_rom_addr)
  );

  //==========================================================================
  // SPI Master IP实例化
  //==========================================================================

  localparam integer SpiMasterRegRECV = 3'h00;
  localparam integer SpiMasterRegSEND = 3'h01;
  localparam integer SpiMasterRegSTAT = 3'h02;
  localparam integer SpiMasterRegCTRL = 3'h03;
  localparam integer SpiMasterRegSS = 3'h04;
  SPI_MASTER_Top u_spi_master (
      // 基础接口
      .I_CLK   (clk_pll),
      .I_RESETN(rst_n),

      // 寄存器接口
      .I_TX_EN  (spi_tx_en),
      .I_WADDR  (spi_waddr),
      .I_WDATA  (spi_wdata),
      .I_RX_EN  (spi_rx_en),
      .I_RADDR  (spi_raddr),
      .O_RDATA  (spi_rdata),
      .O_SPI_INT(spi_int),

      // SPI Master接口
      .SCLK_MASTER(oled_clk),
      .MOSI_MASTER(oled_mosi),
      .SS_N_MASTER(oled_cs_n),  // 使用内部片选信号
      .MISO_MASTER(1'b0),       // 不使用MISO

      // SPI Slave接口（不使用）
      .MISO_SLAVE(),
      .MOSI_SLAVE(),
      .SS_N_SLAVE(),
      .SCLK_SLAVE()
  );

  //==========================================================================
  // 主控制状态机
  //==========================================================================
  always_ff @(posedge clk_pll or negedge rst_n) begin
    if (!rst_n) begin
      // 复位所有信号
      state          <= ST_POWER_UP;
      oled_res       <= 1'b1;
      oled_dc        <= 1'b0;
      spi_tx_en      <= 1'b0;
      spi_rx_en      <= 1'b0;
      delay_cnt      <= 16'd0;
      cmd_index      <= 5'd0;
      pixel_index    <= 10'd0;
      init_rom_addr  <= 5'd0;
      video_rom_addr <= 10'd0;
      spi_waddr      <= SpiMasterRegRECV;
      spi_wdata      <= 8'd0;
      spi_raddr      <= 3'd0;
    end else begin
      // 默认值
      spi_tx_en <= 1'b0;
      spi_rx_en <= 1'b0;

      case (state)
        // 上电延时
        ST_POWER_UP: begin
          delay_cnt <= delay_cnt + 1'b1;
          if (delay_cnt > 16'd5000) begin
            state     <= ST_OLED_RESET;
            delay_cnt <= 16'd0;
          end
        end

        // OLED复位
        ST_OLED_RESET: begin
          delay_cnt <= delay_cnt + 1'b1;
          if (delay_cnt == 100) begin
            oled_res <= 1'b0;
          end

          if (delay_cnt == 16'd4000) begin
            oled_res <= 1'b1;
          end
          if (delay_cnt == 16'd5000) begin
            oled_res <= 1'b1;
            state    <= ST_SPI_CONFIG;
            delay_cnt <= 16'd0;
          end
        end

        // SPI配置
        ST_SPI_CONFIG: begin
          spi_tx_en <= 1'b1;
          spi_waddr <= SpiMasterRegCTRL;
          spi_wdata <= 8'h00;
          state     <= ST_SPI_SS;
        end

        // 设置片选并开始命令传输
        ST_SPI_SS: begin
          // 通知IP核选择从设备
          spi_tx_en     <= 1'b1;
          spi_waddr     <= SpiMasterRegSS;
          spi_wdata     <= 8'h01;

          init_rom_addr <= 5'd0;
          cmd_index     <= 5'd0;
          state         <= ST_CHK_TRDY_CMD;
        end

        // 检查SPI发送就绪（命令）
        ST_CHK_TRDY_CMD: begin
          spi_rx_en <= 1'b1;
          spi_tx_en <= 1'b0;
          spi_raddr <= SpiMasterRegSTAT;
          state     <= ST_CHK_WAIT_CMD;
        end

        // 等待状态读取
        ST_CHK_WAIT_CMD: begin
          state <= ST_SEND_CMD;
        end

        // 发送命令
        ST_SEND_CMD: begin
          if (spi_rdata[5]) begin  // TRDY=1
            oled_dc       <= 1'b0;  // 命令模式
            spi_tx_en     <= 1'b1;
            spi_waddr     <= SpiMasterRegSEND;
            spi_wdata     <= init_rom_data;

            cmd_index     <= cmd_index + 1'b1;
            init_rom_addr <= cmd_index + 1'b1;

            if (cmd_index == (CmdLen - 1)) begin
              state <= ST_POLL_TMT_REQ;
            end else begin
              state <= ST_CHK_TRDY_CMD;
            end
          end else begin
            state <= ST_CHK_TRDY_CMD;
          end
        end

        // 检查传输完成
        ST_POLL_TMT_REQ: begin
          spi_rx_en <= 1'b1;
          spi_raddr <= SpiMasterRegSTAT;
          state     <= ST_POLL_TMT_WAIT;
        end

        ST_POLL_TMT_WAIT: begin
          if (spi_rdata[4]) begin  // TMT=1
            state <= ST_VIDEO_PREP;
          end else begin
            state <= ST_POLL_TMT_REQ;
          end
        end

        // 准备视频传输
        ST_VIDEO_PREP: begin
          oled_dc        <= 1'b1;  // 数据模式
          video_rom_addr <= 10'd0;
          pixel_index    <= 10'd0;
          delay_cnt      <= delay_cnt + 1'b1;
          if (delay_cnt > 16'd1000) begin  // cs多拉高一会试试
            // 开始视频传输
            state     <= ST_VIDEO_CS_START;
            delay_cnt <= 16'd0;
          end
        end

        // 开始视频传输
        ST_VIDEO_CS_START: begin
          state <= ST_CHK_TRDY_DATA;
        end

        // 检查SPI发送就绪（数据）
        ST_CHK_TRDY_DATA: begin
          spi_rx_en <= 1'b1;
          spi_tx_en <= 1'b0;
          spi_raddr <= SpiMasterRegSTAT;
          state     <= ST_CHK_WAIT_DATA;
        end

        // 等待状态读取
        ST_CHK_WAIT_DATA: begin
          state <= ST_SEND_VIDEO;
        end

        // 发送视频数据
        ST_SEND_VIDEO: begin
          if (spi_rdata[5]) begin  // TRDY=1
            spi_tx_en <= 1'b1;
            spi_waddr <= SpiMasterRegSEND; // TxDataReg
            spi_wdata <= video_rom_data;

            pixel_index    <= pixel_index + 1'b1;
            video_rom_addr <= pixel_index + 1'b1;

            if (pixel_index == (FrameLen - 1)) begin
              state <= ST_VIDEO_DONE_REQ;
            end else begin
              state <= ST_CHK_TRDY_DATA;
            end
          end else begin
            state <= ST_CHK_TRDY_DATA;
          end
        end

        // 检查视频传输完成
        ST_VIDEO_DONE_REQ: begin
          spi_rx_en <= 1'b1;
          spi_tx_en <= 1'b0;
          spi_raddr <= SpiMasterRegSTAT;
          state     <= ST_VIDEO_DONE_CHK;
        end

        ST_VIDEO_DONE_CHK: begin
          if (spi_rdata[4]) begin  // TMT=1
            state <= ST_CS_DISABLE;
          end else begin
            state <= ST_VIDEO_DONE_REQ;
          end
        end

        // 释放片选
        ST_CS_DISABLE: begin
          state     <= ST_FRAME_DELAY;
          delay_cnt <= 16'd0;
        end

        // 帧间延时
        ST_FRAME_DELAY: begin
          delay_cnt <= delay_cnt + 1'b1;
          if (delay_cnt > 16'd50000) begin
            // 开始下一帧传输
            video_rom_addr <= 10'd0;
            pixel_index    <= 10'd0;
            // 这里不再继续传输了
            // state          <= ST_VIDEO_CS_START; // 连续传输
          end
        end

        // 默认状态
        default: begin
          state <= ST_POWER_UP;
        end
      endcase
    end
  end

endmodule

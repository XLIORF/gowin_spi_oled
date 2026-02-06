`default_nettype wire

module oled_driver (
    input logic clk,
    input logic rst_n,

    // --- 控制接口 ---
    input  logic i_start_refresh,  // [脉冲] 图像处理好了一帧，请刷新
    output logic o_frame_done,     // [脉冲] 刷新完成
    output logic o_init_done,      // [电平] 初始化完成

    // --- 数据请求接口 (向 Image Processor 要数据) ---
    output logic [9:0] o_pixel_addr,  // 请求的像素索引 (0-1023)
    input  logic [7:0] i_pixel_data,  // 读回的像素数据

    // --- 物理接口 ---
    output logic oled_cs_n,
    oled_d0,
    oled_d1,
    oled_dc,
    oled_res
);

  // 内部信号
  logic spi_tx_en, spi_rx_en;
  logic [2:0] spi_waddr, spi_raddr;
  logic [7:0] spi_wdata, spi_rdata;
  logic       spi_int;
  logic [4:0] init_rom_addr;
  logic [7:0] init_rom_data;
  logic [9:0] pixel_index;
  logic oled_clk, oled_mosi;

  assign oled_d0 = oled_clk;
  assign oled_d1 = oled_mosi;

  // [关键] 将内部计数器直接输出给外部，请求数据
  assign o_pixel_addr = pixel_index;

  // 状态机
  typedef enum logic [4:0] {
    ST_POWER_UP,
    ST_OLED_RESET,
    ST_SPI_CONFIG,
    ST_SPI_SS,
    ST_CHK_TRDY_CMD,
    ST_CHK_WAIT_CMD,
    ST_SEND_CMD,
    ST_POLL_TMT_REQ,
    ST_POLL_TMT_WAIT,
    ST_IDLE,
    ST_VIDEO_PREP,
    ST_VIDEO_CS_START,
    ST_CHK_TRDY_DATA,
    ST_CHK_WAIT_DATA,
    ST_SEND_VIDEO,
    ST_VIDEO_DONE_REQ,
    ST_VIDEO_DONE_CHK,
    ST_CS_DISABLE,
    ST_DONE_PULSE
  } state_t;
  state_t state;

  logic [15:0] delay_cnt;
  logic [4:0] cmd_index;
  localparam integer CmdLen = 25;
  localparam integer FrameLen = 1024;

  // IP 实例化
  oled_cmd_rom ssd1306_cmd_instance (
      .clk (clk),
      .addr(init_rom_addr),
      .odat(init_rom_data)
  );

  // SPI Master
  localparam integer SpiMasterRegRECV = 3'h00;
  localparam integer SpiMasterRegSEND = 3'h01;
  localparam integer SpiMasterRegSTAT = 3'h02;
  localparam integer SpiMasterRegCTRL = 3'h03;
  localparam integer SpiMasterRegSS = 3'h04;

  SPI_MASTER_Top u_spi_master (
      .I_CLK(clk),
      .I_RESETN(rst_n),
      .I_TX_EN(spi_tx_en),
      .I_WADDR(spi_waddr),
      .I_WDATA(spi_wdata),
      .I_RX_EN(spi_rx_en),
      .I_RADDR(spi_raddr),
      .O_RDATA(spi_rdata),
      .O_SPI_INT(spi_int),
      .SCLK_MASTER(oled_clk),
      .MOSI_MASTER(oled_mosi),
      .SS_N_MASTER(oled_cs_n),
      .MISO_MASTER(1'b0)
  );

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state <= ST_POWER_UP;
      oled_res <= 1;
      oled_dc <= 0;
      spi_tx_en <= 0;
      spi_rx_en <= 0;
      delay_cnt <= 0;
      cmd_index <= 0;
      pixel_index <= 0;
      init_rom_addr <= 0;
      o_frame_done <= 0;
      o_init_done <= 0;
      spi_waddr <= 0;
      spi_wdata <= 0;
      spi_raddr <= 0;
    end else begin
      spi_tx_en <= 0;
      spi_rx_en <= 0;
      o_frame_done <= 0;

      case (state)
        // --- 初始化流程 ---
        ST_POWER_UP: begin
          delay_cnt <= delay_cnt + 1;
          if (delay_cnt > 16'd5000) begin
            state <= ST_OLED_RESET;
            delay_cnt <= 0;
          end
        end
        ST_OLED_RESET: begin
          delay_cnt <= delay_cnt + 1;
          if (delay_cnt == 100) oled_res <= 0;
          if (delay_cnt == 16'd4000) oled_res <= 1;
          if (delay_cnt == 16'd5000) begin
            state <= ST_SPI_CONFIG;
            delay_cnt <= 0;
          end
        end
        ST_SPI_CONFIG: begin
          spi_tx_en <= 1;
          spi_waddr <= SpiMasterRegCTRL;
          spi_wdata <= 8'h00;
          state <= ST_SPI_SS;
        end
        ST_SPI_SS: begin
          spi_tx_en <= 1;
          spi_waddr <= SpiMasterRegSS;
          spi_wdata <= 8'h01;
          init_rom_addr <= 0;
          cmd_index <= 0;
          state <= ST_CHK_TRDY_CMD;
        end
        ST_CHK_TRDY_CMD: begin
          spi_rx_en <= 1;
          spi_raddr <= SpiMasterRegSTAT;
          state <= ST_CHK_WAIT_CMD;
        end
        ST_CHK_WAIT_CMD: state <= ST_SEND_CMD;
        ST_SEND_CMD: begin
          if (spi_rdata[5]) begin
            oled_dc <= 0;
            spi_tx_en <= 1;
            spi_waddr <= SpiMasterRegSEND;
            spi_wdata <= init_rom_data;
            cmd_index <= cmd_index + 1;
            init_rom_addr <= cmd_index + 1;
            if (cmd_index == (CmdLen - 1)) state <= ST_POLL_TMT_REQ;
            else state <= ST_CHK_TRDY_CMD;
          end else state <= ST_CHK_TRDY_CMD;
        end
        ST_POLL_TMT_REQ: begin
          spi_rx_en <= 1;
          spi_raddr <= SpiMasterRegSTAT;
          state <= ST_POLL_TMT_WAIT;
        end
        ST_POLL_TMT_WAIT: begin
          if (spi_rdata[4]) begin
            o_init_done <= 1;
            state <= ST_IDLE;
          end else state <= ST_POLL_TMT_REQ;
        end

        // --- 视频搬运流程 ---
        ST_IDLE: begin
          if (i_start_refresh) state <= ST_VIDEO_PREP;
        end
        ST_VIDEO_PREP: begin
          oled_dc <= 1;
          pixel_index <= 0;
          state <= ST_VIDEO_CS_START;
        end
        ST_VIDEO_CS_START: state <= ST_CHK_TRDY_DATA;

        ST_CHK_TRDY_DATA: begin
          spi_rx_en <= 1;
          spi_raddr <= SpiMasterRegSTAT;
          state <= ST_CHK_WAIT_DATA;
        end
        ST_CHK_WAIT_DATA: begin
          // 等待外部 RAM 数据准备好
          state <= ST_SEND_VIDEO;
        end
        ST_SEND_VIDEO: begin
          if (spi_rdata[5]) begin
            spi_tx_en   <= 1;
            spi_waddr   <= SpiMasterRegSEND;
            spi_wdata   <= i_pixel_data;  // 发送从外部拿到的数据

            pixel_index <= pixel_index + 1;
            if (pixel_index == FrameLen - 1) state <= ST_VIDEO_DONE_REQ;
            else state <= ST_CHK_TRDY_DATA;
          end else state <= ST_CHK_TRDY_DATA;
        end

        ST_VIDEO_DONE_REQ: begin
          spi_rx_en <= 1;
          spi_raddr <= SpiMasterRegSTAT;
          state <= ST_VIDEO_DONE_CHK;
        end
        ST_VIDEO_DONE_CHK: begin
          if (spi_rdata[4]) state <= ST_CS_DISABLE;
          else state <= ST_VIDEO_DONE_REQ;
        end
        ST_CS_DISABLE: state <= ST_DONE_PULSE;
        ST_DONE_PULSE: begin
          o_frame_done <= 1;
          state <= ST_IDLE;
        end
        default: state <= ST_POWER_UP;
      endcase
    end
  end
endmodule

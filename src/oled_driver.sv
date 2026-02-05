`default_nettype wire

module oled_driver (
    input logic clk,   // 系统时钟 (27MHz)
    input logic rst_n, // 全局复位

    //--------------------------------------------------------------
    // 用户控制接口
    //--------------------------------------------------------------
    input  logic i_refresh_start,    // [脉冲] 开始刷新一帧
    input  logic i_disp_buffer_sel,  // [电平] 显示缓冲区选择 (0: Buf0, 1: Buf1)
    output logic o_frame_done,       // [脉冲] 一帧刷新完成
    output logic o_init_done,        // [电平] OLED 初始化完成

    //--------------------------------------------------------------
    // 显存写入接口 (SDPB Port A)
    //--------------------------------------------------------------
    input logic        i_wr_clk,
    input logic        i_wr_en,
    input logic [10:0] i_wr_addr,
    input logic [ 7:0] i_wr_data,

    //--------------------------------------------------------------
    // 物理接口 (OLED)
    //--------------------------------------------------------------
    output logic oled_cs_n,
    output logic oled_d0,
    output logic oled_d1,
    output logic oled_dc,
    output logic oled_res
);

  //==========================================================================
  // 内部信号定义
  //==========================================================================
  logic        spi_tx_en;
  logic [ 2:0] spi_waddr;
  logic [ 7:0] spi_wdata;
  logic        spi_rx_en;
  logic [ 2:0] spi_raddr;
  logic [ 7:0] spi_rdata;
  logic        spi_int;

  logic [ 4:0] init_rom_addr;
  logic [ 7:0] init_rom_data;

  // 显存读取信号
  logic [10:0] vram_rd_addr;
  logic [ 7:0] vram_rd_data;

  // [新增] 用于锁存缓冲区选择信号的寄存器
  logic        disp_buffer_sel_latched;

  logic        oled_clk;
  logic        oled_mosi;

  // 状态机常量
  typedef enum logic [4:0] {
    ST_POWER_UP      = 5'd0,
    ST_OLED_RESET    = 5'd1,
    ST_SPI_CONFIG    = 5'd2,
    ST_SPI_SS        = 5'd3,
    ST_CHK_TRDY_CMD  = 5'd4,
    ST_CHK_WAIT_CMD  = 5'd5,
    ST_SEND_CMD      = 5'd6,
    ST_POLL_TMT_REQ  = 5'd7,
    ST_POLL_TMT_WAIT = 5'd8,

    ST_IDLE           = 5'd9,   // 空闲状态
    ST_VIDEO_PREP     = 5'd10,
    ST_VIDEO_CS_START = 5'd11,

    ST_CHK_TRDY_DATA = 5'd12,
    ST_CHK_WAIT_DATA = 5'd13,
    ST_SEND_VIDEO    = 5'd14,

    ST_VIDEO_DONE_REQ = 5'd15,
    ST_VIDEO_DONE_CHK = 5'd16,
    ST_CS_DISABLE     = 5'd17,
    ST_DONE_PULSE     = 5'd18
  } state_t;

  state_t        state;

  logic   [15:0] delay_cnt;
  logic   [ 4:0] cmd_index;
  logic   [ 9:0] pixel_index;

  localparam integer CmdLen = 25;
  localparam integer FrameLen = 1024;

  assign oled_d0 = oled_clk;
  assign oled_d1 = oled_mosi;

  //==========================================================================
  // IP 实例化
  //==========================================================================
  oled_cmd_rom ssd1306_cmd_instance (
      .clk (clk),
      .addr(init_rom_addr),
      .odat(init_rom_data)
  );

  Gowin_SDPB_VideoRAM u_video_ram (
      .clka  (i_wr_clk),
      .cea   (i_wr_en),
      .ada   (i_wr_addr),
      .din   (i_wr_data),
      .reseta(~rst_n),

      .clkb  (clk),
      .ceb   (1'b1),
      .adb   (vram_rd_addr),
      .dout   (vram_rd_data),
      .resetb(~rst_n),
      .oce  (1'b1)
  );

  // [修改] 读地址的高位现在使用“锁存后”的信号，而不是直接使用 input 信号
  // 这样确保在一帧传输过程中，地址高位绝对不会跳变
  assign vram_rd_addr = {disp_buffer_sel_latched, pixel_index};

  // SPI Master IP
  localparam integer SpiMasterRegRECV = 3'h00;
  localparam integer SpiMasterRegSEND = 3'h01;
  localparam integer SpiMasterRegSTAT = 3'h02;
  localparam integer SpiMasterRegCTRL = 3'h03;
  localparam integer SpiMasterRegSS = 3'h04;

  SPI_MASTER_Top u_spi_master (
      .I_CLK   (clk),
      .I_RESETN(rst_n),
      .I_TX_EN (spi_tx_en),
      .I_WADDR (spi_waddr),
      .I_WDATA (spi_wdata),
      .I_RX_EN (spi_rx_en),
      .I_RADDR (spi_raddr),
      .O_RDATA (spi_rdata),
      .O_SPI_INT(spi_int),
      .SCLK_MASTER(oled_clk),
      .MOSI_MASTER(oled_mosi),
      .SS_N_MASTER(oled_cs_n),
      .MISO_MASTER(1'b0),
      .MISO_SLAVE(),
      .MOSI_SLAVE(),
      .SS_N_SLAVE(),
      .SCLK_SLAVE()
  );

  //==========================================================================
  // 主控制状态机
  //==========================================================================
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state                   <= ST_POWER_UP;
      oled_res                <= 1'b1;
      oled_dc                 <= 1'b0;
      spi_tx_en               <= 1'b0;
      spi_rx_en               <= 1'b0;
      delay_cnt               <= 16'd0;
      cmd_index               <= 5'd0;
      pixel_index             <= 10'd0;
      init_rom_addr           <= 5'd0;
      spi_waddr               <= SpiMasterRegRECV;
      spi_wdata               <= 8'd0;
      spi_raddr               <= 3'd0;
      o_frame_done            <= 1'b0;
      o_init_done             <= 1'b0;

      // [新增] 复位时默认选中 Buffer 0
      disp_buffer_sel_latched <= 1'b0;
    end else begin
      spi_tx_en    <= 1'b0;
      spi_rx_en    <= 1'b0;
      o_frame_done <= 1'b0;

      case (state)
        ST_POWER_UP: begin
          delay_cnt <= delay_cnt + 1'b1;
          if (delay_cnt > 16'd5000) begin
            state     <= ST_OLED_RESET;
            delay_cnt <= 16'd0;
          end
        end

        ST_OLED_RESET: begin
          delay_cnt <= delay_cnt + 1'b1;
          if (delay_cnt == 100) oled_res <= 1'b0;
          if (delay_cnt == 16'd4000) oled_res <= 1'b1;
          if (delay_cnt == 16'd5000) begin
            state     <= ST_SPI_CONFIG;
            delay_cnt <= 16'd0;
          end
        end

        ST_SPI_CONFIG: begin
          spi_tx_en <= 1'b1;
          spi_waddr <= SpiMasterRegCTRL;
          spi_wdata <= 8'h00;
          state     <= ST_SPI_SS;
        end

        ST_SPI_SS: begin
          spi_tx_en     <= 1'b1;
          spi_waddr     <= SpiMasterRegSS;
          spi_wdata     <= 8'h01;
          init_rom_addr <= 5'd0;
          cmd_index     <= 5'd0;
          state         <= ST_CHK_TRDY_CMD;
        end

        ST_CHK_TRDY_CMD: begin
          spi_rx_en <= 1'b1;
          spi_raddr <= SpiMasterRegSTAT;
          state     <= ST_CHK_WAIT_CMD;
        end

        ST_CHK_WAIT_CMD: begin
          state <= ST_SEND_CMD;
        end

        ST_SEND_CMD: begin
          if (spi_rdata[5]) begin
            oled_dc       <= 1'b0;
            spi_tx_en     <= 1'b1;
            spi_waddr     <= SpiMasterRegSEND;
            spi_wdata     <= init_rom_data;

            cmd_index     <= cmd_index + 1'b1;
            init_rom_addr <= cmd_index + 1'b1;

            if (cmd_index == (CmdLen - 1)) state <= ST_POLL_TMT_REQ;
            else state <= ST_CHK_TRDY_CMD;
          end else begin
            state <= ST_CHK_TRDY_CMD;
          end
        end

        ST_POLL_TMT_REQ: begin
          spi_rx_en <= 1'b1;
          spi_raddr <= SpiMasterRegSTAT;
          state     <= ST_POLL_TMT_WAIT;
        end

        ST_POLL_TMT_WAIT: begin
          if (spi_rdata[4]) begin
            o_init_done <= 1'b1;
            state       <= ST_IDLE;
          end else begin
            state <= ST_POLL_TMT_REQ;
          end
        end

        // -------------------------------------------------------------
        // [关键修改] IDLE 状态：锁存缓冲区选择信号
        // -------------------------------------------------------------
        ST_IDLE: begin
          if (i_refresh_start) begin
            // [打拍/锁存]
            // 只有在启动刷新的这一瞬间，读取外部开关的状态
            // 之后无论外部 i_disp_buffer_sel 怎么变，都不会影响本帧数据
            disp_buffer_sel_latched <= i_disp_buffer_sel;

            state <= ST_VIDEO_PREP;
          end
        end

        ST_VIDEO_PREP: begin
          oled_dc     <= 1'b1;
          pixel_index <= 10'd0;
          state       <= ST_VIDEO_CS_START;
        end

        ST_VIDEO_CS_START: begin
          state <= ST_CHK_TRDY_DATA;
        end

        ST_CHK_TRDY_DATA: begin
          spi_rx_en <= 1'b1;
          spi_raddr <= SpiMasterRegSTAT;
          state     <= ST_CHK_WAIT_DATA;
        end

        ST_CHK_WAIT_DATA: begin
          state <= ST_SEND_VIDEO;
        end

        ST_SEND_VIDEO: begin
          if (spi_rdata[5]) begin
            spi_tx_en   <= 1'b1;
            spi_waddr   <= SpiMasterRegSEND;
            spi_wdata   <= vram_rd_data;  // 数据来自锁存后的地址

            pixel_index <= pixel_index + 1'b1;

            if (pixel_index == (FrameLen - 1)) begin
              state <= ST_VIDEO_DONE_REQ;
            end else begin
              state <= ST_CHK_TRDY_DATA;
            end
          end else begin
            state <= ST_CHK_TRDY_DATA;
          end
        end

        ST_VIDEO_DONE_REQ: begin
          spi_rx_en <= 1'b1;
          spi_raddr <= SpiMasterRegSTAT;
          state     <= ST_VIDEO_DONE_CHK;
        end

        ST_VIDEO_DONE_CHK: begin
          if (spi_rdata[4]) begin
            state <= ST_CS_DISABLE;
          end else begin
            state <= ST_VIDEO_DONE_REQ;
          end
        end

        ST_CS_DISABLE: begin
          state <= ST_DONE_PULSE;
        end

        ST_DONE_PULSE: begin
          o_frame_done <= 1'b1;
          state        <= ST_IDLE;  // 返回空闲，等待下一次刷新指令
        end

        default: state <= ST_POWER_UP;
      endcase
    end
  end

endmodule

module flash_to_oled_stream (
    input wire clk,   // 系统时钟 (建议 27MHz)
    input wire rst_n, // 复位

    // --- OLED 物理接口 ---
    output reg  oled_cs_n,
    output reg  oled_dc,    // 0:命令, 1:数据
    output reg  oled_res,
    output wire oled_clk,   // 连接到 D0
    output wire oled_mosi,  // 连接到 D1

    // --- Flash 物理接口 ---
    output reg  flash_cs_n,
    output wire flash_clk,   // 连接到 Flash CLK
    output reg  flash_mosi,  // 连接到 Flash DI
    input  wire flash_miso   // 来自 Flash DO
);

  //==========================================================================
  // 1. 变量声明 (Move to TOP to fix "Undefined variable" error)
  //==========================================================================
  // 状态机状态定义
  localparam ST_RESET = 0;
  localparam ST_LOAD_FIRST = 1;
  localparam ST_INIT_OLED = 2;
  localparam ST_START_FLASH = 3;
  localparam ST_STREAMING = 4;

  // 寄存器定义
  reg [ 2:0] clk_div;
  reg        spi_clk_reg;
  reg [ 2:0] state;
  reg [ 7:0] shift_reg;
  reg [ 3:0] bit_cnt;
  reg [16:0] delay_cnt;
  reg [ 4:0] cmd_index;  // 现在这里先定义，下面就可以用了

  // 查找表数据线
  reg [ 7:0] current_cmd_data;
  reg [ 7:0] flash_cmd_data;

  //==========================================================================
  // 2. 时钟分频
  //==========================================================================
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      clk_div     <= 3'd0;
      spi_clk_reg <= 1'b0;
    end else begin
      clk_div <= clk_div + 1'b1;
      // 50% 占空比 SPI 时钟
      if (clk_div == 3'd3) spi_clk_reg <= 1'b1;
      if (clk_div == 3'd7) spi_clk_reg <= 1'b0;
    end
  end

  // 下降沿更新数据 (Setup)，上升沿采样 (Latch)
  wire spi_tick_n = (clk_div == 3'd7);

  //==========================================================================
  // 3. 初始化指令查找表 (ROM)
  //==========================================================================
  // 使用组合逻辑 case 语句，绝对稳定
  always @(*) begin
    case (cmd_index)
      5'd0: current_cmd_data = 8'hAE;  // Display OFF
      5'd1: current_cmd_data = 8'hD5;  // Set Clock Divide
      5'd2: current_cmd_data = 8'h80;
      5'd3: current_cmd_data = 8'hA8;  // Set Multiplex
      5'd4: current_cmd_data = 8'h3F;
      5'd5: current_cmd_data = 8'hD3;  // Set Offset
      5'd6: current_cmd_data = 8'h00;
      5'd7: current_cmd_data = 8'h40;  // Set Start Line
      5'd8: current_cmd_data = 8'hA1;  // Mirror X
      5'd9: current_cmd_data = 8'hC8;  // Mirror Y
      5'd10: current_cmd_data = 8'h20;  // Set Memory Mode
      5'd11: current_cmd_data = 8'h00;  // Horizontal Mode (关键!)
      5'd12: current_cmd_data = 8'hDA;  // COM Pins
      5'd13: current_cmd_data = 8'h12;
      5'd14: current_cmd_data = 8'h81;  // Contrast
      5'd15: current_cmd_data = 8'hCF;
      5'd16: current_cmd_data = 8'hD9;  // Pre-charge
      5'd17: current_cmd_data = 8'hF1;
      5'd18: current_cmd_data = 8'hDB;  // VCOMH
      5'd19: current_cmd_data = 8'h30;
      5'd20: current_cmd_data = 8'hA4;  // Resume
      5'd21: current_cmd_data = 8'hA6;  // Normal Display
      5'd22: current_cmd_data = 8'h8D;  // Charge Pump
      5'd23: current_cmd_data = 8'h14;
      5'd24: current_cmd_data = 8'hAF;  // Display ON
      default: current_cmd_data = 8'h00;  // NOP
    endcase
  end

  localparam INIT_LEN = 25;

  // Flash 读指令查找表 (03h + 100000h)
  always @(*) begin
    case (cmd_index)
      5'd0: flash_cmd_data = 8'h03;  // Read Cmd
      5'd1: flash_cmd_data = 8'h10;  // Addr High (1MB)
      5'd2: flash_cmd_data = 8'h00;  // Addr Mid
      5'd3: flash_cmd_data = 8'h00;  // Addr Low
      default: flash_cmd_data = 8'h00;
    endcase
  end

  //==========================================================================
  // 4. 连线与状态机逻辑
  //==========================================================================

  // --- 直通逻辑 ---
  assign oled_mosi = (state == ST_STREAMING) ? flash_miso : shift_reg[7];

  // Flash MOSI 逻辑
  always @(*) flash_mosi = (state == ST_START_FLASH) ? shift_reg[7] : 1'b0;

  // 时钟路由
  assign oled_clk  = spi_clk_reg;
  assign flash_clk = spi_clk_reg;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state      <= ST_RESET;
      oled_cs_n  <= 1'b1;
      flash_cs_n <= 1'b1;
      oled_dc    <= 1'b0;
      oled_res   <= 1'b0;  // 复位中
      bit_cnt    <= 4'd7;
      delay_cnt  <= 17'd0;
      cmd_index  <= 5'd0;
      shift_reg  <= 8'd0;
    end else begin

      if (state == ST_RESET) begin
        delay_cnt <= delay_cnt + 1'b1;
        // 仿真时用短延时(20)，上板时用长延时(20000)
        if (delay_cnt == 100) oled_res <= 1'b0;
        if (delay_cnt == 10000) oled_res <= 1'b1;

        if (delay_cnt == 17'd20000) begin
          state <= ST_LOAD_FIRST;
          cmd_index <= 0;
        end
      end else if (state == ST_LOAD_FIRST) begin
        // 预加载第一个字节
        shift_reg <= current_cmd_data;
        bit_cnt   <= 4'd7;
        state     <= ST_INIT_OLED;
        oled_cs_n <= 1'b0;  // 选中 OLED
      end else if (spi_tick_n) begin
        case (state)
          // ------------------------------------------------
          // 发送 OLED 初始化指令
          // ------------------------------------------------
          ST_INIT_OLED: begin
            if (bit_cnt == 0) begin
              bit_cnt <= 4'd7;
              if (cmd_index == INIT_LEN - 1) begin
                state      <= ST_START_FLASH;
                cmd_index  <= 0;
                oled_cs_n  <= 1'b1;  // 结束 OLED
                flash_cs_n <= 1'b0;  // 选中 Flash
                shift_reg  <= 8'h03;  // 加载 Flash 读指令
              end else begin
                cmd_index <= cmd_index + 1'b1;
              end
            end else begin
              shift_reg <= {shift_reg[6:0], 1'b0};
              bit_cnt   <= bit_cnt - 1'b1;
            end

            // 数据加载逻辑
            if (bit_cnt == 0 && cmd_index != INIT_LEN - 1) begin
              case (cmd_index + 1)
                5'd1:  shift_reg <= 8'hD5;
                5'd2:  shift_reg <= 8'h80;
                5'd3:  shift_reg <= 8'hA8;
                5'd4:  shift_reg <= 8'h3F;
                5'd5:  shift_reg <= 8'hD3;
                5'd6:  shift_reg <= 8'h00;
                5'd7:  shift_reg <= 8'h40;
                5'd8:  shift_reg <= 8'hA1;
                5'd9:  shift_reg <= 8'hC8;
                5'd10: shift_reg <= 8'h20;
                5'd11: shift_reg <= 8'h00;
                5'd12: shift_reg <= 8'hDA;
                5'd13: shift_reg <= 8'h12;
                5'd14: shift_reg <= 8'h81;
                5'd15: shift_reg <= 8'hCF;
                5'd16: shift_reg <= 8'hD9;
                5'd17: shift_reg <= 8'hF1;
                5'd18: shift_reg <= 8'hDB;
                5'd19: shift_reg <= 8'h30;
                5'd20: shift_reg <= 8'hA4;
                5'd21: shift_reg <= 8'hA6;
                5'd22: shift_reg <= 8'h8D;
                5'd23: shift_reg <= 8'h14;
                5'd24: shift_reg <= 8'hAF;
              endcase
            end
          end

          // ------------------------------------------------
          // 发送 Flash 读指令
          // ------------------------------------------------
          ST_START_FLASH: begin
            if (bit_cnt == 0) begin
              bit_cnt <= 4'd7;
              if (cmd_index == 3) begin
                state     <= ST_STREAMING;
                oled_cs_n <= 1'b0;  // 选中 OLED
                oled_dc   <= 1'b1;  // 数据模式
              end else begin
                cmd_index <= cmd_index + 1'b1;
                // 手动加载下一个 Flash 指令字节
                case (cmd_index + 1)
                  5'd1: shift_reg <= 8'h10;
                  5'd2: shift_reg <= 8'h00;
                  5'd3: shift_reg <= 8'h00;
                endcase
              end
            end else begin
              shift_reg <= {shift_reg[6:0], 1'b0};
              bit_cnt   <= bit_cnt - 1'b1;
            end
          end

          // ------------------------------------------------
          // 直通模式
          // ------------------------------------------------
          ST_STREAMING: begin
            flash_cs_n <= 1'b0;
            oled_cs_n  <= 1'b0;
            oled_dc    <= 1'b1;
          end
        endcase
      end
    end
  end

endmodule

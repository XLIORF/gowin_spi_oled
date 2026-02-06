`default_nettype wire

module oled_top (
    input  wire clk,
    input  wire rst_n,
    output wire oled_cs_n,
    oled_clk,
    oled_mosi,
    oled_dc,
    oled_res
);

  // --- 信号连接 ---
  logic drv_init_done, drv_frame_done, drv_refresh;
  logic [9:0] drv_pixel_addr;
  logic [7:0] drv_pixel_data;

  logic proc_busy, frame_submit;

  logic char_start, char_done, text_wr_en;
  logic [6:0] char_ascii;
  logic [3:0] char_row, char_col;
  logic [10:0] text_wr_addr;
  logic [ 7:0] text_wr_data;

  // ============================================================
  // 1. OLED Driver (纯搬运)
  // ============================================================
  oled_driver u_driver (
      .clk(clk),
      .rst_n(rst_n),
      .i_start_refresh(drv_refresh),
      .o_frame_done(drv_frame_done),
      .o_init_done(drv_init_done),
      .o_pixel_addr(drv_pixel_addr),
      .i_pixel_data(drv_pixel_data),
      .oled_cs_n(oled_cs_n),
      .oled_d0(oled_clk),
      .oled_d1(oled_mosi),
      .oled_dc(oled_dc),
      .oled_res(oled_res)
  );

  // ============================================================
  // 2. Image Processor (含显存 & 叠加逻辑)
  // ============================================================
  image_processor u_processor (
      .clk  (clk),
      .rst_n(rst_n),

      // 这一帧画完了，提交！
      .i_frame_submit  (frame_submit),
      // 处理器忙信号
      .o_processor_busy(proc_busy),

      // 字符写输入 (直接连接引擎)
      .i_text_wr_en  (text_wr_en),
      .i_text_wr_addr(text_wr_addr),
      .i_text_wr_data(text_wr_data),

      // 驱动连接
      .i_driver_init_done(drv_init_done),
      .i_driver_frame_done(drv_frame_done),
      .i_driver_pixel_addr(drv_pixel_addr),
      .o_driver_pixel_data(drv_pixel_data),
      .o_driver_refresh(drv_refresh)
  );

  // ============================================================
  // 3. 字符引擎
  // ============================================================
  oled_ascii_engine_prom u_text_engine (
      .clk(clk),
      .rst_n(rst_n),
      .i_start(char_start),
      .i_char(char_ascii),
      .i_row(char_row),
      .i_col(char_col),
      .i_buf_sel(1'b0),  // 忽略
      .o_done(char_done),
      .o_vram_en(text_wr_en),
      .o_vram_addr(text_wr_addr),
      .o_vram_data(text_wr_data),
      .o_vram_clk()
  );

  // ============================================================
  // 4. 字符串逻辑: "hello,fpga"
  // ============================================================
  reg [3:0] step;
  reg [3:0] str_idx;  // 字符串索引 0-9

  // 字符串查找表
  function [6:0] get_str_char(input [3:0] idx);
    case (idx)
      0: get_str_char = "h";
      1: get_str_char = "e";
      2: get_str_char = "l";
      3: get_str_char = "l";
      4: get_str_char = "o";
      5: get_str_char = ",";
      6: get_str_char = "f";
      7: get_str_char = "p";
      8: get_str_char = "g";
      9: get_str_char = "a";
      default: get_str_char = " ";
    endcase
  endfunction

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      step <= 0;
      char_start <= 0;
      frame_submit <= 0;
      str_idx <= 0;
    end else begin
      // 脉冲复位
      char_start   <= 0;
      frame_submit <= 0;

      case (step)
        // 0. 等待 Processor 准备好 (即背景已填充完毕)
        0: begin
          if (!proc_busy && drv_init_done) begin
            step    <= 1;
            str_idx <= 0;
          end
        end

        // 1. 发起写字符请求
        1: begin
          char_ascii <= get_str_char(str_idx);
          char_row   <= 3;  // 第3行
          char_col   <= 3 + str_idx;  // 列向右递增
          char_start <= 1;  // 触发引擎
          step       <= 2;
        end

        // 2. 等待字符写完
        2: begin
          if (char_done) begin
            if (str_idx == 9) begin
              step <= 3;  // 全部写完了
            end else begin
              str_idx <= str_idx + 1;
              step    <= 1; // 写下一个字
            end
          end
        end

        // 3. 提交这一帧
        3: begin
          frame_submit <= 1;  // 触发刷新
          step         <= 4;
        end

        // 4. 等待 Processor 忙起来 (进入刷新状态)
        4: begin
          if (proc_busy) begin
            step <= 0;  // 回到起点，等待下一帧
          end
        end
      endcase
    end
  end

endmodule

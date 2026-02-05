`default_nettype wire

module oled_demo_top (
    input wire clk,
    input wire rst_n,

    // OLED IO
    output wire oled_cs_n,
    output wire oled_clk,
    output wire oled_mosi,
    output wire oled_dc,
    output wire oled_res
);

  // 内部控制信号
  logic        refresh_start;
  logic        disp_buf_sel;
  logic        init_done;
  logic        frame_done;

  // 字符引擎信号
  logic        char_start;
  logic        char_done;
  logic [ 6:0] char_ascii;
  logic [ 3:0] char_row;
  logic [ 3:0] char_col;
  logic        char_buf_sel;

  // 显存写接口 (连接 Engine -> Driver)
  logic        wr_clk;
  logic        wr_en;
  logic [10:0] wr_addr;
  logic [ 7:0] wr_data;

  // 演示状态机
  reg   [ 2:0] demo_state;
  reg   [ 3:0] str_idx;

  // ============================================================
  // 1. 实例化 OLED 驱动
  // ============================================================
  oled_driver u_driver (
      .clk              (clk),
      .rst_n            (rst_n),
      .i_refresh_start  (refresh_start),
      .i_disp_buffer_sel(disp_buf_sel),
      .o_frame_done     (frame_done),
      .o_init_done      (init_done),

      .i_wr_clk (wr_clk),
      .i_wr_en  (wr_en),
      .i_wr_addr(wr_addr),
      .i_wr_data(wr_data),

      .oled_cs_n(oled_cs_n),
      .oled_d0  (oled_clk),
      .oled_d1  (oled_mosi),
      .oled_dc  (oled_dc),
      .oled_res (oled_res)
  );

  // ============================================================
  // 2. 实例化 字符引擎 (内置 ROM)
  // ============================================================
  oled_ascii_engine_prom u_text_engine (
      .clk      (clk),
      .rst_n    (rst_n),
      .i_start  (char_start),
      .i_char   (char_ascii),
      .i_row    (char_row),
      .i_col    (char_col),
      .i_buf_sel(char_buf_sel),
      .o_done   (char_done),

      .o_vram_clk (wr_clk),
      .o_vram_en  (wr_en),
      .o_vram_addr(wr_addr),
      .o_vram_data(wr_data)
  );

  // ============================================================
  // 3. 字符串显示逻辑: "Hello FPGA"
  // ============================================================
  function [6:0] get_hello_str(input [3:0] idx);
    case (idx)
      0: get_hello_str = "H";
      1: get_hello_str = "e";
      2: get_hello_str = "l";
      3: get_hello_str = "l";
      4: get_hello_str = "o";
      5: get_hello_str = " ";
      6: get_hello_str = "F";
      7: get_hello_str = "P";
      8: get_hello_str = "G";
      9: get_hello_str = "A";
      default: get_hello_str = " ";
    endcase
  endfunction

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      demo_state    <= 0;
      str_idx       <= 0;
      char_start    <= 0;
      refresh_start <= 0;
      disp_buf_sel  <= 0;
      char_buf_sel  <= 0;
    end else begin
      char_start    <= 0;
      refresh_start <= 0;

      case (demo_state)
        // 0. 等待初始化
        0: begin
          if (init_done) begin
            demo_state <= 1;
            str_idx    <= 0;
          end
        end

        // 1. 发送写字符指令
        1: begin
          char_ascii   <= get_hello_str(str_idx);
          char_row     <= 3;  // 屏幕中间行
          char_col     <= 3 + str_idx;  // 横向偏移
          char_buf_sel <= 0;  // 写入 Buffer 0
          char_start   <= 1;  // 触发

          demo_state   <= 2;
        end

        // 2. 等待字符写完
        2: begin
          if (char_done) begin
            if (str_idx == 9) begin
              demo_state <= 3;  // 全部写完
            end else begin
              str_idx    <= str_idx + 1;
              demo_state <= 1; // 下一个字
            end
          end
        end

        // 3. 刷新显示 Buffer 0
        3: begin
          disp_buf_sel  <= 0;
          refresh_start <= 1;
          demo_state    <= 4;
        end

        // 4. 停机
        4: begin
          // 保持显示
        end
      endcase
    end
  end

endmodule

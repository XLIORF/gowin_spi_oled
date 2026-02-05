`default_nettype wire

module oled_ascii_engine_prom (
    input logic clk,
    input logic rst_n,

    // --- 用户控制接口 ---
    input  logic i_start,      // 启动脉冲
    input  logic [6:0] i_char, // ASCII 字符
    input  logic [3:0] i_row,  // 行号 (Page 0-7)
    input  logic [4:0] i_col,  // 列号(0-21个字符)
    input  logic i_buf_sel,    // 写入哪个缓冲区
    output logic o_done,       // 完成

    // --- 连接到 OLED Driver ---
    output logic        o_vram_clk,
    output logic        o_vram_en,
    output logic [10:0] o_vram_addr,
    output logic [ 7:0] o_vram_data
);

  // 状态机
  typedef enum logic [2:0] {
    IDLE,
    SET_ROM_ADDR,
    WAIT_ROM_DATA,
    WRITE_VRAM,
    CHECK_LOOP
  } state_t;

  state_t state;

  // 内部信号
  logic [9:0] rom_addr;
  logic [7:0] rom_data;
  logic [2:0] col_cnt;  // 0-7

  assign o_vram_clk = clk;

  // ============================================================
  // [关键修改 1] VRAM 地址计算：改为 6 像素宽度
  // ============================================================
  // 1. Buffer偏移: 1024
  // 2. 行偏移: Page * 128 ({i_row, 7'd0})
  // 3. 列偏移: CharIndex * 6 (以前是 *8)
  //    Verilog中 *6 可以写成 (i_col << 2) + (i_col << 1) 或者直接写 * 6
  // ------------------------------------------------------------
  logic [10:0] char_start_addr;

  always_comb begin
    // char_start_addr = i_col * 6
    char_start_addr = (i_col * 6);
  end

  wire [10:0] vram_base_addr = (i_buf_sel ? 11'd1024 : 11'd0) + {i_row, 7'd0} + char_start_addr;

  // ============================================================
  // 1. 实例化 ROM IP (保持不变，ROM内部还是8字节一个字，方便寻址)
  // ============================================================
  Gowin_ROM_Font u_font_rom (
      .dout(rom_data),
      .clk(clk),
      .oce(1'b1),
      .ce(1'b1),
      .reset(~rst_n),
      .ad(rom_addr)
  );

  // ============================================================
  // 2. 状态机逻辑
  // ============================================================
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state       <= IDLE;
      o_done      <= 0;
      o_vram_en   <= 0;
      o_vram_addr <= 0;
      o_vram_data <= 0;
      rom_addr    <= 0;
      col_cnt     <= 0;
    end else begin
      o_done    <= 0;
      o_vram_en <= 0;

      case (state)
        IDLE: begin
          if (i_start) begin
            col_cnt <= 0;
            state   <= SET_ROM_ADDR;
          end
        end

        // 设置 ROM 地址 (ROM 还是按照 8字节/字 寻址，这很简单)
        SET_ROM_ADDR: begin
          rom_addr <= {i_char, col_cnt};
          state    <= WAIT_ROM_DATA;
        end

        WAIT_ROM_DATA: begin
          state <= WRITE_VRAM;
        end

        WRITE_VRAM: begin
          o_vram_en   <= 1;
          // VRAM 写入地址是紧凑的 6像素步进
          o_vram_addr <= vram_base_addr + col_cnt;
          o_vram_data <= rom_data;
          state       <= CHECK_LOOP;
        end

        // [关键修改 2] 循环次数改为 0~5 (共6列)
        // 你的字库是 5x7，第6列通常是 padding 0x00，作为字符间隔
        // 这样字符之间只有 1 个像素的间隙，非常紧凑
        CHECK_LOOP: begin
          if (col_cnt == 5) begin  // 0,1,2,3,4,5 -> 结束
            o_done <= 1;
            state  <= IDLE;
          end else begin
            col_cnt <= col_cnt + 1;
            state   <= SET_ROM_ADDR;
          end
        end
      endcase
    end
  end

endmodule

`timescale 1ns / 1ps

module tb_oled_driver;

  // ============================================================
  // 1. 信号定义
  // ============================================================
  logic        clk;
  logic        rst_n;

  // 用户控制接口
  logic        i_refresh_start;
  logic        i_disp_buffer_sel;
  logic        o_frame_done;
  logic        o_init_done;

  // 显存写入接口
  logic        i_wr_clk;
  logic        i_wr_en;
  logic [10:0] i_wr_addr;
  logic [ 7:0] i_wr_data;

  // 物理接口
  logic        oled_cs_n;
  logic        oled_d0;
  logic        oled_d1;
  logic        oled_dc;
  logic        oled_res;

  // ============================================================
  // 2. 实例化待测模块 (DUT)
  // ============================================================
  oled_driver u_dut (
      .clk              (clk),
      .rst_n            (rst_n),
      .i_refresh_start  (i_refresh_start),
      .i_disp_buffer_sel(i_disp_buffer_sel),
      .o_frame_done     (o_frame_done),
      .o_init_done      (o_init_done),
      .i_wr_clk         (i_wr_clk),
      .i_wr_en          (i_wr_en),
      .i_wr_addr        (i_wr_addr),
      .i_wr_data        (i_wr_data),
      .oled_cs_n        (oled_cs_n),
      .oled_d0          (oled_d0),
      .oled_d1          (oled_d1),
      .oled_dc          (oled_dc),
      .oled_res         (oled_res)
  );

  // ============================================================
  // 3. 时钟生成
  // ============================================================
  initial begin
    clk = 0;
    forever #18.519 clk = ~clk;  // 27MHz
  end
  assign i_wr_clk = clk;

  // ============================================================
  // 4. 主测试流程
  // ============================================================
  initial begin
    // --- 初始化 ---
    rst_n             = 0;
    i_refresh_start   = 0;
    i_disp_buffer_sel = 0;
    i_wr_en           = 0;
    i_wr_addr         = 0;
    i_wr_data         = 0;

    // --- 1. 复位释放 ---
    #100;
    rst_n = 1;
    $display("[%0t] Reset Released.", $realtime);

    // --- 2. 等待 OLED 初始化完成 ---
    $display("[%0t] Waiting for OLED Initialization...", $realtime);
    wait (o_init_done == 1);
    $display("[%0t] OLED Initialization DONE.", $realtime);

    // --- 3. 向 Buffer 0 写入测试数据 (0xAA) ---
    $display("[%0t] Writing Pattern 0xAA to Buffer 0...", $realtime);
    @(posedge clk);
    for (int i = 0; i < 1024; i++) begin
      i_wr_en   <= 1;
      i_wr_addr <= i;  // Buffer 0 (0~1023)
      i_wr_data <= 8'hAA;  // 10101010
      @(posedge clk);
    end
    i_wr_en <= 0;
    @(posedge clk);

    // --- 4. 触发显示 Buffer 0 ---
    $display("[%0t] Triggering Display Refresh (Buffer 0)...", $realtime);
    i_disp_buffer_sel <= 0;
    i_refresh_start   <= 1;
    @(posedge clk);
    i_refresh_start <= 0;

    // --- 5. 等待一帧显示完成 ---
    wait (o_frame_done == 1);
    $display("[%0t] Frame 0 Display DONE.", $realtime);
    // 等待脉冲结束
    @(negedge o_frame_done);

    // --- 6. 向 Buffer 1 写入测试数据 (0xFF) ---
    $display("[%0t] Writing Pattern 0xFF to Buffer 1...", $realtime);
    @(posedge clk);
    for (int i = 0; i < 1024; i++) begin
      i_wr_en   <= 1;
      i_wr_addr <= 1024 + i;  // Buffer 1 (1024~2047)
      i_wr_data <= 8'hFF;  // 全白
      @(posedge clk);
    end
    i_wr_en <= 0;
    @(posedge clk);

    // --- 7. 切换到 Buffer 1 并触发刷新 ---
    $display("[%0t] Triggering Display Refresh (Buffer 1)...", $realtime);
    i_disp_buffer_sel <= 1;  // 切换缓冲区
    i_refresh_start   <= 1;
    @(posedge clk);
    i_refresh_start <= 0;

    // --- 8. 等待第二帧完成 ---
    wait (o_frame_done == 1);
    $display("[%0t] Frame 1 Display DONE.", $realtime);

    #1000;
    $finish;
  end

  // ============================================================
  // 5. SPI 监视器 (复用你之前的优秀代码，稍作修改以适应新逻辑)
  // ============================================================
  // 只监视 DATA 传输，验证数据是否正确 (0xAA 和 0xFF)
  initial begin
    automatic logic [7:0] spi_byte;
    automatic int bit_cnt;

    forever begin
      @(negedge oled_cs_n);

      // 如果是数据模式，开始捕获
      if (oled_dc) begin
        spi_byte = 0;
        // 捕获 8 bit
        for (bit_cnt = 0; bit_cnt < 8; bit_cnt++) begin
          @(posedge oled_d0);
          spi_byte = {spi_byte[6:0], oled_d1};
        end

        // 打印少量样本，避免刷屏
        if (u_dut.pixel_index % 128 == 0) begin
          $display("[%0t] SPI Monitor: Pixel[%0d] = 0x%h (BufSel=%0d)", $realtime,
                   u_dut.pixel_index, spi_byte, u_dut.disp_buffer_sel_latched);
        end
      end
    end
  end

endmodule

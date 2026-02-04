`timescale 1ns / 1ps

module tb_oled_video_driver;

  // ============================================================
  // 1. 信号定义
  // ============================================================
  logic clk;
  logic rst_n;

  logic oled_cs_n;
  logic oled_d0;
  logic oled_d1;
  logic oled_dc;
  logic oled_res;

  // ============================================================
  // 2. 状态机定义（与DUT保持一致）
  // ============================================================
  typedef enum logic [4:0] {
    ST_POWER_UP       = 5'd0,
    ST_OLED_RESET     = 5'd1,
    ST_SPI_CONFIG     = 5'd2,
    ST_SPI_SS         = 5'd3,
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

  // ============================================================
  // 3. 实例化待测模块 (DUT)
  // ============================================================
  oled_video_driver u_dut (
      .clk      (clk),
      .rst_n    (rst_n),
      .oled_cs_n(oled_cs_n),
      .oled_d0  (oled_d0),
      .oled_d1  (oled_d1),
      .oled_dc  (oled_dc),
      .oled_res (oled_res)
  );

  // ============================================================
  // 4. 时钟生成
  // ============================================================
  initial begin
    clk = 0;
    forever #18.519 clk = ~clk;  // 约27MHz (1000/27/2 ≈ 18.519ns)
  end

  // ============================================================
  // 5. 主测试流程
  // ============================================================
  initial begin
    $display("[%0t] Simulation Started.", $realtime);

    // 初始化信号
    rst_n = 1'b1;

    // 复位过程
    #100;
    rst_n = 1'b0;
    #200;
    rst_n = 1'b1;

    $display("[%0t] Reset Released.", $realtime);

    // 监控状态机
    forever begin
      @(posedge clk);
      if (u_dut.state != u_dut.state) begin
        $display("[%0t] State changed to: %0d", $realtime, u_dut.state);
      end
    end
  end

  // ============================================================
  // 6. SPI监视器 - 完整记录所有传输字节
  // ============================================================
  initial begin : spi_monitor
    // 使用 automatic 关键字声明变量
    automatic logic [7:0] spi_data;
    automatic int byte_count;
    automatic int cmd_count = 0;
    automatic int data_count = 0;
    automatic int transaction_count = 0;
    automatic logic in_transaction;

    forever begin
      // 等待片选下降沿
      @(negedge oled_cs_n);

      // 开始新的事务
      in_transaction = 1;
      transaction_count++;
      byte_count = 0;

      $display("\n=========================================");
      $display("[%0t] SPI Transaction #%0d START (DC=%0d, State=%0d)", $realtime,
               transaction_count, oled_dc, u_dut.state);
      $display("=========================================");

      // 收集所有数据直到片选释放
      while (in_transaction) begin
        spi_data = 8'h00;

        // 收集8位数据（一个字节）
        for (int i = 0; i < 8; i++) begin
          // 如果在传输过程中CS变高，则退出
          if (oled_cs_n) begin
            in_transaction = 0;
            break;
          end

          // 等待时钟上升沿
          @(posedge oled_d0);
          #1;  // 避免竞争
          spi_data = {spi_data[6:0], oled_d1};
        end

        // 如果CS已经变高，跳过这个字节
        if (!in_transaction) break;

        byte_count++;

        // 根据DC信号分类
        if (oled_dc) begin  // 数据模式
          data_count++;
          $display("[%0t] DATA[%4d]: 0x%02h (Decimal: %3d, Binary: %8b)", $realtime, data_count,
                   spi_data, spi_data, spi_data);
        end else begin  // 命令模式
          cmd_count++;
          $display("[%0t] CMD[%2d]:   0x%02h (Decimal: %3d, Binary: %8b)", $realtime, cmd_count,
                   spi_data, spi_data, spi_data);
        end

        // 短暂延迟，避免无限循环
        #10;

        // 再次检查CS状态
        if (oled_cs_n) begin
          in_transaction = 0;
          break;
        end
      end

      // 事务结束
      $display("=========================================");
      $display("[%0t] SPI Transaction #%0d END", $realtime, transaction_count);
      $display("  Total bytes: %0d", byte_count);
      $display("  CMD bytes: %0d", cmd_count);
      $display("  DATA bytes: %0d", data_count);
      $display("=========================================\n");
    end
  end

  // ============================================================
  // 7. 字节计数监控（简化版）
  // ============================================================
  initial begin : byte_counter
    automatic int   total_bytes_sent = 0;
    automatic int   total_cmd_bytes = 0;
    automatic int   total_data_bytes = 0;
    automatic int   bytes_in_this_transaction;
    automatic logic current_dc;

    forever begin
      // 监控片选信号变化
      @(negedge oled_cs_n);

      // 记录事务开始时的DC值
      current_dc = oled_dc;
      bytes_in_this_transaction = 0;

      // 在每个SPI时钟边沿检查
      while (oled_cs_n == 0) begin
        // 等待8个时钟沿（一个字节）
        repeat (8) begin
          @(posedge oled_d0);
        end
        bytes_in_this_transaction++;

        // 短暂延迟避免无限循环
        #10;
      end

      total_bytes_sent += bytes_in_this_transaction;

      if (current_dc) begin
        total_data_bytes += bytes_in_this_transaction;
        $display("[%0t] DATA Transaction: %0d bytes (Total DATA: %0d)", $realtime,
                 bytes_in_this_transaction, total_data_bytes);
      end else begin
        total_cmd_bytes += bytes_in_this_transaction;
        $display("[%0t] CMD Transaction: %0d bytes (Total CMD: %0d)", $realtime,
                 bytes_in_this_transaction, total_cmd_bytes);
      end

      $display("[%0t] TOTAL bytes sent: %0d", $realtime, total_bytes_sent);
    end
  end

  // ============================================================
  // 7. 超时检测
  // ============================================================
  initial begin
    #50_000_000;  // 50ms超时
    $display("[%0t] ERROR: Simulation Timeout!", $realtime);
    $finish;
  end

  // ============================================================
  // 8. 波形记录
  // ============================================================
  initial begin
    $dumpfile("tb_oled_video_driver.vcd");
    $dumpvars(0, tb_oled_video_driver);
  end

endmodule

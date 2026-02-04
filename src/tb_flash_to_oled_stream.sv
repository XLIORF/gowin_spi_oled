`timescale 1ns / 1ps

module tb_flash_to_oled_stream;

    // ============================================================
    // 1. 信号定义
    // ============================================================
    reg clk;
    reg rst_n;
    reg flash_miso;

    wire oled_cs_n;
    wire oled_dc;
    wire oled_res;
    wire oled_clk;
    wire oled_mosi;
    wire flash_cs_n;
    wire flash_clk;
    wire flash_mosi;

    // ============================================================
    // 2. 实例化被测模块 (DUT)
    // ============================================================
    flash_to_oled_stream uut (
        .clk(clk),
        .rst_n(rst_n),
        .oled_cs_n(oled_cs_n),
        .oled_dc(oled_dc),
        .oled_res(oled_res),
        .oled_clk(oled_clk),
        .oled_mosi(oled_mosi),
        .flash_cs_n(flash_cs_n),
        .flash_clk(flash_clk),
        .flash_mosi(flash_mosi),
        .flash_miso(flash_miso)
    );

    // ============================================================
    // 3. 时钟生成 (27MHz)
    // ============================================================
    initial begin
        clk = 0;
        forever #18.5 clk = ~clk;
    end

    // ============================================================
    // 4. SPI 协议监视器 (核心修改部分)
    // ============================================================
    // 只要 CS 拉低，就开始在时钟上升沿采集 MOSI 数据
    // 每采集 8 位，打印一次 log
    
    reg [7:0] monitor_shift_reg;
    integer   monitor_bit_cnt;

    always @(posedge oled_clk or posedge oled_cs_n) begin
        if (oled_cs_n) begin
            // CS 为高时复位计数器
            monitor_bit_cnt = 0;
            monitor_shift_reg = 0;
        end else begin
            // SPI Mode 0/3 通常在上升沿采样数据
            monitor_shift_reg = {monitor_shift_reg[6:0], oled_mosi};
            monitor_bit_cnt = monitor_bit_cnt + 1;

            if (monitor_bit_cnt == 8) begin
                monitor_bit_cnt = 0; // 重置计数
                
                // 打印当前传输的字节类型 (CMD 或 DATA)
                if (oled_dc == 0) begin
                    $write("[SPI Monitor] Time %t: CMD  -> 0x%h ", $time, monitor_shift_reg);
                    // 简单的指令解码，方便你看懂
                    case (monitor_shift_reg)
                        8'hAE: $display("(Display OFF)");
                        8'hAF: $display("(Display ON)");
                        8'h8D: $display("(Charge Pump Setting)");
                        8'h14: $display("(Enable Charge Pump)");
                        8'h20: $display("(Set Memory Mode)");
                        8'h00: $display("(Horiz/Low Col Addr)");
                        8'h10: $display("(High Col Addr)");
                        8'hB0: $display("(Set Page Start)");
                        default: $display("(Unknown Cmd)");
                    endcase
                end else begin
                    $display("[SPI Monitor] Time %t: DATA -> 0x%h (Pixel)", $time, monitor_shift_reg);
                end
            end
        end
    end

    // ============================================================
    // 5. 模拟 Flash 数据 (产生假视频流)
    // ============================================================
    reg [7:0] fake_video_pattern = 8'hA5; // 10100101 的斑马纹
    integer flash_bit_cnt = 0;

    always @(negedge flash_clk or posedge flash_cs_n) begin
        if (flash_cs_n) begin
            flash_bit_cnt <= 0;
            flash_miso <= 0;
        end else begin
            flash_bit_cnt <= flash_bit_cnt + 1;
            // 0x03指令(8) + 24位地址 = 32位等待
            if (flash_bit_cnt >= 32) begin
                flash_miso <= fake_video_pattern[7];
                fake_video_pattern <= {fake_video_pattern[6:0], fake_video_pattern[7]};
            end else begin
                flash_miso <= 0;
            end
        end
    end

    // ============================================================
    // 6. 测试流程
    // ============================================================
    initial begin
        $dumpfile("wave.vcd");
        $dumpvars(0, tb_flash_to_oled_stream);

        rst_n = 0;
        #100;
        rst_n = 1;
        $display("--------------------------------------------");
        $display("Simulation Start: Waiting for transmission...");
        $display("--------------------------------------------");

        // 跑足够长的时间，覆盖初始化和部分视频传输
        // 注意：如果你改了 RTL 里的延时参数为 20，这里 50us 就够了
        // 如果是 200000，这里需要跑 2ms 以上
        #20000000; 

        $display("--------------------------------------------");
        $display("Simulation Finished.");
        $finish;
    end

endmodule
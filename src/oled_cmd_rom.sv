module oled_cmd_rom (
    input logic clk,
    input logic [4:0] addr,
    output logic [7:0] odat
);
  logic [7:0] rom[25];
  initial begin
    rom[0] = 8'hAE;  // 关闭显示
    // --- 时钟与多路复用 ---
    rom[1] = 8'hD5;  // [Set Display Clock Divide] 设置时钟分频
    rom[2] = 8'h80;  // -> 默认值 (频率居中)
    rom[3] = 8'hA8;  // [Set Multiplex Ratio] 设置多路复用率
    rom[4] = 8'h3F;  // -> 64MUX (对应 128x64 屏幕的高度)
    // --- 画面偏移与起始行 ---
    rom[5] = 8'hD3;  // [Set Display Offset] 设置显示偏移
    rom[6] = 8'h00;  // -> 无偏移
    rom[7] = 8'h40;  // [Set Start Line] 设置起始行 (Line 0)
    // --- 屏幕方向控制 ---
    rom[8] = 8'hA1;  //[Set Segment Re-map] 左右翻转 (A0:正常, A1:翻转)
    rom[9] = 8'hC8;  //[Set COM Output Scan] 上下翻转 (C0:正常, C8:翻转) 注意：如果画面倒了，把 C0 改成 C8
    // --- 寻址模式  ---
    rom[10] = 8'h20;  // [Set Memory Addressing Mode] 设置内存寻址模式
    rom[11] = 8'h00;  // -> 00: 水平模式 (Horizontal)
                      // 说明：写完一行(128字节)后，指针自动换行到下一页。
                      // 这允许我们像发送流一样连续发数据，不用手动切页。
    // --- 硬件引脚配置 ---
    rom[12] = 8'hDA;  // [Set COM Pins Hardware Config]
    rom[13] = 8'h12;  // -> 默认交错模式 (针对 128x64)
    // --- 亮度与电源 ---
    rom[14] = 8'h81;  // [Set Contrast Control] 设置对比度(亮度)
    rom[15] = 8'hCF;  // -> 亮度值 (00-FF)，CF 比较亮
    rom[16] = 8'hD9;  // [Set Pre-charge Period] 设置预充电周期
    rom[17] = 8'hF1;  // -> 这里的 F1 可以提升亮度表现
    rom[18] = 8'hDB;  // [Set VCOMH Deselect Level]
    rom[19] = 8'h30;  // -> 0.83 x VCC
    // --- 显示模式 ---
    rom[20] = 8'hA4;  //  [Entire Display ON] 全局显示开启 (A4:跟随显存, A5:全亮)
    rom[21] = 8'hA6;  //  [Set Normal/Inverse] A6:正常显示, A7:反色显示
    // --- 电荷泵 (必须开启否则不亮) ---
    rom[22] = 8'h8D;  // [Charge Pump Setting]
    rom[23] = 8'h14;  // -> 14: 开启 (Enable)

    rom[24] = 8'hAF;  // 开启显示
  end

  always_ff @(posedge clk) begin : out
    odat <= rom[addr];
  end
endmodule

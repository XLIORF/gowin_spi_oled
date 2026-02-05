module key_filter #(
    parameter CLK_FREQ = 27_000_000
) (
    input  wire clk,
    input  wire rst_n,
    input  wire key_in,      // 物理按键输入 (假设按下为低电平)
    output reg  key_flag,    // 消抖后的脉冲 (按下一瞬间拉高一个周期)
    output reg  key_state    // 消抖后的稳态电平
);

    localparam CNT_MAX = CLK_FREQ / 50; // 20ms 消抖时间

    reg [31:0] cnt;
    reg        key_r0, key_r1; // 同步打拍

    // 1. 信号同步 (防止亚稳态)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            key_r0 <= 1'b1;
            key_r1 <= 1'b1;
        end else begin
            key_r0 <= key_in;
            key_r1 <= key_r0;
        end
    end

    // 2. 计数器消抖
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt       <= 0;
            key_state <= 1'b1;
            key_flag  <= 1'b0;
        end else begin
            key_flag <= 1'b0; // 默认拉低脉冲

            if (key_r1 != key_state) begin
                // 状态发生变化，开始计数
                if (cnt < CNT_MAX) begin
                    cnt <= cnt + 1;
                end else begin
                    // 计数达到阈值，确认为有效变化
                    key_state <= key_r1;
                    cnt <= 0;
                    // 如果是按下(下降沿)，产生标志位
                    if (key_r1 == 1'b0) begin
                        key_flag <= 1'b1;
                    end
                end
            end else begin
                // 状态稳定，清零计数器
                cnt <= 0;
            end
        end
    end

endmodule
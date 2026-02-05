`default_nettype wire

module oled_top_button_demo (
    input  wire clk,      // 27MHz
    input  wire rst_n,    // S1按键 (复位)
    input  wire key,      // S2按键 (切换缓冲区)
    
    // LED指示 (可选)
    output wire [1:0] led, 

    // OLED 接口
    output wire oled_cs_n,
    output wire oled_clk,
    output wire oled_mosi,
    output wire oled_dc,
    output wire oled_res
);

    // ==========================================
    // 内部信号
    // ==========================================
    // 驱动控制信号
    logic        drv_refresh_start;
    logic        drv_buf_sel;
    logic        drv_frame_done;
    logic        drv_init_done;

    // 写显存信号
    logic        wr_en;
    logic [10:0] wr_addr;
    logic [7:0]  wr_data;

    // 按键信号
    logic        key_pressed; // 消抖后的按键脉冲

    // LED 指示当前显示的缓冲区 (亮=Buf1, 灭=Buf0)
    assign led[0] = drv_buf_sel; 
    assign led[1] = ~drv_init_done; // 初始化完成则灯灭

    // ==========================================
    // 1. 按键消抖实例化
    // ==========================================
    key_filter #(
        .CLK_FREQ(27_000_000)
    ) u_key_filter (
        .clk      (clk),
        .rst_n    (rst_n),
        .key_in   (key),
        .key_flag (key_pressed), // 按下时产生一个高脉冲
        .key_state()
    );

    // ==========================================
    // 2. OLED 驱动实例化
    // ==========================================
    oled_driver u_driver (
        .clk              (clk),
        .rst_n            (rst_n),
        
        // 控制接口
        .i_refresh_start  (drv_refresh_start),
        .i_disp_buffer_sel(drv_buf_sel),
        .o_frame_done     (drv_frame_done),
        .o_init_done      (drv_init_done),
        
        // 写接口
        .i_wr_clk         (clk),
        .i_wr_en          (wr_en),
        .i_wr_addr        (wr_addr),
        .i_wr_data        (wr_data),
        
        // 物理接口
        .oled_cs_n        (oled_cs_n),
        .oled_d0          (oled_clk),
        .oled_d1          (oled_mosi),
        .oled_dc          (oled_dc),
        .oled_res         (oled_res)
    );

    // ==========================================
    // 3. 主逻辑状态机
    // ==========================================
    // 功能：
    // 1. 上电等待初始化完成
    // 2. 填充 Buffer 0 (竖条纹)
    // 3. 填充 Buffer 1 (棋盘格)
    // 4. 进入 IDLE，等待按键切换显示
    
    typedef enum logic [2:0] {
        S_INIT_WAIT = 0,
        S_FILL_BUF0 = 1,
        S_FILL_BUF1 = 2,
        S_FIRST_SHOW= 3,
        S_IDLE      = 4
    } state_t;

    state_t state;
    reg [10:0] addr_cnt;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state             <= S_INIT_WAIT;
            addr_cnt          <= 0;
            wr_en             <= 0;
            wr_addr           <= 0;
            wr_data           <= 0;
            drv_refresh_start <= 0;
            drv_buf_sel       <= 0; // 默认显示 Buffer 0
        end else begin
            // 脉冲自动复位
            wr_en             <= 0;
            drv_refresh_start <= 0;

            case (state)
                // ------------------------------------
                // 1. 等待 OLED 屏幕初始化完毕
                // ------------------------------------
                S_INIT_WAIT: begin
                    if (drv_init_done) begin
                        state    <= S_FILL_BUF0;
                        addr_cnt <= 0;
                    end
                end

                // ------------------------------------
                // 2. 填充 Buffer 0 (地址 0~1023)
                // 图案：竖条纹 (0x55 = 01010101)
                // ------------------------------------
                S_FILL_BUF0: begin
                    wr_en   <= 1;
                    wr_addr <= addr_cnt; // 0 ~ 1023
                    wr_data <= 8'h55;    // 竖线纹理
                    
                    addr_cnt <= addr_cnt + 1;

                    if (addr_cnt == 1023) begin
                        state    <= S_FILL_BUF1;
                        addr_cnt <= 0;
                    end
                end

                // ------------------------------------
                // 3. 填充 Buffer 1 (地址 1024~2047)
                // 图案：方块/棋盘格 (根据地址高位变化)
                // ------------------------------------
                S_FILL_BUF1: begin
                    wr_en   <= 1;
                    wr_addr <= 1024 + addr_cnt; // 偏移 1024
                    
                    // 生成一个简单的棋盘格纹理
                    // addr_cnt[4] 每16个字节翻转一次
                    wr_data <= (addr_cnt[4]) ? 8'hFF : 8'h00; 
                    
                    addr_cnt <= addr_cnt + 1;

                    if (addr_cnt == 1023) begin
                        state <= S_FIRST_SHOW;
                    end
                end

                // ------------------------------------
                // 4. 首次显示
                // ------------------------------------
                S_FIRST_SHOW: begin
                    // 填完数据后，手动触发一次刷新，显示 Buffer 0
                    drv_refresh_start <= 1;
                    drv_buf_sel       <= 0;
                    state             <= S_IDLE;
                end

                // ------------------------------------
                // 5. 空闲状态：检测按键
                // ------------------------------------
                S_IDLE: begin
                    if (key_pressed) begin
                        // 1. 切换缓冲区选择信号
                        drv_buf_sel <= ~drv_buf_sel;
                        // 2. 触发刷新脉冲
                        drv_refresh_start <= 1;
                    end
                end
            endcase
        end
    end

endmodule
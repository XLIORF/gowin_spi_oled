`default_nettype wire

module image_processor (
    input logic clk,
    input logic rst_n,

    // --- 控制接口 ---
    input  logic i_frame_submit,   // [脉冲] 顶层通知：画完了，提交显示
    output logic o_processor_busy, // [电平] 忙(正在清屏或刷新)，禁止写入

    // --- 字符写接口 (来自引擎) ---
    input logic        i_text_wr_en,
    input logic [10:0] i_text_wr_addr,  // 0-1023
    input logic [ 7:0] i_text_wr_data,

    // --- 连接 OLED Driver ---
    input  logic       i_driver_init_done,
    input  logic       i_driver_frame_done,
    input  logic [9:0] i_driver_pixel_addr,
    output logic [7:0] o_driver_pixel_data,
    output logic       o_driver_refresh      // 通知驱动刷新
);

  // ============================================================
  // 内部信号
  // ============================================================
  logic [ 9:0] bg_rom_addr;
  logic [ 7:0] bg_rom_data;
  logic [10:0] copy_cnt;

  // RAM 控制信号
  logic        ram_wr_en;
  logic [10:0] ram_wr_addr;
  logic [ 7:0] ram_wr_data;
  logic [10:0] ram_rd_addr;
  logic [ 7:0] ram_rd_data;  // Port B 读出的数据

  // 双缓冲指针
  reg          display_buf_sel;  // 当前显示
  wire         draw_buf_sel = ~display_buf_sel;  // 当前绘制

  // 状态机
  typedef enum logic [2:0] {
    S_WAIT_INIT,
    S_COPY_BG,     // 1. 复制背景 (清屏)
    S_ALLOW_TEXT,  // 2. 允许写字 (叠加)
    S_SWAP_REQ,    // 3. 提交请求
    S_REFRESHING   // 4. 正在刷新
  } state_t;
  state_t state;

  // ============================================================
  // 实例化 IP
  // ============================================================
  // 1. 背景 ROM (产生条纹，或者实例化 IP)
  // 这里为了演示方便，直接用逻辑生成条纹，你可以换回 IP

  Gowin_ROM_BG u_bg_rom (
      .dout(bg_rom_data),
      .clk(clk),
      .oce(1'b1),
      .ce(1'b1),
      .reset(~rst_n),
      .ad(bg_rom_addr)
  );
  // 背景ROM地址控制
  assign bg_rom_addr = copy_cnt[9:0];
  // 2. 显存 VRAM (SDPB 2048字节)
  Gowin_SDPB_VideoRAM u_vram (
      // Port A: 写端口
      .clka(clk),
      .cea(ram_wr_en),
      .ada(ram_wr_addr),
      .din(ram_wr_data),
      .reseta(~rst_n),
      // Port B: 读端口 (复用：刷新时给Driver用，画字时给RMW用)
      .clkb(clk),
      .ceb(1'b1),
      .oce(1'b1),
      .resetb(~rst_n),
      .adb(ram_rd_addr),
      .dout(ram_rd_data)
  );

  // 直接输出给 Driver
  assign o_driver_pixel_data = ram_rd_data;
  assign o_processor_busy    = (state != S_ALLOW_TEXT);
  assign o_driver_refresh    = (state == S_SWAP_REQ);

  // ============================================================
  // [核心逻辑] 读端口 (Port B) 地址复用 (MUX)
  // ============================================================
  always_comb begin
    if (state == S_REFRESHING || state == S_SWAP_REQ) begin
      // 刷新阶段：读地址由 Driver 控制 (读显示缓冲区)
      ram_rd_addr = {display_buf_sel, i_driver_pixel_addr};
    end else begin
      // 绘图阶段：读地址由 字符引擎 控制 (读绘制缓冲区)
      // 这样我们才能读出旧背景，做 OR 运算
      ram_rd_addr = {draw_buf_sel, i_text_wr_addr[9:0]};
    end
  end

  // ============================================================
  // [核心逻辑] 写数据流水线 (Read-Modify-Write)
  // ============================================================
  // 因为读 RAM 需要 1 个周期延迟，所以我们需要把写请求打一拍

  reg        d1_text_wr_en;
  reg [10:0] d1_text_wr_addr;
  reg [ 7:0] d1_text_wr_data;

  always_ff @(posedge clk) begin
    d1_text_wr_en   <= i_text_wr_en;
    d1_text_wr_addr <= i_text_wr_addr;
    d1_text_wr_data <= i_text_wr_data;
  end

  // 写逻辑仲裁
  always_comb begin
    if (state == S_COPY_BG) begin
      // 模式 1: 复制背景 (直接覆盖写)
      ram_wr_en   = 1'b1;
      ram_wr_addr = {draw_buf_sel, copy_cnt[9:0]};
      ram_wr_data = bg_rom_data;
    end else if (state == S_ALLOW_TEXT) begin
      // 模式 2: 字符叠加 (Read-Modify-Write)
      // 使用打拍后的使能信号
      ram_wr_en   = d1_text_wr_en;
      // 写入地址是打拍后的
      ram_wr_addr = {draw_buf_sel, d1_text_wr_addr[9:0]};
      // [关键!] 写入数据 = RAM读出的旧背景 | 新字符数据
      ram_wr_data = ram_rd_data | d1_text_wr_data;
    end else begin
      ram_wr_en   = 0;
      ram_wr_addr = 0;
      ram_wr_data = 0;
    end
  end

  // ============================================================
  // 主状态机
  // ============================================================
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state <= S_WAIT_INIT;
      display_buf_sel <= 0;
      copy_cnt <= 0;
    end else begin
      case (state)
        S_WAIT_INIT: begin
          if (i_driver_init_done) begin
            state <= S_COPY_BG;
            copy_cnt <= 0;
          end
        end

        // 1. 填背景 (覆盖写)
        S_COPY_BG: begin
          if (copy_cnt == 1024) begin
            state <= S_ALLOW_TEXT;
          end else begin
            copy_cnt <= copy_cnt + 1;
          end
        end

        // 2. 外部写字 (叠加写)
        S_ALLOW_TEXT: begin
          if (i_frame_submit) begin
            state <= S_SWAP_REQ;
          end
        end

        // 3. 提交刷新
        S_SWAP_REQ: begin
          display_buf_sel <= ~display_buf_sel;
          state           <= S_REFRESHING;
        end

        // 4. 等待刷新
        S_REFRESHING: begin
          if (i_driver_frame_done) begin
            copy_cnt <= 0;
            state    <= S_COPY_BG; // 画下一帧
          end
        end
        default: begin
          state <= S_WAIT_INIT;
        end
      endcase
    end
  end

endmodule

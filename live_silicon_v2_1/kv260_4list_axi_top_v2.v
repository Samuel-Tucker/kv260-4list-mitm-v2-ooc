`timescale 1ns / 1ps

// Pure Verilog-2001 AXI4-Lite Wrapper for Vivado IP Integrator (`kv260-4list-mitm-v2`)
// Wraps the 12-Lane GQ-SS + 4-Way Bitmap Skip engine (`kv260_4list_engine_v2`).
// Implements all 3 Fable 5.2 AXI4-Lite rules + full WSTRB gating:
//   1. Registered s_axi_rvalid strictly 1 cycle post-AR handshake.
//   2. Busy-gated config/load/ctrl writes (+ WR_BUSY_DROPS counter) and WSTRB==4'hF gating.
//   3. Strict araddr[11:8] == 4'h0 and awaddr[11:8] == 4'h0 decode (zero address mirroring).
//
// Register Map (0x8000_0000, 4 KiB):
//   0x000 RO: MAGIC_ID      = 32'h344C_4D32 ("4LM2")
//   0x004 RO: CAP_INFO      = {8'd12 (lanes), 8'd6 (clusters), 8'd14 (max_B), 8'd11 (ht_bits)}
//   0x008 RO: CYCLE_CNT     = free-running PL clock counter
//   0x00C RW: CTRL          = write (wstrb=4'hF, !busy): bit[1]=1 soft-reset lanes; bit[0]=1 start solve
//                             read : {29'd0, lanes_ready, done, busy}
//   0x010 RO: EXEC_CYCLES   = measured PL cycles of last full autonomous solve
//   0x014 RO: SOL_CNT_LO    = total_sol_count[31:0]
//   0x018 RO: SOL_CNT_HI    = total_sol_count[63:32]
//   0x01C RO: BEST_LEX_LO   = global_best_lex[31:0]
//   0x020 RO: BEST_LEX_HI   = global_best_lex[63:32]
//   0x024 RO: BEST_L1_LO    = global_best_l1[31:0]
//   0x028 RO: BEST_L1_HI    = global_best_l1[63:32]
//   0x02C RO: OVF_RESIDUES  = total_ovf_residues
//   0x030 RW: HI_MASK_LO    = hi_mask[31:0]
//   0x034 RW: HI_MASK_HI    = hi_mask[46:32] (bits [14:0])
//   0x038 RW: TARGET_HI_LO  = target_hi[31:0]
//   0x03C RW: TARGET_HI_HI  = target_hi[46:32] (bits [14:0])
//   0x040 RW: NR_MUL_LO     = nr_mul[31:0]
//   0x044 RW: NR_MUL_HI     = nr_mul[63:32]
//   0x048 RW: RESIDUE_CFG   = {1'b0, num_residues[14:0], 2'b0, b_mask[13:0]}
//   0x04C RW: RSTART_TLO    = {1'b0, r_start[14:0], 2'b0, target_lo[13:0]}
//   0x050 RW: N0_N1         = {2'd0, n1[13:0], 3'd0, n0[12:0]}
//   0x054 RW: N2_N3         = {2'd0, n3[13:0], 2'd0, n2[13:0]}
//   0x058 RW: LOAD_PTR      = {load_tbl[3:0], 14'd0, load_addr[13:0]}
//   0x05C RW: LOAD_LO       = latch low 32-bit word of load_wdata
//   0x060 RW: LOAD_TOP      = latch top 8-bit word load_wdata[71:64] (for 72b sp1/sp3; set 0 for 64b)
//   0x064 WO: LOAD_HI_GO    = commit {load_top[7:0], wdata[31:0], load_lo[31:0]} & auto-inc load_addr
//   0x068 WO: LOAD_1B_GO    = commit {71'd0, wdata[0]} & auto-inc load_addr (fast 1-write occ loader)
//   0x06C RO: WR_BUSY_DROPS = count of writes dropped while busy == 1
module kv260_4list_axi_top_v2 #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 12
) (
    input  wire                          s_axi_aclk,
    input  wire                          s_axi_aresetn,

    input  wire [C_S_AXI_ADDR_WIDTH-1:0] s_axi_awaddr,
    input  wire [2:0]                    s_axi_awprot,
    input  wire                          s_axi_awvalid,
    output reg                           s_axi_awready,

    input  wire [C_S_AXI_DATA_WIDTH-1:0] s_axi_wdata,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] s_axi_wstrb,
    input  wire                          s_axi_wvalid,
    output reg                           s_axi_wready,

    output reg  [1:0]                    s_axi_bresp,
    output reg                           s_axi_bvalid,
    input  wire                          s_axi_bready,

    input  wire [C_S_AXI_ADDR_WIDTH-1:0] s_axi_araddr,
    input  wire [2:0]                    s_axi_arprot,
    input  wire                          s_axi_arvalid,
    output reg                           s_axi_arready,

    output reg  [C_S_AXI_DATA_WIDTH-1:0] s_axi_rdata,
    output reg  [1:0]                    s_axi_rresp,
    output reg                           s_axi_rvalid,
    input  wire                          s_axi_rready
);

    localparam [31:0] MAGIC_ID = 32'h344C_4D32; // "4LM2"
    localparam [31:0] CAP_INFO = 32'h0C06_0E0B; // 12 lanes, 6 clusters, max B=14, HT_BITS=11

    reg [31:0] cycle_cnt;
    reg [46:0] hi_mask_reg;
    reg [13:0] b_mask_reg;
    reg [14:0] r_start_reg;
    reg [14:0] num_res_reg;
    reg [46:0] target_hi_reg;
    reg [13:0] target_lo_reg;
    reg [12:0] n0_reg;
    reg [13:0] n1_reg, n2_reg, n3_reg;
    reg [63:0] nr_mul_reg;

    reg [3:0]  load_tbl_cfg;
    reg [13:0] load_addr_ptr;
    reg [31:0] load_lo_buf;
    reg [7:0]  load_top_buf;

    reg        start_pulse;
    reg        srst_pulse;
    reg [3:0]  load_tbl_pulse;
    reg [13:0] load_addr_lat;
    reg [71:0] load_wdata_lat;
    reg [31:0] wr_busy_drops_reg;

    wire        eng_busy;
    wire        eng_done;
    wire        eng_lanes_ready;
    wire [63:0] eng_sol_cnt;
    wire [63:0] eng_best_lex;
    wire [63:0] eng_best_l1;
    wire [31:0] eng_ovf_res;
    wire [31:0] eng_exec_cyc;

    kv260_4list_engine_v2 #(.NUM_CLUSTERS(6)) u_eng (
        .clk                (s_axi_aclk),
        .rst_n              (s_axi_aresetn),
        .start_solve        (start_pulse),
        .soft_reset         (srst_pulse),
        .hi_mask            (hi_mask_reg),
        .b_mask             (b_mask_reg),
        .r_start            (r_start_reg),
        .num_residues       (num_res_reg),
        .target_hi          (target_hi_reg),
        .target_lo          (target_lo_reg),
        .n0                 (n0_reg),
        .n1                 (n1_reg),
        .n2                 (n2_reg),
        .n3                 (n3_reg),
        .nr_mul             (nr_mul_reg),
        .load_tbl           (load_tbl_pulse),
        .load_addr          (load_addr_lat),
        .load_wdata         (load_wdata_lat),
        .busy               (eng_busy),
        .done               (eng_done),
        .lanes_ready        (eng_lanes_ready),
        .total_sol_count    (eng_sol_cnt),
        .global_best_lex    (eng_best_lex),
        .global_best_l1     (eng_best_l1),
        .total_ovf_residues (eng_ovf_res),
        .exec_cycles        (eng_exec_cyc)
    );

    reg [C_S_AXI_ADDR_WIDTH-1:0] awaddr_lat;
    reg        aw_seen, w_seen;
    reg [31:0] wdata_lat;
    reg [3:0]  wstrb_lat;

    wire is_writable_addr = (awaddr_lat[11:8] == 4'h0) && (
        (awaddr_lat[7:2] == 6'h03) ||
        (awaddr_lat[7:2] >= 6'h0C && awaddr_lat[7:2] <= 6'h1A)
    );
    wire busy_guard = eng_busy || start_pulse || srst_pulse;

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            cycle_cnt         <= 32'd0;
            hi_mask_reg       <= 47'h3FFF_FFFF_FFFF;
            b_mask_reg        <= 14'h3FFF;
            r_start_reg       <= 15'd0;
            num_res_reg       <= 15'd16384;
            target_hi_reg     <= 47'd0;
            target_lo_reg     <= 14'd0;
            n0_reg            <= 13'd0;
            n1_reg            <= 14'd0;
            n2_reg            <= 14'd0;
            n3_reg            <= 14'd0;
            nr_mul_reg        <= 64'd1;
            load_tbl_cfg      <= 4'd0;
            load_addr_ptr     <= 14'd0;
            load_lo_buf       <= 32'd0;
            load_top_buf      <= 8'd0;
            start_pulse       <= 1'b0;
            srst_pulse        <= 1'b0;
            load_tbl_pulse    <= 4'd0;
            load_addr_lat     <= 14'd0;
            load_wdata_lat    <= 72'd0;
            wr_busy_drops_reg <= 32'd0;
            s_axi_awready     <= 1'b0;
            s_axi_wready      <= 1'b0;
            s_axi_bvalid      <= 1'b0;
            s_axi_bresp       <= 2'b00;
            aw_seen           <= 1'b0;
            w_seen            <= 1'b0;
            awaddr_lat        <= 12'd0;
            wdata_lat         <= 32'd0;
            wstrb_lat         <= 4'd0;
        end else begin
            cycle_cnt      <= cycle_cnt + 32'd1;
            start_pulse    <= 1'b0;
            srst_pulse     <= 1'b0;
            load_tbl_pulse <= 4'd0;

            if (!aw_seen && s_axi_awvalid && !s_axi_bvalid) begin
                s_axi_awready <= 1'b1;
                awaddr_lat    <= s_axi_awaddr;
                aw_seen       <= 1'b1;
            end else begin
                s_axi_awready <= 1'b0;
            end

            if (!w_seen && s_axi_wvalid && !s_axi_bvalid) begin
                s_axi_wready <= 1'b1;
                wdata_lat    <= s_axi_wdata;
                wstrb_lat    <= s_axi_wstrb;
                w_seen       <= 1'b1;
            end else begin
                s_axi_wready <= 1'b0;
            end

            if (aw_seen && w_seen && !s_axi_bvalid) begin
                if (is_writable_addr && (wstrb_lat == 4'hF)) begin
                    if (busy_guard) begin
                        wr_busy_drops_reg <= wr_busy_drops_reg + 32'd1;
                    end else begin
                        case (awaddr_lat[7:2])
                            6'h03: begin // 0x00C CTRL
                                if (wdata_lat[1])      srst_pulse  <= 1'b1;
                                else if (wdata_lat[0] && eng_lanes_ready) start_pulse <= 1'b1;
                            end
                            6'h0C: hi_mask_reg[31:0]  <= wdata_lat;
                            6'h0D: hi_mask_reg[46:32] <= wdata_lat[14:0];
                            6'h0E: target_hi_reg[31:0]  <= wdata_lat;
                            6'h0F: target_hi_reg[46:32] <= wdata_lat[14:0];
                            6'h10: nr_mul_reg[31:0]     <= wdata_lat;
                            6'h11: nr_mul_reg[63:32]    <= wdata_lat;
                            6'h12: begin // 0x048 RESIDUE_CFG
                                b_mask_reg  <= wdata_lat[13:0];
                                num_res_reg <= wdata_lat[30:16];
                            end
                            6'h13: begin // 0x04C RSTART_TLO
                                target_lo_reg <= wdata_lat[13:0];
                                r_start_reg   <= wdata_lat[30:16];
                            end
                            6'h14: begin // 0x050 N0_N1
                                n0_reg <= wdata_lat[12:0];
                                n1_reg <= wdata_lat[29:16];
                            end
                            6'h15: begin // 0x054 N2_N3
                                n2_reg <= wdata_lat[13:0];
                                n3_reg <= wdata_lat[29:16];
                            end
                            6'h16: begin // 0x058 LOAD_PTR
                                load_tbl_cfg  <= wdata_lat[31:28];
                                load_addr_ptr <= wdata_lat[13:0];
                            end
                            6'h17: load_lo_buf  <= wdata_lat;        // 0x05C LOAD_LO
                            6'h18: load_top_buf <= wdata_lat[7:0];   // 0x060 LOAD_TOP
                            6'h19: begin // 0x064 LOAD_HI_GO
                                load_tbl_pulse <= load_tbl_cfg;
                                load_addr_lat  <= load_addr_ptr;
                                load_wdata_lat <= {load_top_buf, wdata_lat, load_lo_buf};
                                load_addr_ptr  <= load_addr_ptr + 14'd1;
                            end
                            6'h1A: begin // 0x068 LOAD_1B_GO
                                load_tbl_pulse <= load_tbl_cfg;
                                load_addr_lat  <= load_addr_ptr;
                                load_wdata_lat <= {71'd0, wdata_lat[0]};
                                load_addr_ptr  <= load_addr_ptr + 14'd1;
                            end
                            default: ;
                        endcase
                    end
                end
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;
                aw_seen      <= 1'b0;
                w_seen       <= 1'b0;
            end else if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end
        end
    end

    // Strict AXI4-Lite Read Channel (RVALID registered 1 cycle post-AR handshake, zero mirroring)
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rresp   <= 2'b00;
            s_axi_rdata   <= 32'd0;
        end else begin
            if (!s_axi_arready && s_axi_arvalid && !s_axi_rvalid) begin
                s_axi_arready <= 1'b1;
            end else if (s_axi_arready && s_axi_arvalid) begin
                s_axi_arready <= 1'b0;
                s_axi_rvalid  <= 1'b1;
                s_axi_rresp   <= 2'b00;
                if (s_axi_araddr[11:8] == 4'h0) begin
                    case (s_axi_araddr[7:2])
                        6'h00: s_axi_rdata <= MAGIC_ID;
                        6'h01: s_axi_rdata <= CAP_INFO;
                        6'h02: s_axi_rdata <= cycle_cnt;
                        6'h03: s_axi_rdata <= {29'd0, eng_lanes_ready, eng_done, eng_busy};
                        6'h04: s_axi_rdata <= eng_exec_cyc;
                        6'h05: s_axi_rdata <= eng_sol_cnt[31:0];
                        6'h06: s_axi_rdata <= eng_sol_cnt[63:32];
                        6'h07: s_axi_rdata <= eng_best_lex[31:0];
                        6'h08: s_axi_rdata <= eng_best_lex[63:32];
                        6'h09: s_axi_rdata <= eng_best_l1[31:0];
                        6'h0A: s_axi_rdata <= eng_best_l1[63:32];
                        6'h0B: s_axi_rdata <= eng_ovf_res;
                        6'h16: s_axi_rdata <= {load_tbl_cfg, 14'd0, load_addr_ptr};
                        6'h17: s_axi_rdata <= load_lo_buf;
                        6'h18: s_axi_rdata <= {24'd0, load_top_buf};
                        6'h1B: s_axi_rdata <= wr_busy_drops_reg;
                        default: s_axi_rdata <= 32'h0000_0000;
                    endcase
                end else begin
                    s_axi_rdata <= 32'h0000_0000;
                end
            end else begin
                s_axi_arready <= 1'b0;
                if (s_axi_rvalid && s_axi_rready) begin
                    s_axi_rvalid <= 1'b0;
                end
            end
        end
    end

endmodule

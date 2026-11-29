// ============================================================================
// Moonshot 3 — KV260 4-List MITM v2: 12-Lane GQ-SS Compressed + 4-Way Bitmap-Skip
// Target: AMD Kria KV260 (xck26-sfvc784-2LV-c), 200+ MHz OOC Timing Closure
//
// Architectural upgrades over v1 (`kv260_4list_engine.sv`):
//   1. GQ-SS Carry-Quotient Table Compression (certified in `GQSSExactnessV2.lean`):
//      - `L0`/`L2` store `{l1[3:0], hi[45:0], lo[13:0]}` (64b, eliminates barrel shifter!)
//      - `B1`/`B3` fuse `{l1[3:0], idx[12:0], hi[46:0]}` into 64b URAM288 (0 BRAM36 for idx!)
//      - `sp1`/`sp3` pack 4 buckets `{len[4:0], start[12:0]}` per 72b URAM288 (4x smaller: 1 URAM each!)
//      -> Drops URAM288/cluster from 15 -> 9, enabling 6 clusters = 12 parallel lanes (54/64 URAM)!
//   2. 4-Way Parallel Occupancy-Bitmap Empty-Bucket Skip:
//      - Streams 4 consecutive `L0`/`L2` low-14 residues per cycle against 4 parallel
//        16384x1-bit TDP BRAM18 occupancy bitmaps -> skips 4 empty buckets/cycle (0.25 cyc/bucket)!
//      - On non-empty hits, reads `L0` and `sp1` in parallel, then streams `B1` back-to-back
//        into `kv260_4list_residue_lane_v2` (1 cyc/uncollided insert/probe!).
//   3. 100% bit-exact parity across `n = 28..31` (exact `key_lex = 460053058312883` at n=31)
//      and all brute-force small-n tests (`B <= 14`).
// ============================================================================
`timescale 1ns / 1ps

module kv260_tdp_mem_v2 #(
    parameter int ADDR_W = 12,
    parameter int DATA_W = 64,
    parameter     PRIM   = "ultra"
) (
    input  logic              clk,
    input  logic              wea,
    input  logic [ADDR_W-1:0] addra,
    input  logic [DATA_W-1:0] dina,
    output logic [DATA_W-1:0] douta,
    input  logic [ADDR_W-1:0] addrb,
    output logic [DATA_W-1:0] doutb
);
    xpm_memory_tdpram #(
        .ADDR_WIDTH_A            (ADDR_W),
        .ADDR_WIDTH_B            (ADDR_W),
        .AUTO_SLEEP_TIME         (0),
        .BYTE_WRITE_WIDTH_A      (DATA_W),
        .BYTE_WRITE_WIDTH_B      (DATA_W),
        .CASCADE_HEIGHT          (0),
        .CLOCKING_MODE           ("common_clock"),
        .ECC_MODE                ("no_ecc"),
        .MEMORY_INIT_FILE        ("none"),
        .MEMORY_INIT_PARAM       ("0"),
        .MEMORY_OPTIMIZATION     ("true"),
        .MEMORY_PRIMITIVE        (PRIM),
        .MEMORY_SIZE             ((1 << ADDR_W) * DATA_W),
        .MESSAGE_CONTROL         (0),
        .READ_DATA_WIDTH_A       (DATA_W),
        .READ_DATA_WIDTH_B       (DATA_W),
        .READ_LATENCY_A          (1),
        .READ_LATENCY_B          (1),
        .READ_RESET_VALUE_A      ("0"),
        .READ_RESET_VALUE_B      ("0"),
        .RST_MODE_A              ("SYNC"),
        .RST_MODE_B              ("SYNC"),
        .SIM_ASSERT_CHK          (0),
        .USE_EMBEDDED_CONSTRAINT (0),
        .USE_MEM_INIT            (0),
        .WAKEUP_TIME             ("disable_sleep"),
        .WRITE_DATA_WIDTH_A      (DATA_W),
        .WRITE_DATA_WIDTH_B      (DATA_W),
        .WRITE_MODE_A            ("no_change"),
        .WRITE_MODE_B            ("no_change")
    ) u_xpm (
        .clka           (clk),
        .clkb           (clk),
        .ena            (1'b1),
        .enb            (1'b1),
        .wea            (wea),
        .web            (1'b0),
        .addra          (addra),
        .addrb          (addrb),
        .dina           (dina),
        .dinb           ({DATA_W{1'b0}}),
        .douta          (douta),
        .doutb          (doutb),
        .rsta           (1'b0),
        .rstb           (1'b0),
        .regcea         (1'b1),
        .regceb         (1'b1),
        .sleep          (1'b0),
        .injectsbiterra (1'b0),
        .injectdbiterra (1'b0),
        .injectsbiterrb (1'b0),
        .injectdbiterrb (1'b0),
        .sbiterra       (),
        .dbiterra       (),
        .sbiterrb       (),
        .dbiterrb       ()
    );
endmodule


// Dual-port cluster serving 2 parallel lanes (Port A = even lane, Port B = odd lane)
// Resources per cluster: 9x URAM288 + 9.5x BRAM36 (plus 11x BRAM36 for 2x HT = 20.5 BRAM36)
module kv260_4list_dp_cluster_v2 (
    input  logic        clk,

    // Broadcast loader write port (active only when !run_active)
    // load_tbl:
    //   1=L0 (64b), 2=L2 (64b), 3=B1_fused (64b), 4=B3_fused (64b),
    //   5=sp1 (72b), 6=sp3 (72b), 7=L0_q (56b), 8=L2_q (56b),
    //   9=occ1 (1b @ 14b addr), 10=occ3 (1b @ 14b addr)
    input  logic [3:0]  load_tbl,
    input  logic [13:0] load_addr,
    input  logic [71:0] load_wdata,

    // Port A (even lane)
    input  logic [11:0] a_l0_addr,     output logic [63:0] a_l0_rd,
    input  logic [12:0] a_l2_addr,     output logic [63:0] a_l2_rd,
    input  logic [12:0] a_b1_addr,     output logic [63:0] a_b1_rd,
    input  logic [12:0] a_b3_addr,     output logic [63:0] a_b3_rd,
    input  logic [11:0] a_sp1_addr,    output logic [71:0] a_sp1_rd,
    input  logic [11:0] a_sp3_addr,    output logic [71:0] a_sp3_rd,
    input  logic [9:0]  a_l0q_addr,    output logic [55:0] a_l0q_rd,
    input  logic [10:0] a_l2q_addr,    output logic [55:0] a_l2q_rd,
    input  logic [13:0] a_occ1_addr [0:3], output logic [3:0] a_occ1_rd,
    input  logic [13:0] a_occ3_addr [0:3], output logic [3:0] a_occ3_rd,

    // Port B (odd lane)
    input  logic [11:0] b_l0_addr,     output logic [63:0] b_l0_rd,
    input  logic [12:0] b_l2_addr,     output logic [63:0] b_l2_rd,
    input  logic [12:0] b_b1_addr,     output logic [63:0] b_b1_rd,
    input  logic [12:0] b_b3_addr,     output logic [63:0] b_b3_rd,
    input  logic [11:0] b_sp1_addr,    output logic [71:0] b_sp1_rd,
    input  logic [11:0] b_sp3_addr,    output logic [71:0] b_sp3_rd,
    input  logic [9:0]  b_l0q_addr,    output logic [55:0] b_l0q_rd,
    input  logic [10:0] b_l2q_addr,    output logic [55:0] b_l2q_rd,
    input  logic [13:0] b_occ1_addr [0:3], output logic [3:0] b_occ1_rd,
    input  logic [13:0] b_occ3_addr [0:3], output logic [3:0] b_occ3_rd
);
    // 1. L0: 4096 x 64b = 1x URAM288
    kv260_tdp_mem_v2 #(.ADDR_W(12), .DATA_W(64), .PRIM("ultra")) u_l0 (
        .clk(clk), .wea(load_tbl == 4'd1),
        .addra((load_tbl == 4'd1) ? load_addr[11:0] : a_l0_addr), .dina(load_wdata[63:0]), .douta(a_l0_rd),
        .addrb(b_l0_addr), .doutb(b_l0_rd)
    );
    // 2. L2: 8192 x 64b = 2x URAM288
    kv260_tdp_mem_v2 #(.ADDR_W(13), .DATA_W(64), .PRIM("ultra")) u_l2 (
        .clk(clk), .wea(load_tbl == 4'd2),
        .addra((load_tbl == 4'd2) ? load_addr[12:0] : a_l2_addr), .dina(load_wdata[63:0]), .douta(a_l2_rd),
        .addrb(b_l2_addr), .doutb(b_l2_rd)
    );
    // 3. B1_fused: 8192 x 64b = 2x URAM288 ({l1[3:0], idx[12:0], b1_hi[46:0]})
    kv260_tdp_mem_v2 #(.ADDR_W(13), .DATA_W(64), .PRIM("ultra")) u_b1 (
        .clk(clk), .wea(load_tbl == 4'd3),
        .addra((load_tbl == 4'd3) ? load_addr[12:0] : a_b1_addr), .dina(load_wdata[63:0]), .douta(a_b1_rd),
        .addrb(b_b1_addr), .doutb(b_b1_rd)
    );
    // 4. B3_fused: 8192 x 64b = 2x URAM288 ({l1[3:0], idx[12:0], b3_hi[46:0]})
    kv260_tdp_mem_v2 #(.ADDR_W(13), .DATA_W(64), .PRIM("ultra")) u_b3 (
        .clk(clk), .wea(load_tbl == 4'd4),
        .addra((load_tbl == 4'd4) ? load_addr[12:0] : a_b3_addr), .dina(load_wdata[63:0]), .douta(a_b3_rd),
        .addrb(b_b3_addr), .doutb(b_b3_rd)
    );
    // 5. sp1 compressed: 4096 x 72b = 1x URAM288 (4 buckets/word x {len[4:0], start[12:0]})
    kv260_tdp_mem_v2 #(.ADDR_W(12), .DATA_W(72), .PRIM("ultra")) u_sp1 (
        .clk(clk), .wea(load_tbl == 4'd5),
        .addra((load_tbl == 4'd5) ? load_addr[11:0] : a_sp1_addr), .dina(load_wdata), .douta(a_sp1_rd),
        .addrb(b_sp1_addr), .doutb(b_sp1_rd)
    );
    // 6. sp3 compressed: 4096 x 72b = 1x URAM288 (4 buckets/word x {len[4:0], start[12:0]})
    kv260_tdp_mem_v2 #(.ADDR_W(12), .DATA_W(72), .PRIM("ultra")) u_sp3 (
        .clk(clk), .wea(load_tbl == 4'd6),
        .addra((load_tbl == 4'd6) ? load_addr[11:0] : a_sp3_addr), .dina(load_wdata), .douta(a_sp3_rd),
        .addrb(b_sp3_addr), .doutb(b_sp3_rd)
    );
    // 7. L0_q: 1024 x 56b = 1.5 BRAM36 (4x 14-bit low residues per word)
    kv260_tdp_mem_v2 #(.ADDR_W(10), .DATA_W(56), .PRIM("block")) u_l0q (
        .clk(clk), .wea(load_tbl == 4'd7),
        .addra((load_tbl == 4'd7) ? load_addr[9:0] : a_l0q_addr), .dina(load_wdata[55:0]), .douta(a_l0q_rd),
        .addrb(b_l0q_addr), .doutb(b_l0q_rd)
    );
    // 8. L2_q: 2048 x 56b = 3.5 BRAM36 (4x 14-bit low residues per word)
    kv260_tdp_mem_v2 #(.ADDR_W(11), .DATA_W(56), .PRIM("block")) u_l2q (
        .clk(clk), .wea(load_tbl == 4'd8),
        .addra((load_tbl == 4'd8) ? load_addr[10:0] : a_l2q_addr), .dina(load_wdata[55:0]), .douta(a_l2q_rd),
        .addrb(b_l2q_addr), .doutb(b_l2q_rd)
    );
    // 9-10. 4-Way Parallel Occupancy Bitmaps: 4x 16384x1b TDP RAMB18E2 (= 2 BRAM36 each!)
    genvar k;
    generate
        for (k = 0; k < 4; k = k + 1) begin : gen_occ
            kv260_tdp_mem_v2 #(.ADDR_W(14), .DATA_W(1), .PRIM("block")) u_occ1 (
                .clk(clk), .wea(load_tbl == 4'd9),
                .addra((load_tbl == 4'd9) ? load_addr : a_occ1_addr[k]),
                .dina(load_wdata[0]), .douta(a_occ1_rd[k]),
                .addrb(b_occ1_addr[k]), .doutb(b_occ1_rd[k])
            );
            kv260_tdp_mem_v2 #(.ADDR_W(14), .DATA_W(1), .PRIM("block")) u_occ3 (
                .clk(clk), .wea(load_tbl == 4'd10),
                .addra((load_tbl == 4'd10) ? load_addr : a_occ3_addr[k]),
                .dina(load_wdata[0]), .douta(a_occ3_rd[k]),
                .addrb(b_occ3_addr[k]), .doutb(b_occ3_rd[k])
            );
        end
    endgenerate
endmodule


module kv260_4list_lane_driver_v2 #(
    parameter int LANE_ID   = 0,
    parameter int NUM_LANES = 12
) (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        start,
    input  logic [46:0] hi_mask,      // (1 << (mod_bits - b_bits)) - 1
    input  logic [13:0] b_mask,       // (1 << b_bits) - 1  (b_bits <= 14)
    input  logic [14:0] r_start,      // starting residue (0 for full solve)
    input  logic [14:0] num_residues, // exclusive ending residue (1 << b_bits for full solve)
    input  logic [46:0] target_hi,    // target_t >> b_bits
    input  logic [13:0] target_lo,    // target_t & b_mask
    input  logic [12:0] n0,
    input  logic [13:0] n1,
    input  logic [13:0] n2,
    input  logic [13:0] n3,

    // Cluster memory ports
    output logic [11:0] l0_addr,     input  logic [63:0] l0_rd,
    output logic [12:0] l2_addr,     input  logic [63:0] l2_rd,
    output logic [12:0] b1_addr,     input  logic [63:0] b1_rd,
    output logic [12:0] b3_addr,     input  logic [63:0] b3_rd,
    output logic [11:0] sp1_addr,    input  logic [71:0] sp1_rd,
    output logic [11:0] sp3_addr,    input  logic [71:0] sp3_rd,
    output logic [9:0]  l0q_addr,    input  logic [55:0] l0q_rd,
    output logic [10:0] l2q_addr,    input  logic [55:0] l2q_rd,
    output logic [13:0] occ1_addr [0:3], input logic [3:0] occ1_rd,
    output logic [13:0] occ3_addr [0:3], input logic [3:0] occ3_rd,

    // Interface to kv260_4list_residue_lane_v2
    output logic        clear_ht,
    input  logic        lane_drained,
    input  logic        lane_in_ready,
    output logic        in_valid,
    output logic        in_is_probe,
    output logic [46:0] in_key,
    output logic [26:0] in_idx,
    output logic [5:0]  in_l1,
    input  logic        lane_overflow,

    output logic        done,
    output logic [31:0] ovf_residues
);
    typedef enum logic [3:0] {
        S_IDLE      = 4'd0,
        S_CLEAR     = 4'd1,
        S_SCAN      = 4'd2,
        S_POP_RD    = 4'd3,
        S_POP_USE   = 4'd4,
        S_BURST_RD  = 4'd5,
        S_BURST_TX  = 4'd6,
        S_P1_DRAIN  = 4'd7,
        S_P2_DRAIN  = 4'd8
    } st_t;

    st_t         st;
    logic        phase;       // 0 = Phase 1 (L0/B1 insert), 1 = Phase 2 (L2/B3 probe)
    logic [14:0] cur_r;
    logic [13:0] cur_rr;
    logic        t_borrow;    // 1 iff target_lo < cur_rr

    // 4-way pipelined empty-bucket scanner state
    logic [11:0] q_ptr;       // next quad index to issue
    logic [11:0] q_max;       // (n0 + 3) >> 2 or (n2 + 3) >> 2
    logic        v1, v2;
    logic [11:0] q1, q2;
    logic [13:0] need2 [0:3];
    logic [3:0]  valid2;

    // Pending non-empty hits in current quad
    logic [3:0]  pend_mask;
    logic [13:0] pend_base;   // q2 * 4
    logic [13:0] pend_need [0:3];
    logic [11:0] resume_q;    // q2 + 1

    // Active hit element & bucket burst state
    logic [13:0] cur_elem_idx;
    logic [1:0]  cur_sp_lane;
    logic [46:0] elem_hi;
    logic [13:0] elem_lo;
    logic [3:0]  elem_l1;
    logic [46:0] eff_base_hi;  // precomputed in S_BURST_RD (0 extra cycles; breaks URAM->add->sub path)
    logic [26:0] elem_idx_mul; // cur_elem_idx * n1 (or n3), precomputed once per hit!
    logic [12:0] b_ptr;
    logic [4:0]  b_rem;       // remaining items to stream from B1/B3

    // Combinational quad address (aligns 1-cycle BRAM read `l0q_rd`/`l2q_rd` directly with `q1`/`v1`!)
    assign l0q_addr = q_ptr[9:0];
    assign l2q_addr = q_ptr[10:0];

    // Combinational 4-way need calculation from Stage 1 quad read
    logic [13:0] cur_target_res;
    assign cur_target_res = phase ? cur_rr : cur_r[13:0];

    wire [55:0] cur_q_rd = phase ? l2q_rd : l0q_rd;
    wire [13:0] q_lo [0:3];
    assign q_lo[0] = cur_q_rd[13:0];
    assign q_lo[1] = cur_q_rd[27:14];
    assign q_lo[2] = cur_q_rd[41:28];
    assign q_lo[3] = cur_q_rd[55:42];

    // Drive occupancy bitmap addresses combinationally from Stage 1 output
    always_comb begin
        for (int k = 0; k < 4; k = k + 1) begin
            occ1_addr[k] = (cur_r[13:0] - q_lo[k]) & b_mask;
            occ3_addr[k] = (cur_rr      - q_lo[k]) & b_mask;
        end
    end

    // Priority encoder (ctz) for 4-bit pend_mask
    function automatic logic [1:0] ctz4(input logic [3:0] m);
        if (m[0])      return 2'd0;
        else if (m[1]) return 2'd1;
        else if (m[2]) return 2'd2;
        else           return 2'd3;
    endfunction

    wire [13:0] cur_n_lim = phase ? n2 : {1'b0, n0};
    wire [3:0]  raw_occ   = phase ? occ3_rd : occ1_rd;
    wire [3:0]  hit_vec   = raw_occ & valid2;

    // Unpack 18-bit span entry from 72-bit sp1/sp3 word
    wire [71:0] cur_sp_rd = phase ? sp3_rd : sp1_rd;
    wire [17:0] sp_entry  = (cur_sp_lane == 2'd0) ? cur_sp_rd[17:0]  :
                            (cur_sp_lane == 2'd1) ? cur_sp_rd[35:18] :
                            (cur_sp_lane == 2'd2) ? cur_sp_rd[53:36] :
                                                    cur_sp_rd[71:54];

    // Exact carry-quotient arithmetic (certified in GQSSExactnessV2.lean!)
    wire [63:0] cur_b_rd  = phase ? b3_rd : b1_rd;
    wire [46:0] b_hi      = cur_b_rd[46:0];
    wire [12:0] b_idx     = cur_b_rd[59:47];
    wire [3:0]  b_l1      = cur_b_rd[63:60];
    wire        ab_carry  = (elem_lo > cur_target_res);
    wire [46:0] key_raw   = phase ? (eff_base_hi - b_hi) : (eff_base_hi + b_hi);
    wire [46:0] tx_key    = key_raw & hi_mask;
    wire [26:0] tx_idx    = elem_idx_mul + {14'd0, b_idx};
    wire [5:0]  tx_l1     = {2'd0, elem_l1} + {2'd0, b_l1};

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st           <= S_IDLE;
            phase        <= 1'b0;
            done         <= 1'b0;
            ovf_residues <= 32'd0;
            cur_r        <= 15'd0;
            cur_rr       <= 14'd0;
            t_borrow     <= 1'b0;
            q_ptr        <= 12'd0;
            q_max        <= 12'd0;
            v1           <= 1'b0;
            v2           <= 1'b0;
            q1           <= 12'd0;
            q2           <= 12'd0;
            valid2       <= 4'd0;
            pend_mask    <= 4'd0;
            pend_base    <= 14'd0;
            resume_q     <= 12'd0;
            cur_elem_idx <= 14'd0;
            cur_sp_lane  <= 2'd0;
            elem_hi      <= 47'd0;
            elem_lo      <= 14'd0;
            elem_l1      <= 4'd0;
            eff_base_hi  <= 47'd0;
            elem_idx_mul <= 27'd0;
            b_ptr        <= 13'd0;
            b_rem        <= 5'd0;
            l0_addr      <= 12'd0;
            l2_addr      <= 13'd0;
            b1_addr      <= 13'd0;
            b3_addr      <= 13'd0;
            sp1_addr     <= 12'd0;
            sp3_addr     <= 12'd0;
            clear_ht     <= 1'b0;
            in_valid     <= 1'b0;
            in_is_probe  <= 1'b0;
            in_key       <= 47'd0;
            in_idx       <= 27'd0;
            in_l1        <= 6'd0;
            for (int k = 0; k < 4; k = k + 1) begin
                need2[k]     <= 14'd0;
                pend_need[k] <= 14'd0;
            end
        end else begin
            clear_ht <= 1'b0;
            in_valid <= 1'b0;

            case (st)
                S_IDLE: begin
                    if (start) begin
                        done         <= 1'b0;
                        ovf_residues <= 32'd0;
                        cur_r        <= r_start + 15'(LANE_ID);
                        if ((r_start + 15'(LANE_ID)) < num_residues) begin
                            st <= S_CLEAR;
                        end else begin
                            done <= 1'b1;
                        end
                    end
                end

                S_CLEAR: begin
                    if (lane_drained) begin
                        clear_ht <= 1'b1;
                        phase    <= 1'b0;
                        q_ptr    <= 12'd0;
                        q_max    <= ({1'b0, n0} + 14'd3) >> 2;
                        v1       <= 1'b0;
                        v2       <= 1'b0;
                        st       <= S_SCAN;
                    end
                end

                // ------------------------------------------------------------
                // 4-Way Streaming Occupancy-Bitmap Scanner (1 quad = 4 buckets/cycle!)
                // ------------------------------------------------------------
                S_SCAN: begin
                    if (v2 && (hit_vec != 4'b0000)) begin
                        // Found >= 1 non-empty bucket in quad q2! Pop first hit immediately!
                        logic [1:0] k0;
                        logic [13:0] eidx0;
                        logic [13:0] nd0;
                        k0    = ctz4(hit_vec);
                        eidx0 = {q2, 2'b00} + {12'd0, k0};
                        nd0   = need2[k0];

                        pend_mask    <= hit_vec & ~(4'b0001 << k0);
                        pend_base    <= {q2, 2'b00};
                        resume_q     <= q2 + 12'd1;
                        for (int k = 0; k < 4; k = k + 1) pend_need[k] <= need2[k];

                        // Parallel read of L0/L2 AND compressed sp1/sp3 in the SAME cycle!
                        cur_elem_idx <= eidx0;
                        cur_sp_lane  <= nd0[1:0];
                        if (!phase) begin
                            l0_addr  <= eidx0[11:0];
                            sp1_addr <= nd0[13:2];
                        end else begin
                            l2_addr  <= eidx0[12:0];
                            sp3_addr <= nd0[13:2];
                        end
                        v1 <= 1'b0;
                        v2 <= 1'b0;
                        st <= S_POP_RD;
                    end else if ((q_ptr >= q_max) && !v1 && !v2) begin
                        // Entire list scanned!
                        st <= phase ? S_P2_DRAIN : S_P1_DRAIN;
                    end else begin
                        // Pipeline advance (0 stalls on empty quads -> 4 buckets/cycle!)
                        // Stage 0 -> Stage 1 (l0q_addr/l2q_addr driven combinationally by q_ptr!)
                        if (q_ptr < q_max) begin
                            q1    <= q_ptr;
                            v1    <= 1'b1;
                            q_ptr <= q_ptr + 12'd1;
                        end else begin
                            v1 <= 1'b0;
                        end

                        // Stage 1 -> Stage 2 (occ1/occ3 read launched combinationally on q1's data!)
                        v2 <= v1;
                        q2 <= q1;
                        if (v1) begin
                            logic [13:0] bbase;
                            bbase = {q1, 2'b00};
                            for (int k = 0; k < 4; k = k + 1) begin
                                need2[k]  <= (cur_target_res - q_lo[k]) & b_mask;
                                valid2[k] <= ((bbase + 14'(k)) < cur_n_lim);
                            end
                        end
                    end
                end

                // Wait 1 cycle for synchronous L0/L2 + sp1/sp3 URAM read
                S_POP_RD: begin
                    // Precompute elem_idx * n1 (or n3) off the critical path while waiting!
                    elem_idx_mul <= ({13'd0, cur_elem_idx} * {13'd0, (phase ? n3 : n1)});
                    st           <= S_POP_USE;
                end

                // Latch L0/L2 entry + launch first B1/B3 URAM read
                S_POP_USE: begin
                    logic [63:0] lv;
                    logic [12:0] sp_start;
                    logic [4:0]  sp_len;
                    lv       = phase ? l2_rd : l0_rd;
                    elem_lo  <= lv[13:0];
                    elem_hi  <= {1'b0, lv[59:14]};
                    elem_l1  <= lv[63:60];
                    sp_start = sp_entry[12:0];
                    sp_len   = sp_entry[17:13];

                    if (sp_len != 5'd0) begin
                        b_ptr <= sp_start;
                        b_rem <= sp_len;
                        if (!phase) b1_addr <= sp_start;
                        else        b3_addr <= sp_start;
                        st <= S_BURST_RD;
                    end else begin
                        // Defensive fallback (should not happen if occ bitmap matches sp)
                        q_ptr <= resume_q;
                        st    <= S_SCAN;
                    end
                end

                // Wait 1 cycle for B1/B3 URAM read while precomputing eff_base_hi off the URAM path!
                S_BURST_RD: begin
                    eff_base_hi <= phase ? (target_hi - elem_hi - {46'd0, ab_carry} - {46'd0, t_borrow})
                                         : (elem_hi + {46'd0, ab_carry});
                    st <= S_BURST_TX;
                end

                // Back-to-back burst stream of B1/B3 entries into pipelined hash lane!
                S_BURST_TX: begin
                    if (lane_in_ready) begin
                        in_valid    <= 1'b1;
                        in_is_probe <= phase;
                        in_key      <= tx_key;
                        in_idx      <= tx_idx;
                        in_l1       <= tx_l1;

                        if (b_rem > 5'd1) begin
                            b_rem <= b_rem - 5'd1;
                            b_ptr <= b_ptr + 13'd1;
                            if (!phase) b1_addr <= b_ptr + 13'd1;
                            else        b3_addr <= b_ptr + 13'd1;
                            st <= S_BURST_RD;
                        end else if (pend_mask != 4'b0000) begin
                            // Pop next non-empty hit from the SAME quad immediately!
                            logic [1:0]  kn;
                            logic [13:0] eidxn;
                            logic [13:0] ndn;
                            kn    = ctz4(pend_mask);
                            eidxn = pend_base + {12'd0, kn};
                            ndn   = pend_need[kn];
                            pend_mask    <= pend_mask & ~(4'b0001 << kn);
                            cur_elem_idx <= eidxn;
                            cur_sp_lane  <= ndn[1:0];
                            if (!phase) begin
                                l0_addr  <= eidxn[11:0];
                                sp1_addr <= ndn[13:2];
                            end else begin
                                l2_addr  <= eidxn[12:0];
                                sp3_addr <= ndn[13:2];
                            end
                            st <= S_POP_RD;
                        end else begin
                            // Resume 4-way quad scan at resume_q!
                            q_ptr <= resume_q;
                            v1    <= 1'b0;
                            v2    <= 1'b0;
                            st    <= S_SCAN;
                        end
                    end
                end

                // Wait for all Phase 1 inserts to drain before starting Phase 2 probes!
                S_P1_DRAIN: begin
                    if (lane_drained) begin
                        if (lane_overflow) begin
                            ovf_residues <= ovf_residues + 32'd1;
                            if ({1'b0, cur_r} + 16'(NUM_LANES) < {1'b0, num_residues}) begin
                                cur_r <= cur_r + 15'(NUM_LANES);
                                st    <= S_CLEAR;
                            end else begin
                                done <= 1'b1;
                                st   <= S_IDLE;
                            end
                        end else begin
                            logic [13:0] rr_v;
                            rr_v     = (target_lo - cur_r[13:0]) & b_mask;
                            cur_rr   <= rr_v;
                            t_borrow <= (target_lo < rr_v);
                            phase    <= 1'b1;
                            q_ptr    <= 12'd0;
                            q_max    <= (n2 + 14'd3) >> 2;
                            v1       <= 1'b0;
                            v2       <= 1'b0;
                            st       <= S_SCAN;
                        end
                    end
                end

                // Wait for all Phase 2 probes + hit multipliers to drain before next residue!
                S_P2_DRAIN: begin
                    if (lane_drained) begin
                        if ({1'b0, cur_r} + 16'(NUM_LANES) < {1'b0, num_residues}) begin
                            cur_r <= cur_r + 15'(NUM_LANES);
                            st    <= S_CLEAR;
                        end else begin
                            done <= 1'b1;
                            st   <= S_IDLE;
                        end
                    end
                end
            endcase
        end
    end
endmodule


module kv260_4list_engine_v2 #(
    parameter int NUM_CLUSTERS = 6 // 6 dual-port clusters = 12 parallel conflict-free lanes!
) (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        start_solve,
    input  logic        soft_reset,
    input  logic [46:0] hi_mask,
    input  logic [13:0] b_mask,
    input  logic [14:0] r_start,
    input  logic [14:0] num_residues,
    input  logic [46:0] target_hi,
    input  logic [13:0] target_lo,
    input  logic [12:0] n0,
    input  logic [13:0] n1,
    input  logic [13:0] n2,
    input  logic [13:0] n3,
    input  logic [63:0] nr_mul,

    // Broadcast table loader (active when !busy)
    input  logic [3:0]  load_tbl,
    input  logic [13:0] load_addr,
    input  logic [71:0] load_wdata,

    // Status & exact global results
    output logic        busy,
    output logic        done,
    output logic        lanes_ready,
    output logic [63:0] total_sol_count,
    output logic [63:0] global_best_lex,
    output logic [63:0] global_best_l1,
    output logic [31:0] total_ovf_residues,
    output logic [31:0] exec_cycles
);
    localparam int NUM_LANES = NUM_CLUSTERS * 2;

    logic [2:0] srst_cnt;
    wire lane_rst_n = rst_n && (srst_cnt == 3'd0);

    logic [NUM_LANES-1:0] l_drained;
    logic [NUM_LANES-1:0] l_in_ready;
    logic [NUM_LANES-1:0] l_ovf;
    logic [NUM_LANES-1:0] l_done;
    logic [63:0]          l_sol_cnt [0:NUM_LANES-1];
    logic [63:0]          l_best_lex[0:NUM_LANES-1];
    logic [63:0]          l_best_l1 [0:NUM_LANES-1];
    logic [31:0]          l_ovf_cnt [0:NUM_LANES-1];

    assign lanes_ready = (&l_drained) && (srst_cnt == 3'd0);

    logic        run_active;
    logic [31:0] run_cycles;
    logic        start_drv_pulse;

    genvar ci;
    generate
        for (ci = 0; ci < NUM_CLUSTERS; ci = ci + 1) begin : gen_cluster
            localparam int LA = 2 * ci;
            localparam int LB = 2 * ci + 1;

            logic [11:0] a_l0_a, b_l0_a;   logic [63:0] a_l0_d, b_l0_d;
            logic [12:0] a_l2_a, b_l2_a;   logic [63:0] a_l2_d, b_l2_d;
            logic [12:0] a_b1_a, b_b1_a;   logic [63:0] a_b1_d, b_b1_d;
            logic [12:0] a_b3_a, b_b3_a;   logic [63:0] a_b3_d, b_b3_d;
            logic [11:0] a_sp1_a, b_sp1_a; logic [71:0] a_sp1_d, b_sp1_d;
            logic [11:0] a_sp3_a, b_sp3_a; logic [71:0] a_sp3_d, b_sp3_d;
            logic [9:0]  a_l0q_a, b_l0q_a; logic [55:0] a_l0q_d, b_l0q_d;
            logic [10:0] a_l2q_a, b_l2q_a; logic [55:0] a_l2q_d, b_l2q_d;
            logic [13:0] a_occ1_a [0:3], b_occ1_a [0:3]; logic [3:0] a_occ1_d, b_occ1_d;
            logic [13:0] a_occ3_a [0:3], b_occ3_a [0:3]; logic [3:0] a_occ3_d, b_occ3_d;

            // Per-cluster local loader pipeline register (breaks chip-wide 48-load URAM broadcast!)
            (* dont_touch = "true" *) logic [3:0]  c_load_tbl;
            (* dont_touch = "true" *) logic [13:0] c_load_addr;
            (* dont_touch = "true" *) logic [71:0] c_load_wdata;
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    c_load_tbl   <= 4'd0;
                    c_load_addr  <= 14'd0;
                    c_load_wdata <= 72'd0;
                end else begin
                    c_load_tbl   <= run_active ? 4'd0 : load_tbl;
                    c_load_addr  <= load_addr;
                    c_load_wdata <= load_wdata;
                end
            end

            kv260_4list_dp_cluster_v2 u_mem (
                .clk        (clk),
                .load_tbl   (c_load_tbl),
                .load_addr  (c_load_addr),
                .load_wdata (c_load_wdata),
                .a_l0_addr  (a_l0_a),  .a_l0_rd  (a_l0_d),
                .a_l2_addr  (a_l2_a),  .a_l2_rd  (a_l2_d),
                .a_b1_addr  (a_b1_a),  .a_b1_rd  (a_b1_d),
                .a_b3_addr  (a_b3_a),  .a_b3_rd  (a_b3_d),
                .a_sp1_addr (a_sp1_a), .a_sp1_rd (a_sp1_d),
                .a_sp3_addr (a_sp3_a), .a_sp3_rd (a_sp3_d),
                .a_l0q_addr (a_l0q_a), .a_l0q_rd (a_l0q_d),
                .a_l2q_addr (a_l2q_a), .a_l2q_rd (a_l2q_d),
                .a_occ1_addr(a_occ1_a),.a_occ1_rd(a_occ1_d),
                .a_occ3_addr(a_occ3_a),.a_occ3_rd(a_occ3_d),
                .b_l0_addr  (b_l0_a),  .b_l0_rd  (b_l0_d),
                .b_l2_addr  (b_l2_a),  .b_l2_rd  (b_l2_d),
                .b_b1_addr  (b_b1_a),  .b_b1_rd  (b_b1_d),
                .b_b3_addr  (b_b3_a),  .b_b3_rd  (b_b3_d),
                .b_sp1_addr (b_sp1_a), .b_sp1_rd (b_sp1_d),
                .b_sp3_addr (b_sp3_a), .b_sp3_rd (b_sp3_d),
                .b_l0q_addr (b_l0q_a), .b_l0q_rd (b_l0q_d),
                .b_l2q_addr (b_l2q_a), .b_l2q_rd (b_l2q_d),
                .b_occ1_addr(b_occ1_a),.b_occ1_rd(b_occ1_d),
                .b_occ3_addr(b_occ3_a),.b_occ3_rd(b_occ3_d)
            );

            // Even lane (Port A)
            logic        a_clr, a_prb, a_iv;
            logic [46:0] a_ikey;
            logic [26:0] a_iidx;
            logic [5:0]  a_il1;

            kv260_4list_lane_driver_v2 #(.LANE_ID(LA), .NUM_LANES(NUM_LANES)) u_drv_a (
                .clk(clk), .rst_n(rst_n), .start(start_drv_pulse),
                .hi_mask(hi_mask), .b_mask(b_mask), .r_start(r_start), .num_residues(num_residues),
                .target_hi(target_hi), .target_lo(target_lo),
                .n0(n0), .n1(n1), .n2(n2), .n3(n3),
                .l0_addr(a_l0_a), .l0_rd(a_l0_d), .l2_addr(a_l2_a), .l2_rd(a_l2_d),
                .b1_addr(a_b1_a), .b1_rd(a_b1_d), .b3_addr(a_b3_a), .b3_rd(a_b3_d),
                .sp1_addr(a_sp1_a), .sp1_rd(a_sp1_d), .sp3_addr(a_sp3_a), .sp3_rd(a_sp3_d),
                .l0q_addr(a_l0q_a), .l0q_rd(a_l0q_d), .l2q_addr(a_l2q_a), .l2q_rd(a_l2q_d),
                .occ1_addr(a_occ1_a), .occ1_rd(a_occ1_d), .occ3_addr(a_occ3_a), .occ3_rd(a_occ3_d),
                .clear_ht(a_clr), .lane_drained(l_drained[LA]), .lane_in_ready(l_in_ready[LA]),
                .in_valid(a_iv), .in_is_probe(a_prb), .in_key(a_ikey), .in_idx(a_iidx), .in_l1(a_il1),
                .lane_overflow(l_ovf[LA]), .done(l_done[LA]), .ovf_residues(l_ovf_cnt[LA])
            );

            kv260_4list_residue_lane_v2 #(.KEY_W(47), .HT_BITS(11), .IDX_W(27)) u_lane_a (
                .clk(clk), .rst_n(lane_rst_n), .clear_ht(a_clr),
                .drained(l_drained[LA]), .in_ready(l_in_ready[LA]),
                .in_valid(a_iv), .in_is_probe(a_prb), .in_key(a_ikey), .in_idx(a_iidx), .in_l1(a_il1),
                .nr_mul(nr_mul), .hit_valid(), .hit_key(), .hit_l1(),
                .ht_overflow(l_ovf[LA]), .sol_count(l_sol_cnt[LA]),
                .best_lex_key(l_best_lex[LA]), .best_l1_key(l_best_l1[LA])
            );

            // Odd lane (Port B)
            logic        b_clr, b_prb, b_iv;
            logic [46:0] b_ikey;
            logic [26:0] b_iidx;
            logic [5:0]  b_il1;

            kv260_4list_lane_driver_v2 #(.LANE_ID(LB), .NUM_LANES(NUM_LANES)) u_drv_b (
                .clk(clk), .rst_n(rst_n), .start(start_drv_pulse),
                .hi_mask(hi_mask), .b_mask(b_mask), .r_start(r_start), .num_residues(num_residues),
                .target_hi(target_hi), .target_lo(target_lo),
                .n0(n0), .n1(n1), .n2(n2), .n3(n3),
                .l0_addr(b_l0_a), .l0_rd(b_l0_d), .l2_addr(b_l2_a), .l2_rd(b_l2_d),
                .b1_addr(b_b1_a), .b1_rd(b_b1_d), .b3_addr(b_b3_a), .b3_rd(b_b3_d),
                .sp1_addr(b_sp1_a), .sp1_rd(b_sp1_d), .sp3_addr(b_sp3_a), .sp3_rd(b_sp3_d),
                .l0q_addr(b_l0q_a), .l0q_rd(b_l0q_d), .l2q_addr(b_l2q_a), .l2q_rd(b_l2q_d),
                .occ1_addr(b_occ1_a), .occ1_rd(b_occ1_d), .occ3_addr(b_occ3_a), .occ3_rd(b_occ3_d),
                .clear_ht(b_clr), .lane_drained(l_drained[LB]), .lane_in_ready(l_in_ready[LB]),
                .in_valid(b_iv), .in_is_probe(b_prb), .in_key(b_ikey), .in_idx(b_iidx), .in_l1(b_il1),
                .lane_overflow(l_ovf[LB]), .done(l_done[LB]), .ovf_residues(l_ovf_cnt[LB])
            );

            kv260_4list_residue_lane_v2 #(.KEY_W(47), .HT_BITS(11), .IDX_W(27)) u_lane_b (
                .clk(clk), .rst_n(lane_rst_n), .clear_ht(b_clr),
                .drained(l_drained[LB]), .in_ready(l_in_ready[LB]),
                .in_valid(b_iv), .in_is_probe(b_prb), .in_key(b_ikey), .in_idx(b_iidx), .in_l1(b_il1),
                .nr_mul(nr_mul), .hit_valid(), .hit_key(), .hit_l1(),
                .ht_overflow(l_ovf[LB]), .sol_count(l_sol_cnt[LB]),
                .best_lex_key(l_best_lex[LB]), .best_l1_key(l_best_l1[LB])
            );
        end
    endgenerate

    // Top-level solve FSM & 12-cycle lane reduction
    typedef enum logic [1:0] {
        E_IDLE   = 2'd0,
        E_LAUNCH = 2'd1,
        E_RUN    = 2'd2,
        E_REDUCE = 2'd3
    } est_t;

    est_t        est;
    logic [3:0]  red_idx;
    logic [63:0] red_cnt, red_lex, red_l1;
    logic [31:0] red_ovf;

    assign busy       = (est != E_IDLE) || (srst_cnt != 3'd0);
    assign run_active = (est != E_IDLE);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            est                <= E_IDLE;
            srst_cnt           <= 3'd0;
            start_drv_pulse    <= 1'b0;
            done               <= 1'b0;
            run_cycles         <= 32'd0;
            exec_cycles        <= 32'd0;
            total_sol_count    <= 64'd0;
            global_best_lex    <= 64'hFFFF_FFFF_FFFF_FFFF;
            global_best_l1     <= 64'hFFFF_FFFF_FFFF_FFFF;
            total_ovf_residues <= 32'd0;
            red_idx            <= 4'd0;
            red_cnt            <= 64'd0;
            red_lex            <= 64'hFFFF_FFFF_FFFF_FFFF;
            red_l1             <= 64'hFFFF_FFFF_FFFF_FFFF;
            red_ovf            <= 32'd0;
        end else begin
            start_drv_pulse <= 1'b0;

            if (srst_cnt != 3'd0) begin
                srst_cnt <= srst_cnt - 3'd1;
            end else if (soft_reset && (est == E_IDLE)) begin
                srst_cnt <= 3'd4;
                done     <= 1'b0;
            end

            case (est)
                E_IDLE: begin
                    if (start_solve && lanes_ready) begin
                        done            <= 1'b0;
                        run_cycles      <= 32'd0;
                        start_drv_pulse <= 1'b1;
                        est             <= E_LAUNCH;
                    end
                end

                E_LAUNCH: begin
                    run_cycles <= run_cycles + 32'd1;
                    est        <= E_RUN;
                end

                E_RUN: begin
                    run_cycles <= run_cycles + 32'd1;
                    if (&l_done) begin
                        exec_cycles <= run_cycles + 32'd1;
                        red_idx     <= 4'd0;
                        red_cnt     <= 64'd0;
                        red_lex     <= 64'hFFFF_FFFF_FFFF_FFFF;
                        red_l1      <= 64'hFFFF_FFFF_FFFF_FFFF;
                        red_ovf     <= 32'd0;
                        est         <= E_REDUCE;
                    end
                end

                E_REDUCE: begin
                    logic [63:0] n_cnt, n_lex, n_l1;
                    logic [31:0] n_ovf;
                    n_cnt = red_cnt + l_sol_cnt[red_idx];
                    n_lex = (l_best_lex[red_idx] < red_lex) ? l_best_lex[red_idx] : red_lex;
                    n_l1  = (l_best_l1[red_idx]  < red_l1)  ? l_best_l1[red_idx]  : red_l1;
                    n_ovf = red_ovf + l_ovf_cnt[red_idx];
                    red_cnt <= n_cnt;
                    red_lex <= n_lex;
                    red_l1  <= n_l1;
                    red_ovf <= n_ovf;
                    if (red_idx == 4'(NUM_LANES - 1)) begin
                        total_sol_count    <= n_cnt;
                        global_best_lex    <= n_lex;
                        global_best_l1     <= n_l1;
                        total_ovf_residues <= n_ovf;
                        done               <= 1'b1;
                        est                <= E_IDLE;
                    end else begin
                        red_idx <= red_idx + 4'd1;
                    end
                end
            endcase
        end
    end
endmodule

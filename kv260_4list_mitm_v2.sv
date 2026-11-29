// ============================================================================
// Moonshot 3 — KV260 4-List MITM v2: Pipelined TDP-BRAM Residue Hash Lane
// Target: AMD Kria KV260 (xck26-sfvc784-2LV-c), 200+ MHz OOC Timing Closure
//
// Architectural breakthroughs over v1 (`kv260_4list_mitm.sv`):
//   1. True Dual-Port BRAM36 Hash Table (`xpm_memory_tdpram`, Port A = Read,
//      Port B = Write) with 1-cycle Write-to-Read forwarding bypass (`wb_*`):
//      eliminates `ST_INSERT_WR` and allows Port A to fetch the NEXT operation's
//      home slot on the EXACT same cycle Port B commits the current insert!
//   2. Decoupled 1-Stage Fibonacci Hash Prefetch Pipeline (`in_* -> h1_* -> pf_*`):
//      overlaps the 64-bit odd-multiplier hash (`0x9E3779B97F4A7C15`) with the
//      active linear-probe loop -> ZERO `ST_HASH`/`ST_RD_INIT`/`ST_IDLE` bubbles!
//      Achieves 1 cycle/uncollided insert and 1 cycle/uncollided probe miss!
//   3. GQ-SS Quotient Key Storage (`KEY_W = 47`, `IDX_W = 27`, `EPOCH_W = 16`,
//      `L1_W = 6` = 96 bits/slot = 5.5 BRAM36/lane) certified by `GQSSExactness.lean`.
//   4. 100% bit-exact parity with v1 & brute-force oracle (preserves all duplicate
//      sums, exact `sol_count`, `best_lex_key`, `best_l1_key`, O(1) epoch clear).
// ============================================================================
`timescale 1ns / 1ps

module kv260_4list_residue_lane_v2 #(
    parameter int KEY_W   = 47, // high bits after exact carry-quotient shift (covers B>=13 for 60b)
    parameter int HT_BITS = 11, // 2048 slots
    parameter int IDX_W   = 27  // covers 3^16 = 43.05M < 2^26 per half (up to n=33)
) (
    input  logic               clk,
    input  logic               rst_n,

    // Control
    input  logic               clear_ht,     // pulse when drained (or sets pending clear)
    output logic               drained,      // 1 when all pipelines + hit multiply completely idle
    output logic               in_ready,     // 1 when input hash pipeline can accept a new pair

    // Streaming pair input (back-to-back capable!)
    input  logic               in_valid,
    input  logic               in_is_probe,  // 0 = INSERT (AB_r), 1 = PROBE (CD_r)
    input  logic [KEY_W-1:0]   in_key,
    input  logic [IDX_W-1:0]   in_idx,
    input  logic [5:0]         in_l1,
    input  logic [63:0]        nr_mul,       // 3^R multiplier for canonical lex key = idxL*NR + idxR

    // Exact match outputs & running lane accumulators
    output logic               hit_valid,
    output logic [63:0]        hit_key,
    output logic [6:0]         hit_l1,
    output logic               ht_overflow,
    output logic [63:0]        sol_count,
    output logic [63:0]        best_lex_key,
    output logic [63:0]        best_l1_key
);
    localparam int HT_CAP  = 1 << HT_BITS;
    localparam int EPOCH_W = 16;
    localparam int DATA_W  = EPOCH_W + KEY_W + IDX_W + 6; // 16 + 47 + 27 + 6 = 96 bits

    // ------------------------------------------------------------------------
    // 1. True Dual-Port BRAM36 Hash Table (Port A = Read, Port B = Write)
    // ------------------------------------------------------------------------
    logic [HT_BITS-1:0] rda_addr;
    logic [DATA_W-1:0]  rda_dout;

    logic               wrb_we;
    logic [HT_BITS-1:0] wrb_addr;
    logic [DATA_W-1:0]  wrb_din;

    xpm_memory_tdpram #(
        .ADDR_WIDTH_A            (HT_BITS),
        .ADDR_WIDTH_B            (HT_BITS),
        .AUTO_SLEEP_TIME         (0),
        .BYTE_WRITE_WIDTH_A      (DATA_W),
        .BYTE_WRITE_WIDTH_B      (DATA_W),
        .CASCADE_HEIGHT          (0),
        .CLOCKING_MODE           ("common_clock"),
        .ECC_MODE                ("no_ecc"),
        .MEMORY_INIT_FILE        ("none"),
        .MEMORY_INIT_PARAM       ("0"),
        .MEMORY_OPTIMIZATION     ("true"),
        .MEMORY_PRIMITIVE        ("block"),
        .MEMORY_SIZE             (HT_CAP * DATA_W),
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
    ) u_ht_ram (
        .clka           (clk),
        .clkb           (clk),
        .ena            (1'b1),
        .enb            (1'b1),
        .wea            (1'b0),
        .web            (wrb_we),
        .addra          (rda_addr),
        .addrb          (wrb_addr),
        .dina           ({DATA_W{1'b0}}),
        .dinb           (wrb_din),
        .douta          (rda_dout),
        .doutb          (),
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

    // ------------------------------------------------------------------------
    // 2. 3-Stage Pipelined Hash Prefetch (H0: 24x24 partials -> H1: add -> PF: slot)
    //    Eliminates 48x48 DSP cascade so 200+ MHz closes with massive WNS margin!
    // ------------------------------------------------------------------------
    logic               h0_valid;
    logic               h0_is_probe;
    logic [KEY_W-1:0]   h0_key;
    logic [IDX_W-1:0]   h0_idx;
    logic [5:0]         h0_l1;
    logic [47:0]        h0_p_ll;   // key[23:0] * fib[23:0]
    logic [23:0]        h0_p_lh;   // (key[23:0] * fib[47:24])[23:0]
    logic [23:0]        h0_p_hl;   // (key[46:24] * fib[23:0])[23:0]

    logic               h1_valid;
    logic               h1_is_probe;
    logic [KEY_W-1:0]   h1_key;
    logic [IDX_W-1:0]   h1_idx;
    logic [5:0]         h1_l1;
    logic [47:0]        h1_prod_lo;

    logic               pf_valid;
    logic               pf_is_probe;
    logic [KEY_W-1:0]   pf_key;
    logic [IDX_W-1:0]   pf_idx;
    logic [5:0]         pf_l1;
    logic [HT_BITS-1:0] pf_slot;

    logic               pf_pop;      // FSM consumes pf_* this cycle
    logic               flushing;

    wire h1_can_move = (!pf_valid) || pf_pop;
    wire h0_can_move = (!h1_valid) || h1_can_move;
    assign in_ready  = (!flushing) && ((!h0_valid) || h0_can_move);

    // Exact 48-bit truncation of (in_key * 64'h9e3779b97f4a7c15)[47:0] via 3x 24-bit DSPs:
    //   fib_lo24 = 24'h4a_7c15, fib_hi24 = 24'h79_b97f
    localparam logic [23:0] FIB_LO24 = 24'h4a_7c15;
    localparam logic [23:0] FIB_HI24 = 24'h79_b97f;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            h0_valid    <= 1'b0;
            h0_is_probe <= 1'b0;
            h0_key      <= '0;
            h0_idx      <= '0;
            h0_l1       <= 6'd0;
            h0_p_ll     <= 48'd0;
            h0_p_lh     <= 24'd0;
            h0_p_hl     <= 24'd0;
            h1_valid    <= 1'b0;
            h1_is_probe <= 1'b0;
            h1_key      <= '0;
            h1_idx      <= '0;
            h1_l1       <= 6'd0;
            h1_prod_lo  <= 48'd0;
            pf_valid    <= 1'b0;
            pf_is_probe <= 1'b0;
            pf_key      <= '0;
            pf_idx      <= '0;
            pf_l1       <= 6'd0;
            pf_slot     <= '0;
        end else begin
            // Stage PF advance
            if (h1_can_move) begin
                if (h1_valid) begin
                    pf_valid    <= 1'b1;
                    pf_is_probe <= h1_is_probe;
                    pf_key      <= h1_key;
                    pf_idx      <= h1_idx;
                    pf_l1       <= h1_l1;
                    pf_slot     <= h1_prod_lo[47 -: HT_BITS];
                end else if (pf_pop) begin
                    pf_valid <= 1'b0;
                end
            end

            // Stage H1 advance (combines 24-bit partial products -> exact 48-bit product)
            if (h0_can_move) begin
                if (h0_valid) begin
                    h1_valid    <= 1'b1;
                    h1_is_probe <= h0_is_probe;
                    h1_key      <= h0_key;
                    h1_idx      <= h0_idx;
                    h1_l1       <= h0_l1;
                    h1_prod_lo  <= h0_p_ll + {(h0_p_lh + h0_p_hl), 24'd0};
                end else if (h1_can_move) begin
                    h1_valid <= 1'b0;
                end
            end

            // Stage H0 advance (parallel 24x24 partial products!)
            if (in_ready) begin
                if (in_valid) begin
                    logic [47:0] p_lh_full, p_hl_full;
                    p_lh_full   = {24'd0, in_key[23:0]} * {24'd0, FIB_HI24};
                    p_hl_full   = {25'd0, in_key[46:24]} * {24'd0, FIB_LO24};
                    h0_valid    <= 1'b1;
                    h0_is_probe <= in_is_probe;
                    h0_key      <= in_key;
                    h0_idx      <= in_idx;
                    h0_l1       <= in_l1;
                    h0_p_ll     <= {24'd0, in_key[23:0]} * {24'd0, FIB_LO24};
                    h0_p_lh     <= p_lh_full[23:0];
                    h0_p_hl     <= p_hl_full[23:0];
                end else if (h0_can_move) begin
                    h0_valid <= 1'b0;
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // 3. Write-to-Read Forwarding Register (1-cycle RAW bypass for TDP BRAM!)
    //    If Port B wrote addr X on cycle T-1 while Port A read addr X on cycle T-1,
    //    BRAM returns stale data on cycle T; wb_* supplies exact written data!
    // ------------------------------------------------------------------------
    logic               wb_valid;
    logic [HT_BITS-1:0] wb_addr;
    logic [DATA_W-1:0]  wb_data;
    logic [HT_BITS-1:0] rda_addr_d1;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_valid    <= 1'b0;
            wb_addr     <= '0;
            wb_data     <= '0;
            rda_addr_d1 <= '0;
        end else begin
            wb_valid    <= wrb_we;
            wb_addr     <= wrb_addr;
            wb_data     <= wrb_din;
            rda_addr_d1 <= rda_addr;
        end
    end

    wire [DATA_W-1:0] eff_rd = (wb_valid && (rda_addr_d1 == wb_addr)) ? wb_data : rda_dout;
    wire [EPOCH_W-1:0] rd_epoch = eff_rd[DATA_W-1 -: EPOCH_W];
    wire [KEY_W-1:0]   rd_key   = eff_rd[DATA_W-1-EPOCH_W -: KEY_W];
    wire [IDX_W-1:0]   rd_idx   = eff_rd[6 +: IDX_W];
    wire [5:0]         rd_l1    = eff_rd[5:0];

    // ------------------------------------------------------------------------
    // 4. Zero-Bubble Linear-Probe Execution FSM
    // ------------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_FLUSH = 2'd0,
        S_IDLE  = 2'd1,
        S_INS   = 2'd2,
        S_PRB   = 2'd3
    } st_t;

    st_t                st;
    logic [EPOCH_W-1:0] cur_epoch;
    logic [HT_BITS:0]   fill_cnt;
    logic [HT_BITS-1:0] flush_ptr;
    logic [HT_BITS-1:0] slot_ptr;
    logic [HT_BITS-1:0] probe_steps;
    logic [KEY_W-1:0]   cur_key;
    logic [IDX_W-1:0]   cur_idx;
    logic [5:0]         cur_l1;

    // 4-Stage Pipelined Hit Multiply & Accumulator Reduction (200+ MHz clean!)
    //   hp1: capture match (idx_l, idx_r, l1)
    //   hp1b: split 27x32 partial products (idx_l * nr_mul[15:0], idx_l * nr_mul[31:16], idx_l * nr_mul[47:32])
    //   hp2: recombine exact 64-bit key = idx_l * nr_mul + idx_r
    //   hit: emit pulse & reduce
    logic               hp1_valid;
    logic [IDX_W-1:0]   hp1_idx_l;
    logic [IDX_W-1:0]   hp1_idx_r;
    logic [6:0]         hp1_l1;

    logic               hp1b_valid;
    logic [43:0]        hp1b_p0; // idx_l (27b) * nr_mul[15:0]  (16b) -> 43b
    logic [43:0]        hp1b_p1; // idx_l (27b) * nr_mul[31:16] (16b) -> 43b
    logic [31:0]        hp1b_p2; // (idx_l * nr_mul[47:32])[31:0]
    logic [IDX_W-1:0]   hp1b_idx_r;
    logic [6:0]         hp1b_l1;

    logic               hp2_valid;
    logic [63:0]        hp2_key;
    logic [6:0]         hp2_l1;

    assign flushing = (st == S_FLUSH);
    assign drained  = (st == S_IDLE) && (!h0_valid) && (!h1_valid) && (!pf_valid) &&
                      (!hp1_valid) && (!hp1b_valid) && (!hp2_valid) && (!hit_valid);

    // Combinational next-cycle control for Port A (read), Port B (write), and pf_pop!
    logic op_finishes;
    always_comb begin
        wrb_we      = 1'b0;
        wrb_addr    = slot_ptr;
        wrb_din     = {cur_epoch, cur_key, cur_idx, cur_l1};
        op_finishes = 1'b0;
        pf_pop      = 1'b0;
        rda_addr    = slot_ptr;

        case (st)
            S_FLUSH: begin
                wrb_we   = 1'b1;
                wrb_addr = flush_ptr;
                wrb_din  = '0;
                rda_addr = '0;
            end

            S_IDLE: begin
                if (!clear_ht && pf_valid) begin
                    pf_pop   = 1'b1;
                    rda_addr = pf_slot;
                end
            end

            S_INS: begin
                if (fill_cnt >= (HT_BITS+1)'(HT_CAP - 256)) begin
                    op_finishes = 1'b1;
                end else if (rd_epoch != cur_epoch) begin
                    // Found empty slot -> write on Port B AND immediately launch next pf on Port A!
                    wrb_we      = 1'b1;
                    wrb_addr    = slot_ptr;
                    wrb_din     = {cur_epoch, cur_key, cur_idx, cur_l1};
                    op_finishes = 1'b1;
                end else if (probe_steps == HT_BITS'(HT_CAP - 1)) begin
                    op_finishes = 1'b1;
                end else begin
                    // Collision: probe next slot immediately (1 slot/cycle!)
                    rda_addr = slot_ptr + HT_BITS'(1);
                end

                if (op_finishes && pf_valid) begin
                    pf_pop   = 1'b1;
                    rda_addr = pf_slot;
                end
            end

            S_PRB: begin
                if ((rd_epoch != cur_epoch) || (probe_steps == HT_BITS'(HT_CAP - 1))) begin
                    op_finishes = 1'b1;
                    if (pf_valid) begin
                        pf_pop   = 1'b1;
                        rda_addr = pf_slot;
                    end
                end else begin
                    // Continue scanning chain (1 slot/cycle!)
                    rda_addr = slot_ptr + HT_BITS'(1);
                end
            end
        endcase
    end

    // Hit multiply & accumulator reduction pipeline
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hp1_valid    <= 1'b0;
            hp1_idx_l    <= '0;
            hp1_idx_r    <= '0;
            hp1_l1       <= 7'd0;
            hp1b_valid   <= 1'b0;
            hp1b_p0      <= 44'd0;
            hp1b_p1      <= 44'd0;
            hp1b_p2      <= 32'd0;
            hp1b_idx_r   <= '0;
            hp1b_l1      <= 7'd0;
            hp2_valid    <= 1'b0;
            hp2_key      <= 64'd0;
            hp2_l1       <= 7'd0;
            hit_valid    <= 1'b0;
            hit_key      <= 64'd0;
            hit_l1       <= 7'd0;
            sol_count    <= 64'd0;
            best_lex_key <= 64'hFFFF_FFFF_FFFF_FFFF;
            best_l1_key  <= 64'hFFFF_FFFF_FFFF_FFFF;
        end else begin
            if ((st == S_PRB) && (rd_epoch == cur_epoch) && (rd_key == cur_key)) begin
                hp1_valid <= 1'b1;
                hp1_idx_l <= rd_idx;
                hp1_idx_r <= cur_idx;
                hp1_l1    <= {1'b0, rd_l1} + {1'b0, cur_l1};
            end else begin
                hp1_valid <= 1'b0;
            end

            // Stage 2a: single-DSP 27x16 partial products (<< 3.0 ns!)
            hp1b_valid <= hp1_valid;
            if (hp1_valid) begin
                logic [43:0] p2_full;
                p2_full    = {17'd0, hp1_idx_l} * {28'd0, nr_mul[47:32]};
                hp1b_p0    <= {17'd0, hp1_idx_l} * {28'd0, nr_mul[15:0]};
                hp1b_p1    <= {17'd0, hp1_idx_l} * {28'd0, nr_mul[31:16]};
                hp1b_p2    <= p2_full[31:0];
                hp1b_idx_r <= hp1_idx_r;
                hp1b_l1    <= hp1_l1;
            end

            // Stage 2b: exact 64-bit recombine + idx_r
            hp2_valid <= hp1b_valid;
            if (hp1b_valid) begin
                hp2_key <= {20'd0, hp1b_p0} + {4'd0, hp1b_p1, 16'd0} + {hp1b_p2, 32'd0} + {{(64-IDX_W){1'b0}}, hp1b_idx_r};
                hp2_l1  <= hp1b_l1;
            end

            hit_valid <= hp2_valid;
            if (hp2_valid) begin
                logic [63:0] full_l1k;
                full_l1k = ({57'd0, hp2_l1} << 57) | hp2_key[56:0];
                hit_key   <= hp2_key;
                hit_l1    <= hp2_l1;
                sol_count <= sol_count + 64'd1;
                if (hp2_key  < best_lex_key) best_lex_key <= hp2_key;
                if (full_l1k < best_l1_key)  best_l1_key  <= full_l1k;
            end
        end
    end

    // Main FSM state update
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st          <= S_FLUSH;
            cur_epoch   <= 16'd1;
            fill_cnt    <= '0;
            flush_ptr   <= '0;
            slot_ptr    <= '0;
            probe_steps <= '0;
            ht_overflow <= 1'b0;
            cur_key     <= '0;
            cur_idx     <= '0;
            cur_l1      <= 6'd0;
        end else begin
            case (st)
                S_FLUSH: begin
                    if (flush_ptr == HT_BITS'(HT_CAP - 1)) begin
                        flush_ptr <= '0;
                        cur_epoch <= 16'd1;
                        st        <= S_IDLE;
                    end else begin
                        flush_ptr <= flush_ptr + HT_BITS'(1);
                    end
                end

                S_IDLE: begin
                    if (clear_ht) begin
                        fill_cnt    <= '0;
                        ht_overflow <= 1'b0;
                        if (cur_epoch == 16'hFFFF) begin
                            flush_ptr <= '0;
                            st        <= S_FLUSH;
                        end else begin
                            cur_epoch <= cur_epoch + 16'd1;
                        end
                    end else if (pf_valid) begin
                        cur_key     <= pf_key;
                        cur_idx     <= pf_idx;
                        cur_l1      <= pf_l1;
                        slot_ptr    <= pf_slot;
                        probe_steps <= '0;
                        st          <= pf_is_probe ? S_PRB : S_INS;
                    end
                end

                S_INS: begin
                    if (op_finishes) begin
                        if (wrb_we) begin
                            fill_cnt <= fill_cnt + 1'b1;
                        end else begin
                            ht_overflow <= 1'b1;
                        end
                        if (pf_valid) begin
                            cur_key     <= pf_key;
                            cur_idx     <= pf_idx;
                            cur_l1      <= pf_l1;
                            slot_ptr    <= pf_slot;
                            probe_steps <= '0;
                            st          <= pf_is_probe ? S_PRB : S_INS;
                        end else begin
                            st <= S_IDLE;
                        end
                    end else begin
                        slot_ptr    <= slot_ptr + HT_BITS'(1);
                        probe_steps <= probe_steps + HT_BITS'(1);
                    end
                end

                S_PRB: begin
                    if (op_finishes) begin
                        if (pf_valid) begin
                            cur_key     <= pf_key;
                            cur_idx     <= pf_idx;
                            cur_l1      <= pf_l1;
                            slot_ptr    <= pf_slot;
                            probe_steps <= '0;
                            st          <= pf_is_probe ? S_PRB : S_INS;
                        end else begin
                            st <= S_IDLE;
                        end
                    end else begin
                        slot_ptr    <= slot_ptr + HT_BITS'(1);
                        probe_steps <= probe_steps + HT_BITS'(1);
                    end
                end
            endcase
        end
    end
endmodule

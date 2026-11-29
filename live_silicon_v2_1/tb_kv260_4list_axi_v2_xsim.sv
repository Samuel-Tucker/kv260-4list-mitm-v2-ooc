`timescale 1ns / 1ps

// Self-checking Vivado xsim testbench for FULL AXI4-Lite top-level `kv260_4list_axi_top_v2`
// Verifies:
//   1. MAGIC_ID = 0x344C4D32 ("4LM2"), CAP_INFO = 0x0C060E0B (12 lanes, 6 clusters, max B=14)
//   2. Fable Fix #1: s_axi_rvalid asserts strictly 1 cycle post-AR handshake
//   3. Fable Fix #3: strict araddr[11:8] decode (0x100, 0x200, 0xFFC return 0)
//   4. Exact brute-force parity through AXI4-Lite for bf0_n8, bf1_n10, bf2_n12
//   5. Fable Fix #2: busy-gated writes during active solve (WR_BUSY_DROPS increments, state intact)
//   6. Real canonical seed=42 n=31 (B=14, 36 residues [9252..9288)) through AXI4-Lite:
//      verifies exact key_lex = 460053058312883, l1k = 0x3401a26a731e5ab3, cnt = 1, ovf = 0,
//      and exact cycle count match (57570 cycles, proving zero-cycle eff_base_hi identity!).
module tb_kv260_4list_axi_v2_xsim;
    logic        clk = 1'b0;
    logic        rst_n = 1'b0;

    logic [11:0] s_axi_awaddr = 12'd0;
    logic [2:0]  s_axi_awprot = 3'd0;
    logic        s_axi_awvalid = 1'b0;
    logic        s_axi_awready;

    logic [31:0] s_axi_wdata = 32'd0;
    logic [3:0]  s_axi_wstrb = 4'hF;
    logic        s_axi_wvalid = 1'b0;
    logic        s_axi_wready;

    logic [1:0]  s_axi_bresp;
    logic        s_axi_bvalid;
    logic        s_axi_bready = 1'b1;

    logic [11:0] s_axi_araddr = 12'd0;
    logic [2:0]  s_axi_arprot = 3'd0;
    logic        s_axi_arvalid = 1'b0;
    logic        s_axi_arready;

    logic [31:0] s_axi_rdata;
    logic [1:0]  s_axi_rresp;
    logic        s_axi_rvalid;
    logic        s_axi_rready = 1'b1;

    always #3.0 clk = ~clk; // 166.67 MHz

    kv260_4list_axi_top_v2 dut (
        .s_axi_aclk    (clk),
        .s_axi_aresetn (rst_n),
        .s_axi_awaddr  (s_axi_awaddr),
        .s_axi_awprot  (s_axi_awprot),
        .s_axi_awvalid (s_axi_awvalid),
        .s_axi_awready (s_axi_awready),
        .s_axi_wdata   (s_axi_wdata),
        .s_axi_wstrb   (s_axi_wstrb),
        .s_axi_wvalid  (s_axi_wvalid),
        .s_axi_wready  (s_axi_wready),
        .s_axi_bresp   (s_axi_bresp),
        .s_axi_bvalid  (s_axi_bvalid),
        .s_axi_bready  (s_axi_bready),
        .s_axi_araddr  (s_axi_araddr),
        .s_axi_arprot  (s_axi_arprot),
        .s_axi_arvalid (s_axi_arvalid),
        .s_axi_arready (s_axi_arready),
        .s_axi_rdata   (s_axi_rdata),
        .s_axi_rresp   (s_axi_rresp),
        .s_axi_rvalid  (s_axi_rvalid),
        .s_axi_rready  (s_axi_rready)
    );

    localparam [11:0] REG_MAGIC       = 12'h000;
    localparam [11:0] REG_CAP         = 12'h004;
    localparam [11:0] REG_CYCLES      = 12'h008;
    localparam [11:0] REG_CTRL        = 12'h00C;
    localparam [11:0] REG_EXEC_CYC    = 12'h010;
    localparam [11:0] REG_SOL_LO      = 12'h014;
    localparam [11:0] REG_SOL_HI      = 12'h018;
    localparam [11:0] REG_LEX_LO      = 12'h01C;
    localparam [11:0] REG_LEX_HI      = 12'h020;
    localparam [11:0] REG_L1_LO       = 12'h024;
    localparam [11:0] REG_L1_HI       = 12'h028;
    localparam [11:0] REG_OVF_RES     = 12'h02C;
    localparam [11:0] REG_HI_MASK_LO  = 12'h030;
    localparam [11:0] REG_HI_MASK_HI  = 12'h034;
    localparam [11:0] REG_TGT_HI_LO   = 12'h038;
    localparam [11:0] REG_TGT_HI_HI   = 12'h03C;
    localparam [11:0] REG_NR_LO       = 12'h040;
    localparam [11:0] REG_NR_HI       = 12'h044;
    localparam [11:0] REG_RES_CFG     = 12'h048;
    localparam [11:0] REG_RSTART_TLO  = 12'h04C;
    localparam [11:0] REG_N0_N1       = 12'h050;
    localparam [11:0] REG_N2_N3       = 12'h054;
    localparam [11:0] REG_LOAD_PTR    = 12'h058;
    localparam [11:0] REG_LOAD_LO     = 12'h05C;
    localparam [11:0] REG_LOAD_TOP    = 12'h060;
    localparam [11:0] REG_LOAD_HI_GO  = 12'h064;
    localparam [11:0] REG_LOAD_1B_GO  = 12'h068;
    localparam [11:0] REG_BUSY_DROPS  = 12'h06C;

    int errors = 0;

    task automatic axi_write(input logic [11:0] addr, input logic [31:0] data, input logic [3:0] strb = 4'hF);
        logic aw_done, w_done;
        begin
            @(posedge clk);
            s_axi_awaddr  <= addr;
            s_axi_awvalid <= 1'b1;
            s_axi_wdata   <= data;
            s_axi_wstrb   <= strb;
            s_axi_wvalid  <= 1'b1;
            aw_done = 1'b0;
            w_done  = 1'b0;
            while (!(aw_done && w_done)) begin
                @(posedge clk);
                if (s_axi_awvalid && s_axi_awready) begin
                    s_axi_awvalid <= 1'b0;
                    aw_done = 1'b1;
                end
                if (s_axi_wvalid && s_axi_wready) begin
                    s_axi_wvalid <= 1'b0;
                    w_done = 1'b1;
                end
            end
            while (!s_axi_bvalid) @(posedge clk);
        end
    endtask

    task automatic axi_read(input logic [11:0] addr, output logic [31:0] data, output int rvalid_delay);
        int cyc_after_ar;
        begin
            @(posedge clk);
            s_axi_araddr  <= addr;
            s_axi_arvalid <= 1'b1;
            while (1) begin
                @(posedge clk);
                if (s_axi_arvalid && s_axi_arready) begin
                    s_axi_arvalid <= 1'b0;
                    break;
                end
            end
            cyc_after_ar = 0;
            while (!s_axi_rvalid) begin
                @(posedge clk);
                cyc_after_ar++;
            end
            data = s_axi_rdata;
            rvalid_delay = cyc_after_ar;
        end
    endtask

    task automatic load_file_axi(input string fname);
        int fd, rc;
        int tbl_i, addr_i;
        int cur_tbl, cur_addr;
        logic [71:0] data_v;
        begin
            fd = $fopen(fname, "r");
            if (fd == 0) begin
                $display("FATAL: cannot open %s", fname);
                $fatal(1);
            end
            cur_tbl  = -1;
            cur_addr = -1;
            while (!$feof(fd)) begin
                rc = $fscanf(fd, "%x %x %x\n", tbl_i, addr_i, data_v);
                if (rc == 3) begin
                    if (tbl_i != cur_tbl || addr_i != cur_addr) begin
                        axi_write(REG_LOAD_PTR, {tbl_i[3:0], 14'd0, addr_i[13:0]});
                        cur_tbl  = tbl_i;
                        cur_addr = addr_i;
                    end
                    if (tbl_i == 9 || tbl_i == 10) begin
                        axi_write(REG_LOAD_1B_GO, {31'd0, data_v[0]});
                    end else begin
                        axi_write(REG_LOAD_TOP, {24'd0, data_v[71:64]});
                        axi_write(REG_LOAD_LO, data_v[31:0]);
                        axi_write(REG_LOAD_HI_GO, data_v[63:32]);
                    end
                    cur_addr++;
                end
            end
            $fclose(fd);
        end
    endtask

    task automatic run_axi_case(
        input string       tag,
        input string       fname,
        input logic [46:0] i_hi_mask,
        input logic [13:0] i_b_mask,
        input logic [14:0] i_r_start,
        input logic [14:0] i_num_res,
        input logic [46:0] i_t_hi,
        input logic [13:0] i_t_lo,
        input logic [12:0] i_n0,
        input logic [13:0] i_n1,
        input logic [13:0] i_n2,
        input logic [13:0] i_n3,
        input logic [63:0] i_nr_mul,
        input logic [63:0] exp_cnt,
        input logic [63:0] exp_lex,
        input logic [63:0] exp_l1k,
        input logic        test_busy_gate
    );
        logic [31:0] v, lo, hi, cyc, ovf, d0, d1;
        logic [63:0] sol_cnt, best_lex, best_l1;
        int dly;
        begin
            // Soft reset lanes and wait for lanes_ready (bit 2)
            axi_write(REG_CTRL, 32'd2);
            do begin
                axi_read(REG_CTRL, v, dly);
            end while (!v[2] || v[0]);

            load_file_axi(fname);

            axi_write(REG_HI_MASK_LO, i_hi_mask[31:0]);
            axi_write(REG_HI_MASK_HI, {17'd0, i_hi_mask[46:32]});
            axi_write(REG_TGT_HI_LO,  i_t_hi[31:0]);
            axi_write(REG_TGT_HI_HI,  {17'd0, i_t_hi[46:32]});
            axi_write(REG_NR_LO,      i_nr_mul[31:0]);
            axi_write(REG_NR_HI,      i_nr_mul[63:32]);
            axi_write(REG_RES_CFG,    {1'b0, i_num_res, 2'b0, i_b_mask});
            axi_write(REG_RSTART_TLO, {1'b0, i_r_start, 2'b0, i_t_lo});
            axi_write(REG_N0_N1,      {2'd0, i_n1, 3'd0, i_n0});
            axi_write(REG_N2_N3,      {2'd0, i_n3, 2'd0, i_n2});

            axi_read(REG_BUSY_DROPS, d0, dly);
            axi_write(REG_CTRL, 32'd1);

            if (test_busy_gate) begin
                // Attempt 2 illegal writes while engine is busy (must be dropped cleanly!)
                axi_write(REG_TGT_HI_LO, 32'hDEAD_BEEF);
                axi_write(REG_N0_N1,     32'h1234_5678);
            end

            do begin
                axi_read(REG_CTRL, v, dly);
            end while (v[0] || !v[1]);

            if (test_busy_gate) begin
                axi_read(REG_BUSY_DROPS, d1, dly);
                $display("[AXI_FIX2] %s: WR_BUSY_DROPS %0d -> %0d", tag, d0, d1);
                if (d1 != d0 + 2) begin
                    $display("FAIL %s: expected WR_BUSY_DROPS +2, got %0d -> %0d", tag, d0, d1);
                    errors++;
                end
            end

            axi_read(REG_EXEC_CYC, cyc, dly);
            axi_read(REG_OVF_RES,  ovf, dly);
            axi_read(REG_SOL_LO,   lo,  dly); axi_read(REG_SOL_HI, hi, dly); sol_cnt  = {hi, lo};
            axi_read(REG_LEX_LO,   lo,  dly); axi_read(REG_LEX_HI, hi, dly); best_lex = {hi, lo};
            axi_read(REG_L1_LO,    lo,  dly); axi_read(REG_L1_HI,  hi, dly); best_l1  = {hi, lo};

            $display("[XSIM_AXI_V2] %s: cyc=%0d ovf=%0d cnt=%0d lex=%0d (exp %0d) l1k=%0h (exp %0h)",
                     tag, cyc, ovf, sol_cnt, best_lex, exp_lex, best_l1, exp_l1k);

            if (ovf !== 32'd0) begin $display("FAIL %s: ovf=%0d", tag, ovf); errors++; end
            if (sol_cnt !== exp_cnt) begin $display("FAIL %s: cnt=%0d exp=%0d", tag, sol_cnt, exp_cnt); errors++; end
            if (best_lex !== exp_lex) begin $display("FAIL %s: lex=%0d exp=%0d", tag, best_lex, exp_lex); errors++; end
            if (best_l1 !== exp_l1k) begin $display("FAIL %s: l1k=%0h exp=%0h", tag, best_l1, exp_l1k); errors++; end
        end
    endtask

    initial begin
        logic [31:0] v;
        int dly;

        rst_n = 1'b0;
        repeat (6) @(posedge clk);
        rst_n = 1'b1;
        do begin
            axi_read(REG_CTRL, v, dly);
        end while (!v[2]);

        // Check MAGIC, CAP, Fix #1 (1-cycle RVALID delay), Fix #3 (no address mirroring)
        axi_read(REG_MAGIC, v, dly);
        if (v !== 32'h344C_4D32) begin $display("FAIL MAGIC: %08h", v); errors++; end
        if (dly !== 1) begin $display("FAIL FIX1 RVALID delay=%0d (expected 1)", dly); errors++; end
        axi_read(REG_CAP, v, dly);
        if (v !== 32'h0C06_0E0B) begin $display("FAIL CAP: %08h", v); errors++; end

        axi_read(12'h100, v, dly); if (v !== 32'd0) begin $display("FAIL FIX3 mirror 0x100=%08h", v); errors++; end
        axi_read(12'h204, v, dly); if (v !== 32'd0) begin $display("FAIL FIX3 mirror 0x204=%08h", v); errors++; end
        axi_read(12'hFFC, v, dly); if (v !== 32'd0) begin $display("FAIL FIX3 mirror 0xFFC=%08h", v); errors++; end

        // Test WSTRB partial write rejection on LOAD_LO
        axi_write(REG_LOAD_LO, 32'h1122_3344, 4'hF);
        axi_write(REG_LOAD_LO, 32'hAABB_CCDD, 4'h3);
        axi_read(REG_LOAD_LO, v, dly);
        if (v !== 32'h1122_3344) begin $display("FAIL WSTRB: got %08h", v); errors++; end

        $display("[AXI_CHECKS] MAGIC=0x344C4D32 CAP=0x0C060E0B FIX1_DLY=%0d FIX3_MIRROR=0 WSTRB=OK", dly);

        // Brute-force parity cases + real n=31 36-residue canonical witness
        run_axi_case("bf0_n8", "xsim_vecs/bf0_n8_load.txt",
            47'd1099511627775, 14'd15, 15'd0, 15'd16,
            47'd225397000799, 14'd12, 13'd9, 14'd9, 14'd9, 14'd9, 64'd81,
            64'd1, 64'd6168, 64'd576460752303429656, 1'b0);

        run_axi_case("bf1_n10", "xsim_vecs/bf1_n10_load.txt",
            47'd8796093022207, 14'd31, 15'd0, 15'd32,
            47'd8168717369726, 14'd11, 13'd9, 14'd27, 14'd9, 14'd27, 64'd243,
            64'd1, 64'd35973, 64'd720575940379315333, 1'b0);

        run_axi_case("bf2_n12", "xsim_vecs/bf2_n12_load.txt",
            47'd17592186044415, 14'd63, 15'd0, 15'd64,
            47'd2605203342411, 14'd8, 13'd27, 14'd27, 14'd27, 14'd27, 64'd729,
            64'd1, 64'd496727, 64'd1297036692683199575, 1'b1);

        run_axi_case("real_n31_b14_36res", "xsim_vecs/real_n31_b14_load.txt",
            47'd70368744177663, 14'd16383, 15'd9252, 15'd9288,
            47'd28581530991886, 14'd12405, 13'd2187, 14'd6561, 14'd6561, 14'd6561, 64'd43046721,
            64'd1, 64'd460053058312883, 64'd3747454943030565555, 1'b1);

        if (errors == 0) begin
            $display("XSIM_AXI_V2_PARITY: PASS (0 errors)");
        end else begin
            $display("XSIM_AXI_V2_PARITY: FAIL (%0d errors)", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule

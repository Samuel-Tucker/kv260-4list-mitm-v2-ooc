`timescale 1ns / 1ps

// Self-checking Vivado xsim testbench for `kv260_4list_engine_v2` (12-Lane GQ-SS + 4-Way Bitmap Skip)
// Tests:
//   1. bf0_n8  (3^8  = 6,561 states, B=4, 16 residues across 12 lanes) -> exact brute-force match
//   2. bf1_n10 (3^10 = 59,049 states, B=5, 32 residues across 12 lanes) -> exact brute-force match
//   3. bf2_n12 (3^12 = 531,441 states, B=6, 64 residues across 12 lanes) -> exact brute-force match
//   4. REAL canonical seed=42 n=31 (3^31 = 617.7T states, B=14, split=7+8+8+8):
//      Runs 36 residues [9252..9288) (3 full residues/lane across all 12 lanes, containing r_win=9263),
//      verifies bit-exact canonical witness `key_lex = 460053058312883`, `ovf = 0`,
//      and reports exact measured RTL `exec_cycles` per 36-residue slice!
module tb_kv260_4list_v2_xsim;
    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        start_solve = 1'b0;
    logic        soft_reset = 1'b0;
    logic [46:0] hi_mask = '0;
    logic [13:0] b_mask = '0;
    logic [14:0] r_start = '0;
    logic [14:0] num_residues = '0;
    logic [46:0] target_hi = '0;
    logic [13:0] target_lo = '0;
    logic [12:0] n0 = '0;
    logic [13:0] n1 = '0, n2 = '0, n3 = '0;
    logic [63:0] nr_mul = '0;

    logic [3:0]  load_tbl = 4'd0;
    logic [13:0] load_addr = 14'd0;
    logic [71:0] load_wdata = 72'd0;

    logic        busy, done, lanes_ready;
    logic [63:0] total_sol_count, global_best_lex, global_best_l1;
    logic [31:0] total_ovf_residues, exec_cycles;

    always #2.5 clk = ~clk; // 200 MHz

    kv260_4list_engine_v2 #(.NUM_CLUSTERS(6)) dut (
        .clk                (clk),
        .rst_n              (rst_n),
        .start_solve        (start_solve),
        .soft_reset         (soft_reset),
        .hi_mask            (hi_mask),
        .b_mask             (b_mask),
        .r_start            (r_start),
        .num_residues       (num_residues),
        .target_hi          (target_hi),
        .target_lo          (target_lo),
        .n0                 (n0),
        .n1                 (n1),
        .n2                 (n2),
        .n3                 (n3),
        .nr_mul             (nr_mul),
        .load_tbl           (load_tbl),
        .load_addr          (load_addr),
        .load_wdata         (load_wdata),
        .busy               (busy),
        .done               (done),
        .lanes_ready        (lanes_ready),
        .total_sol_count    (total_sol_count),
        .global_best_lex    (global_best_lex),
        .global_best_l1     (global_best_l1),
        .total_ovf_residues (total_ovf_residues),
        .exec_cycles        (exec_cycles)
    );

    int errors = 0;

    task automatic do_soft_reset();
        begin
            @(posedge clk);
            soft_reset <= 1'b1;
            @(posedge clk);
            soft_reset <= 1'b0;
            repeat (10) @(posedge clk);
            while (!lanes_ready) @(posedge clk);
        end
    endtask

    task automatic load_file(input string fname);
        int fd, rc;
        int tbl_i, addr_i;
        logic [71:0] data_v;
        begin
            fd = $fopen(fname, "r");
            if (fd == 0) begin
                $display("FATAL: cannot open %s", fname);
                $fatal(1);
            end
            while (!$feof(fd)) begin
                rc = $fscanf(fd, "%x %x %x\n", tbl_i, addr_i, data_v);
                if (rc == 3) begin
                    @(posedge clk);
                    load_tbl   <= tbl_i[3:0];
                    load_addr  <= addr_i[13:0];
                    load_wdata <= data_v;
                end
            end
            @(posedge clk);
            load_tbl <= 4'd0;
            @(posedge clk);
            $fclose(fd);
        end
    endtask

    task automatic run_and_check(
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
        input logic        check_exact_cnt
    );
        begin
            do_soft_reset();
            load_file(fname);
            hi_mask      <= i_hi_mask;
            b_mask       <= i_b_mask;
            r_start      <= i_r_start;
            num_residues <= i_num_res;
            target_hi    <= i_t_hi;
            target_lo    <= i_t_lo;
            n0           <= i_n0;
            n1           <= i_n1;
            n2           <= i_n2;
            n3           <= i_n3;
            nr_mul       <= i_nr_mul;
            @(posedge clk);
            start_solve  <= 1'b1;
            @(posedge clk);
            start_solve  <= 1'b0;
            while (!done) @(posedge clk);
            @(posedge clk);

            $display("[XSIM_V2] %s: cyc=%0d ovf=%0d cnt=%0d lex=%0d (exp %0d) l1k=%0h (exp %0h)",
                     tag, exec_cycles, total_ovf_residues, total_sol_count,
                     global_best_lex, exp_lex, global_best_l1, exp_l1k);

            if (total_ovf_residues !== 32'd0) begin
                $display("FAIL %s: ovf=%0d", tag, total_ovf_residues);
                errors++;
            end
            if (check_exact_cnt && (total_sol_count !== exp_cnt)) begin
                $display("FAIL %s: cnt=%0d exp=%0d", tag, total_sol_count, exp_cnt);
                errors++;
            end
            if (!check_exact_cnt && (total_sol_count < exp_cnt)) begin
                $display("FAIL %s: cnt=%0d < exp_min=%0d", tag, total_sol_count, exp_cnt);
                errors++;
            end
            if (global_best_lex !== exp_lex) begin
                $display("FAIL %s: lex=%0d exp=%0d", tag, global_best_lex, exp_lex);
                errors++;
            end
            if (global_best_l1 !== exp_l1k) begin
                $display("FAIL %s: l1k=%0h exp=%0h", tag, global_best_l1, exp_l1k);
                errors++;
            end
        end
    endtask

    initial begin
        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        while (!lanes_ready) @(posedge clk);
        $display("[XSIM_V2] Reset epoch flush complete across all 12 lanes!");

        // 1. bf0_n8
        run_and_check("bf0_n8", "xsim_vecs/bf0_n8_load.txt",
            47'd1099511627775, 14'd15, 15'd0, 15'd16,
            47'd225397000799, 14'd12, 13'd9, 14'd9, 14'd9, 14'd9, 64'd81,
            64'd1, 64'd6168, 64'd576460752303429656, 1'b1);

        // 2. bf1_n10
        run_and_check("bf1_n10", "xsim_vecs/bf1_n10_load.txt",
            47'd8796093022207, 14'd31, 15'd0, 15'd32,
            47'd8168717369726, 14'd11, 13'd9, 14'd27, 14'd9, 14'd27, 64'd243,
            64'd1, 64'd35973, 64'd720575940379315333, 1'b1);

        // 3. bf2_n12
        run_and_check("bf2_n12", "xsim_vecs/bf2_n12_load.txt",
            47'd17592186044415, 14'd63, 15'd0, 15'd64,
            47'd2605203342411, 14'd8, 13'd27, 14'd27, 14'd27, 14'd27, 64'd729,
            64'd1, 64'd496727, 64'd1297036692683199575, 1'b1);

        // 4. REAL canonical seed=42 n=31 (B=14, 36 residues [9252..9288) = 3/lane across all 12 lanes!)
        run_and_check("real_n31_b14_36res", "xsim_vecs/real_n31_b14_load.txt",
            47'd70368744177663, 14'd16383, 15'd9252, 15'd9288,
            47'd28581530991886, 14'd12405, 13'd2187, 14'd6561, 14'd6561, 14'd6561, 64'd43046721,
            64'd1, 64'd460053058312883, 64'd3747454943030565555, 1'b0);

        if (errors == 0) begin
            $display("XSIM_4LIST_MITM_V2_PARITY: PASS (0 errors)");
        end else begin
            $display("XSIM_4LIST_MITM_V2_PARITY: FAIL (%0d errors)", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule

// -----------------------------------------------------------------------------
// tb_rf_seed : seed_i checks for cve2_register_file_shuffle_b3 (simulation only)
//   T1 reproducible : same seed_i -> identical pos/key/mem every cycle (2 DUTs in
//                     lockstep), and seed_i is sampled only once after reset
//                     (DUT b gets a random seed_i after the load cycle)
//   T2 distinct     : NSEED random seeds -> initial permutation and key all differ
//   T3 seed 0       : seed_i = 0 behaves exactly like seed_i = 1
//   T4 functional   : reads == reference model, new random seed at every reset
//   T5 rekey        : (XorMask only) without reset, every reshuffle loads a new key
//                     equal to lfsr_q at key_load, never equal to the previous key
// Prints PASS/FAIL per test and a final summary.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_rf_seed;
  parameter int ND    = 8;
  parameter bit XM    = 1'b1;
  parameter int PER   = 64;
  parameter int NSEED = 200;

  localparam int NumPhys = 31 + ND;

  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;

  logic [31:0] seed_a, seed_b;
  logic [4:0]  ra, rb, wa;
  logic [31:0] wd;
  logic        we, idle;
  logic [31:0] rda_a, rdb_a, rda_b, rdb_b;
  logic        rdy_a, hold_a, rdy_b, hold_b;

  cve2_register_file_shuffle_b3 #(.NumDummy(ND), .XorMask(XM), .ReshufflePeriod(PER)) dut_a (
    .clk_i(clk), .rst_ni(rst_n), .test_en_i(1'b0), .seed_i(seed_a),
    .raddr_a_i(ra), .rdata_a_o(rda_a), .raddr_b_i(rb), .rdata_b_o(rdb_a),
    .waddr_a_i(wa), .wdata_a_i(wd), .we_a_i(we),
    .core_idle_i(idle), .rf_ready_o(rdy_a), .rf_hold_o(hold_a));
  cve2_register_file_shuffle_b3 #(.NumDummy(ND), .XorMask(XM), .ReshufflePeriod(PER)) dut_b (
    .clk_i(clk), .rst_ni(rst_n), .test_en_i(1'b0), .seed_i(seed_b),
    .raddr_a_i(ra), .rdata_a_o(rda_b), .raddr_b_i(rb), .rdata_b_o(rdb_b),
    .waddr_a_i(wa), .wdata_a_i(wd), .we_a_i(we),
    .core_idle_i(idle), .rf_ready_o(rdy_b), .rf_hold_o(hold_b));

  // key register of dut_a (exists only with XorMask)
  logic [31:0] key_a;
  if (XM) begin : g_key
    assign key_a = dut_a.u_mem.g_xor.u_xor.key_q;
  end else begin : g_nokey
    assign key_a = '0;
  end

  int errs[5] = '{0, 0, 0, 0, 0};

  // ---- helpers ----
  task automatic do_reset(input logic [31:0] sa, input logic [31:0] sb);
    rst_n = 0; seed_a = sa; seed_b = sb;
    repeat (2) @(negedge clk);
    rst_n = 1;
  endtask

  task automatic drive_random();
    ra = $urandom; rb = $urandom; wa = $urandom; wd = $urandom;
    we = $urandom_range(0, 1); idle = ($urandom_range(0, 3) != 0);
  endtask

  function automatic bit same_state();
    return (dut_a.u_perm.pos_q   === dut_b.u_perm.pos_q)  &&
           (dut_a.u_perm.lfsr_q  === dut_b.u_perm.lfsr_q) &&
           (dut_a.u_mem.mem_q    === dut_b.u_mem.mem_q)   &&
           ({rda_a, rdb_a, rdy_a, hold_a} === {rda_b, rdb_b, rdy_b, hold_b});
  endfunction

  // initial permutation + key, read once the first init is over
  function automatic logic [NumPhys*6+31:0] snapshot();
    logic [31:0] key;
    key = XM ? dut_a.u_mem.mem_q[dut_a.u_perm.pos_q[0]] : 32'h0;  // x1 = 0 -> stored word = key
    return {dut_a.u_perm.pos_q, key};
  endfunction

  // ---- reference model for T4 ----
  logic [31:0] model [32];

  initial begin
    logic [NumPhys*6+31:0] snaps [$];
    int dup;
    we = 0; ra = 0; rb = 0; wa = 0; wd = 0; idle = 1;

    // ---------------- T1: reproducible, seed sampled once ----------------
    for (int r = 0; r < 20; r++) begin
      logic [31:0] s = $urandom;
      do_reset(s, s);
      @(negedge clk);                     // load cycle (seed_pend_q = 1) done
      for (int c = 0; c < 3000; c++) begin
        seed_b = $urandom;                // must be ignored after the load cycle
        drive_random(); #1;
        if (!same_state()) begin
          if (errs[0] < 3) $display("T1 mismatch: seed %h cycle %0d", s, c);
          errs[0]++;
        end
        @(negedge clk);
      end
    end
    $display("[T1] same seed reproducible, seed_i sampled once : %s (%0d err)", errs[0] ? "FAIL" : "PASS", errs[0]);

    // ---------------- T2: distinct seeds -> distinct init ----------------
    we = 0; idle = 1;
    for (int k = 0; k < NSEED; k++) begin
      do_reset($urandom | 32'h1, 32'h1);
      wait (rdy_a); #1;
      snaps.push_back(snapshot());
    end
    dup = 0;
    for (int i = 0; i < snaps.size(); i++)
      for (int j = i + 1; j < snaps.size(); j++)
        if (snaps[i] == snaps[j]) dup++;
    errs[1] = dup;
    $display("[T2] %0d random seeds -> distinct permutation/key : %s (%0d duplicate pairs)", NSEED, dup ? "FAIL" : "PASS", dup);

    // ---------------- T3: seed 0 == seed 1 ----------------
    do_reset(32'h0, 32'h1);
    for (int c = 0; c < 5000; c++) begin
      drive_random(); #1;
      if (!same_state()) begin
        if (errs[2] < 3) $display("T3 mismatch at cycle %0d", c);
        errs[2]++;
      end
      @(negedge clk);
    end
    $display("[T3] seed_i = 0 behaves as seed_i = 1 : %s (%0d err)", errs[2] ? "FAIL" : "PASS", errs[2]);

    // ---------------- T4: functional, new seed at every reset ----------------
    for (int r = 0; r < 50; r++) begin
      do_reset($urandom, $urandom);
      for (int k = 0; k < 32; k++) model[k] = '0;
      for (int c = 0; c < 4000; c++) begin
        @(negedge clk);
        drive_random(); #1;
        if (rdy_a && (rda_a !== model[ra] || rdb_a !== model[rb])) begin
          if (errs[3] < 3) $display("T4 read error: reset %0d cycle %0d", r, c);
          errs[3]++;
        end
        @(posedge clk);
        if (rdy_a && we && wa != 0) model[wa] = wd;
      end
    end
    $display("[T4] functional over 50 resets with random seed_i : %s (%0d err)", errs[3] ? "FAIL" : "PASS", errs[3]);

    // ---------------- T5: new key at every reshuffle, no reset ----------------
    if (XM) begin
      logic [31:0] prev_key;
      int nkey = 0;
      do_reset($urandom, 32'h1);
      we = 0; idle = 1;
      prev_key = '0;
      while (nkey < 30) begin
        @(posedge clk);
        if (dut_a.key_load) begin
          logic [31:0] lf;
          lf = dut_a.u_perm.lfsr_q;                // value loaded at this edge
          #1;
          if (key_a !== lf || lf === prev_key) errs[4]++;
          if (nkey < 5) $display("     epoch %0d: key = %h", nkey, key_a);
          prev_key = lf; nkey++;
        end
      end
      $display("[T5] 30 reshuffles without reset -> new key = lfsr_q each time : %s (%0d err)", errs[4] ? "FAIL" : "PASS", errs[4]);
    end

    $display("*** tb_rf_seed ND=%0d XM=%0d: %s ***", ND, XM,
             (errs[0] + errs[1] + errs[2] + errs[3] + errs[4]) == 0 ? "PASS" : "FAIL");
    $finish;
  end
endmodule

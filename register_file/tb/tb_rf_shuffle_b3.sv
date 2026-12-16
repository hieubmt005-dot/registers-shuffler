// -----------------------------------------------------------------------------
// tb_rf_shuffle_b3  (Registers Shuffler, B3: B2 + periodic reshuffle)
// Self-checking unit test. The TB plays the core: it drives core_idle_i and
// must not start a new access while rf_hold_o = 1 (except on purpose in T6).
//   T1  first init: latency = (NumPhys-1) + NumDummy, write during init dropped
//   T3  write x1..x31, read back on both ports, x0
//   T4  NumReshuf reshuffles: period = ReshufflePeriod cycles, reshuffle
//       latency = 1 + 2*(NumPhys-1) + NumDummy, x1..x31 unchanged, pos is a new
//       valid permutation, dummies refreshed
//   T5  core busy during S_WAIT_IDLE: RF waits, a write in S_WAIT_IDLE lands
//   T6  write attempted during S_RESHUF is dropped
//   T2  async reset in the middle of S_RESHUF: back to reset state, re-init
//       gives the same permutation as the first init
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
`define CHECK(cond, msg) \
  if (!(cond)) begin errors++; $display("[%0t] ERROR: %s", $time, msg); end

module tb_rf_shuffle_b3 #(
  parameter int unsigned NumDummy = 8     // override: make sim B=3 ND=<n>
);
  localparam logic [31:0] LfsrSeed     = 32'hACE1_2468;
  localparam int unsigned DataWidth    = 32;
  localparam int unsigned NumArch      = 31;
  localparam int unsigned NumPhys      = NumArch + NumDummy;
  localparam int unsigned PhysAw       = $clog2(NumPhys);
  localparam int unsigned Period       = 64;                                 // small for the TB
  localparam int unsigned InitCycles   = (NumPhys - 1) + NumDummy;           // 46
  localparam int unsigned ReshufCycles = 1 + 2 * (NumPhys - 1) + NumDummy;   // 85
  localparam int unsigned NumReshuf    = 3;
  localparam int unsigned BusyCycles   = 5;                                  // T5: core busy in S_WAIT_IDLE

  logic                 clk = 1'b0, rst_n;
  logic [4:0]           raddr_a, raddr_b, waddr;
  logic [DataWidth-1:0] wdata, rdata_a, rdata_b;
  logic                 we, ready, hold, core_idle;

  logic [DataWidth-1:0]           gold [32];             // golden model, gold[0] stays 0
  logic [NumPhys-1:0][PhysAw-1:0] pos_init, pos_prev;    // permutations
  logic [DataWidth-1:0]           dummy_prev [NumDummy];
  int unsigned                    errors = 0, n, n_bad, seen [NumPhys];
  time                            t_run;
  localparam time                 ClkPeriod = 10;        // ns, must match the clock below

  always #5 clk = ~clk;

  cve2_register_file_shuffle_b3 #(
    .DataWidth (DataWidth), .NumDummy (NumDummy), .LfsrSeed (LfsrSeed),
    .ReshufflePeriod (Period)
  ) dut (
    .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0),
    .raddr_a_i (raddr_a), .rdata_a_o (rdata_a),
    .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
    .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we),
    .core_idle_i (core_idle), .rf_ready_o (ready), .rf_hold_o (hold)
  );

  // ---------------- helpers ----------------
  // count clock edges until cond becomes true, sampled 1 ns after each edge
  task automatic wait_cycles_until_ready(output int unsigned cyc);
    cyc = 0;
    while (!ready || hold) begin
      @(posedge clk); #1; cyc++;
      if (cyc > 10 * ReshufCycles) begin $display("ERROR: RF never ready"); $fatal(1); end
    end
  endtask

  // read x1..x31 on both ports and compare with the golden model
  task automatic check_all_regs(input string tag);
    n_bad = 0;
    for (int r = 1; r < 32; r++) begin
      raddr_a = 5'(r); raddr_b = 5'(r); #1;
      if (rdata_a !== gold[r] || rdata_b !== gold[r]) begin
        n_bad++;
        $display("  %s x%0d: A=%h B=%h expected %h", tag, r, rdata_a, rdata_b, gold[r]);
      end
    end
    `CHECK(n_bad == 0, $sformatf("%s %0d registers wrong", tag, n_bad))
  endtask

  // pos must be a permutation of 0..NumPhys-1
  task automatic check_perm(input string tag);
    for (int p = 0; p < NumPhys; p++) seen[p] = 0;
    for (int k = 0; k < NumPhys; k++) seen[dut.u_perm.pos_q[k]]++;
    n_bad = 0;
    for (int p = 0; p < NumPhys; p++) if (seen[p] != 1) n_bad++;
    `CHECK(n_bad == 0, $sformatf("%s pos is not a permutation (%0d bad entries)", tag, n_bad))
  endtask

  initial begin
    if ($test$plusargs("dump")) begin $dumpfile("tb_rf_shuffle_b3.vcd"); $dumpvars(0, tb_rf_shuffle_b3); end
    for (int r = 0; r < 32; r++) gold[r] = '0;

    // ===== T1: first init =====
    we = 0; raddr_a = 0; raddr_b = 0; waddr = 0; wdata = 0; core_idle = 1'b1;
    rst_n = 1'b0; repeat (3) @(negedge clk);
    we = 1; waddr = 7; wdata = 32'hDEAD_BEEF;                // must be ignored during init
    rst_n = 1'b1;
    wait_cycles_until_ready(n);
    we = 0; @(negedge clk);
    `CHECK(n == InitCycles, $sformatf("T1 init latency %0d, expected %0d", n, InitCycles))
    raddr_a = 7; raddr_b = 7; #1;
    `CHECK(rdata_a === '0 && rdata_b === '0, "T1 write during init reached x7")
    pos_init = dut.u_perm.pos_q;
    check_perm("T1");
    $display("T1 done: init latency = %0d cycles", n);

    // ===== T3: write x1..x31 (fits inside the first period), read back, x0 =====
    for (int r = 1; r < 32; r++) begin
      we = 1; waddr = 5'(r); wdata = 32'hA5A5_0000 | 32'(r); @(negedge clk); gold[r] = wdata;
    end
    we = 0;
    check_all_regs("T3");
    we = 1; waddr = 0; wdata = 32'hFFFF_FFFF; @(negedge clk); we = 0;   // x0: write dropped
    raddr_a = 0; raddr_b = 0; #1;
    `CHECK(rdata_a === '0 && rdata_b === '0, "T3 x0 not zero")
    $display("T3 done");

    // ===== T4 / T5 / T6: NumReshuf reshuffles =====
    for (int s = 0; s < NumReshuf; s++) begin
      pos_prev = dut.u_perm.pos_q;
      for (int k = 0; k < NumDummy; k++) dummy_prev[k] = dut.u_mem.mem_q[pos_prev[NumArch + k]];

      // wait for the reshuffle request (hold rises when S_RUN ends)
      while (!hold) @(negedge clk);

      // T5: core still busy for BusyCycles cycles, RF must wait in S_WAIT_IDLE
      core_idle = 1'b0;
      repeat (BusyCycles) begin
        @(posedge clk); #1;
        `CHECK(dut.u_ctrl.state_q == 3'd3, "T5 RF left S_WAIT_IDLE while core busy")
      end
      // the unfinished instruction writes back during S_WAIT_IDLE
      @(negedge clk);
      we = 1; waddr = 5'd5; wdata = 32'hC0DE_0000 | 32'(s); @(negedge clk); gold[5] = wdata; we = 0;
      core_idle = 1'b1;                                      // core idle from here

      // T6: a write while reshuffling must be dropped
      while (dut.u_ctrl.state_q != 3'd4) @(negedge clk);
      repeat (10) @(negedge clk);
      we = 1; waddr = 5'd9; wdata = 32'hBAD0_BAD0; @(negedge clk); we = 0;

      // reshuffle + refill
      n = 0;
      while (hold) begin
        @(posedge clk); #1; n++;
        if (n > 10 * ReshufCycles) begin $display("ERROR: reshuffle never ends"); $fatal(1); end
      end
      t_run = $time;                                         // 1 ns after the edge that entered S_RUN
      @(negedge clk);
      check_all_regs($sformatf("T4[%0d]", s));
      check_perm($sformatf("T4[%0d]", s));
      `CHECK(dut.u_perm.pos_q != pos_prev, $sformatf("T4[%0d] pos unchanged", s))
      n_bad = 0;
      for (int k = 0; k < NumDummy; k++)
        if (dut.u_mem.mem_q[dut.u_perm.pos_q[NumArch + k]] == dummy_prev[k]) n_bad++;
      `CHECK(n_bad < NumDummy, $sformatf("T4[%0d] no dummy refreshed", s))
      $display("T4[%0d] done: reshuffle + refill = %0d cycles after the hold (incl. T6 wait)", s, n);

      // T4: period of S_RUN, measured by time (the checks above use #1 delays)
      while (!hold) begin @(posedge clk); #1; end
      n = int'(($time - t_run) / ClkPeriod);
      `CHECK(n == Period, $sformatf("T4[%0d] period %0d, expected %0d", s, n, Period))
      if (s == NumReshuf - 1) $display("T4 period measured = %0d cycles", n);
    end

    // ===== T2: async reset in the middle of S_RESHUF =====
    core_idle = 1'b1;
    while (dut.u_ctrl.state_q != 3'd4) @(negedge clk);
    repeat (20) @(negedge clk);
    rst_n = 1'b0; #1;
    `CHECK(dut.u_ctrl.state_q == 3'd0, "T2 state_q not reset")
    `CHECK(dut.u_perm.lfsr_q == LfsrSeed, "T2 lfsr_q not reset")
    `CHECK(ready === 1'b0 && hold === 1'b1, "T2 ready/hold wrong during reset")
    n_bad = 0;
    for (int k = 0; k < NumPhys; k++)
      if (dut.u_perm.pos_q[k] != PhysAw'(k) || dut.u_mem.mem_q[k] != '0) n_bad++;
    `CHECK(n_bad == 0, $sformatf("T2 %0d entries not reset", n_bad))
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    wait_cycles_until_ready(n);
    @(negedge clk);
    `CHECK(n == InitCycles, $sformatf("T2 re-init latency %0d", n))
    `CHECK(dut.u_perm.pos_q == pos_init, "T2 permutation after re-init differs from the first init")
    for (int r = 0; r < 32; r++) gold[r] = '0;
    check_all_regs("T2");
    $display("T2 done");

    if (errors == 0) $display("\n*** PASS ***\n");
    else             $display("\n*** FAIL: %0d errors ***\n", errors);
    $finish;
  end

  initial begin #10ms; $display("ERROR: timeout"); $fatal(1); end

endmodule

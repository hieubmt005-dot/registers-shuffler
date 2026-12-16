`timescale 1ns/1ps
`define CHECK(cond, msg) \
  if (!(cond)) begin errors++; $display("[%0t] ERROR: %s", $time, msg); end
`define RELEASE_AND_WAIT_READY \
  rst_n = 1'b1; init_cyc = 0; \
  while (!ready) begin \
    @(posedge clk); #1; init_cyc++; \
    if (init_cyc > 10 * InitCycles) begin $display("ERROR: rf_ready_o =0"); $fatal(1); end \
  end
module tb_rf_shuffle_b2 #(
  parameter int unsigned NumDummy = 8     // override: make sim B=2 ND=<n>
);
  localparam logic [31:0] LfsrSeed   = 32'hACE1_2468;
  localparam int unsigned DataWidth  = 32;
  localparam int unsigned NumArch    = 31;
  localparam int unsigned NumPhys    = NumArch + NumDummy;
  localparam int unsigned PhysAw     = $clog2(NumPhys);
  localparam int unsigned InitCycles = (NumPhys - 1) + NumDummy;

  logic                 clk = 1'b0, rst_n;
  logic [4:0]           raddr_a, raddr_b, waddr;
  logic [DataWidth-1:0] wdata, rdata_a, rdata_b;
  logic                 we, ready;

  logic [DataWidth-1:0]           gold [32];             // golden model, gold[0] stays 0
  logic [NumPhys-1:0][PhysAw-1:0] pos;                   // permutation after the first init
  logic [DataWidth-1:0]           dummy_ref [NumDummy];  // dummy values after the first init
  int unsigned                    errors = 0, init_cyc, n_bad;

  always #5 clk = ~clk;

  cve2_register_file_shuffle_b2 #(
    .DataWidth (DataWidth), .NumDummy (NumDummy), .LfsrSeed (LfsrSeed)
  ) dut (
    .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0),
    .raddr_a_i (raddr_a), .rdata_a_o (rdata_a),
    .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
    .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we),
    .rf_ready_o (ready)
  );

  initial begin
    if ($test$plusargs("dump")) begin $dumpfile("tb_rf_shuffle.vcd"); $dumpvars(0, tb_rf_shuffle); end
    for (int r = 0; r < 32; r++) gold[r] = '0;

    //T1
    we = 0; raddr_a = 0; raddr_b = 0; waddr = 0; wdata = 0;
    rst_n = 1'b0; repeat (3) @(negedge clk);
    we = 1; waddr = 7; wdata = 32'hDEAD_BEEF;               // must be ignored during init
    `RELEASE_AND_WAIT_READY
    we = 0; @(negedge clk);
    `CHECK(init_cyc == InitCycles, $sformatf("T1 init latency %0d, expected %0d", init_cyc, InitCycles))
    raddr_a = 7; raddr_b = 7; #1;
    `CHECK(rdata_a === '0 && rdata_b === '0, "T1 write during init reached x7")
    $display("T1 done: init latency = %0d cycles", init_cyc);

    pos = dut.u_perm.pos_q;                                  // snapshot for T2 and T3
    for (int k = 0; k < NumDummy; k++) dummy_ref[k] = dut.u_mem.mem_q[pos[NumArch + k]];
    $display("reg\tphys\tmem");
    for (int k = 0; k < NumPhys; k++)
      $display("%s%0d\t%0d\t%h", (k < NumArch) ? "x" : "d", (k < NumArch) ? k + 1 : k - NumArch,
               pos[k], dut.u_mem.mem_q[pos[k]]);

    // ===== T2: reset in the middle of S_FILL =====
    rst_n = 1'b0; repeat (2) @(negedge clk); rst_n = 1'b1;
    repeat ((NumPhys - 1) + NumDummy / 2) @(posedge clk); #2; // half way through S_FILL
    `CHECK(dut.u_ctrl.state_q == 2'b01, "T2 stuck at S_FILL")

    rst_n = 1'b0; #1;                                        // async: no clock edge needed
    `CHECK(dut.u_ctrl.state_q == 2'b00, "T2 state_q not reset")
    `CHECK(dut.u_ctrl.cnt_q == PhysAw'(NumPhys - 1), "T2 cnt_q not reset")
    `CHECK(dut.u_perm.lfsr_q == LfsrSeed, "T2 lfsr_q not reset")
    `CHECK(ready === 1'b0, "T2 rf_ready_o high during reset")
    n_bad = 0;
    for (int k = 0; k < NumPhys; k++)
      if (dut.u_perm.pos_q[k] != PhysAw'(k) || dut.u_mem.mem_q[k] != '0) n_bad++;
    `CHECK(n_bad == 0, $sformatf("T2 %0d not reset ", n_bad))

    repeat (3) @(negedge clk);
    `RELEASE_AND_WAIT_READY
    @(negedge clk);
    `CHECK(init_cyc == InitCycles, $sformatf("T2 re-init latency %0d", init_cyc))
    `CHECK(dut.u_perm.pos_q == pos, "errors")
    n_bad = 0;
    for (int k = 0; k < NumDummy; k++) if (dut.u_mem.mem_q[pos[NumArch + k]] != dummy_ref[k]) n_bad++;
    for (int r = 1; r <= NumArch; r++) begin
      raddr_a = 5'(r); raddr_b = 5'(r); #1;
      if (rdata_a !== '0 || rdata_b !== '0) n_bad++;
    end
    `CHECK(n_bad == 0, $sformatf("T2 %0d dummies/registers wrong after re-init", n_bad))
    $display("T2 done: re-init latency = %0d cycles", init_cyc);

    // ===== T3: write x1..x31, read back, x0, read-during-write =====
    for (int r = 1; r < 32; r++) begin
      we = 1; waddr = 5'(r); wdata = 32'(r); @(negedge clk); gold[r] = wdata;
    end
    we = 0;

    $display("reg\tphys\tport A\t\tport B\t\texpected");
    for (int r = 1; r < 32; r++) begin
      raddr_a = 5'(r); raddr_b = 5'(r); #1;
      $display("x%0d\t%0d\t%h\t%h\t%h", r, pos[r - 1], rdata_a, rdata_b, gold[r]);
      `CHECK(rdata_a === gold[r] && rdata_b === gold[r], $sformatf("T3 read x%0d", r))
      `CHECK(dut.u_mem.mem_q[pos[r - 1]] === gold[r], $sformatf("T3 x%0d not at entry %0d", r, pos[r - 1]))
    end

    we = 1; waddr = 0; wdata = 32'hFFFF_FFFF; @(negedge clk); we = 0;   // x0: write dropped
    raddr_a = 0; raddr_b = 0; #1;
    `CHECK(rdata_a === '0 && rdata_b === '0, "T3 x0 not zero")

    we = 1; waddr = 5; wdata = 32'hBEEF_0005; raddr_a = 5; #1;         // read-during-write
    `CHECK(rdata_a === gold[5], "  not return  old value")
    @(negedge clk); we = 0; gold[5] = 32'hBEEF_0005; #1;
    `CHECK(rdata_a === gold[5], "errors")
    $display("T3 done");

    if (errors == 0) $display("\n*** PASS ***\n");
    else             $display("\n*** FAIL: %0d errors ***\n", errors);
    $finish;
  end

  initial begin #10ms; $display("ERROR: timeout"); $fatal(1); end

endmodule

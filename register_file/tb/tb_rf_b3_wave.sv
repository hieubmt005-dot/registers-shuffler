// tb_rf_b3_wave.sv — small TB to watch one B3 reshuffle in the waveform.
// Writes x3 = 10, lets one reshuffle run, reads x3 back.
// Only TB-level signals are dumped, so GTKWave shows a short, clean list.
`timescale 1ns/1ps

module tb_rf_b3_wave;
  localparam int unsigned NumDummy = 16;
  localparam int unsigned NumArch  = 31;
  localparam int unsigned NumPhys  = NumArch + NumDummy;   // 47
  localparam int unsigned PhysAw   = $clog2(NumPhys);      // 6
  localparam int unsigned Period   = 16;                   // short, so the reshuffle comes soon

  // ---------------- DUT ----------------
  logic        clk = 1'b0, rst_n;
  logic [4:0]  raddr_a, raddr_b, waddr;
  logic [31:0] wdata, rdata_a, rdata_b;
  logic        we, core_idle, ready, hold;

  always #5 clk = ~clk;                                    // 10 ns clock

  cve2_register_file_shuffle_b3 #(
    .NumDummy (NumDummy), .ReshufflePeriod (Period)
  ) dut (
    .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0),
    .raddr_a_i (raddr_a), .rdata_a_o (rdata_a),
    .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
    .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we),
    .core_idle_i (core_idle), .rf_ready_o (ready), .rf_hold_o (hold)
  );

  // ---------------- signals to watch (short names) ----------------
  logic [2:0]        state;     // 0 SHUFFLE, 1 FILL, 2 RUN, 3 WAIT_IDLE, 4 RESHUF
  logic              phase;     // 0 = phase a, 1 = phase b
  logic [PhysAw-1:0] i_idx;     // i (cnt)
  logic [PhysAw-1:0] j_idx;     // j = rand_below(lfsr, i+1)
  logic              step;      // 1 = pos / lfsr / i update at this edge (phase b)
  logic [PhysAw-1:0] ent_a;     // a = pos[i]
  logic [PhysAw-1:0] ent_b;     // b = pos[j]
  logic              wr_en;     // array write enable
  logic [PhysAw-1:0] wr_addr;   // entry being written
  logic [31:0]       wr_data;   // value being written
  logic [31:0]       tmp;       // tmp_q
  logic [PhysAw-1:0] x3_phys;   // pos[2]  (x3 has id 2)
  logic [31:0]       x3_val;    // mem[pos[2]]

  assign state   = dut.u_ctrl.state_q;
  assign phase   = dut.u_ctrl.phase_q;
  assign i_idx   = dut.u_ctrl.cnt_q;
  assign j_idx   = dut.u_perm.j;
  assign step    = dut.u_perm.step;
  assign ent_a   = dut.u_perm.swap_a_o;
  assign ent_b   = dut.u_perm.swap_b_o;
  assign wr_en   = dut.u_mem.we_any;
  assign wr_addr = dut.u_mem.wr_addr;
  assign wr_data = dut.u_mem.wr_data;
  assign tmp     = dut.u_mem.tmp_q;
  assign x3_phys = dut.u_perm.pos_q[2];
  assign x3_val  = dut.u_mem.mem_q[x3_phys];

  // ---------------- log every step that moves x3 ----------------
  // At the end of phase b: i == 2 -> x3 moves a -> b ; j == 2 -> x3 moves b -> a
  always @(posedge clk) begin
    if (state == 3'd4 && step && (i_idx == 2 || j_idx == 2))
      $display("[%0t] step i=%0d j=%0d : x3 moves entry %0d -> %0d (tmp=%h)",
               $time, i_idx, j_idx,
               (i_idx == 2) ? ent_a : ent_b,
               (i_idx == 2) ? ent_b : ent_a, tmp);
  end

  // ---------------- stimulus ----------------
  initial begin
    $dumpfile("tb_rf_b3_wave.vcd");
    $dumpvars(1, tb_rf_b3_wave);                 // level 1: TB signals only, not the whole DUT

    we = 0; waddr = 0; wdata = 0; raddr_a = 0; raddr_b = 0;
    core_idle = 1'b1;                            // core always idle: reshuffle starts at once
    rst_n = 1'b0; repeat (3) @(negedge clk); rst_n = 1'b1;

    while (!ready) @(negedge clk);               // wait for the first init
    we = 1; waddr = 5'd3; wdata = 32'd10;        // x3 = 10
    @(negedge clk); we = 0;
    $display("[%0t] x3 = %0d at entry %0d", $time, x3_val, x3_phys);

    while (!hold) @(negedge clk);                // S_RUN ends -> reshuffle requested
    $display("[%0t] reshuffle starts", $time);
    while (hold)  @(negedge clk);                // back in S_RUN
    $display("[%0t] reshuffle done, x3 now at entry %0d", $time, x3_phys);

    raddr_a = 5'd3; raddr_b = 5'd3; #1;          // read x3 through both ports
    if (rdata_a === 32'd10 && rdata_b === 32'd10) $display("\n*** PASS: x3 = %0d ***\n", rdata_a);
    else $display("\n*** FAIL: A=%h B=%h ***\n", rdata_a, rdata_b);
    $finish;
  end

  initial begin #100us; $display("ERROR: timeout"); $fatal(1); end
endmodule

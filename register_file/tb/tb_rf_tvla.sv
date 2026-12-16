// -----------------------------------------------------------------------------
// tb_rf_tvla  (Registers Shuffler, TVLA on simulation, B0/B1/B2/B3)
// Fixed-vs-random Welch t-test on leakage proxies computed from the stored
// words of the register array (no real power, no noise unless +sigma=).
// One trace = reset with a fresh LFSR seed on seed_i, wait for
// ready, run a short fixed "program" that handles a secret s, then idle long
// enough for B3 to reshuffle once. Group (fixed / random) is chosen at random
// per trace; s = FixedSecret in the fixed group, random in the random group.
// All other data (public values, seed) are random in both groups.
//
// Leakage models, one sample per cycle (sampled at negedge, after the update):
//   hw_all  : sum over entries of HW(mem[e])                (global, value)
//   hd_all  : sum over entries of HW(mem[e] ^ mem_prev[e])  (global, toggles)
//   hw_e[e] : HW(mem[e])                       per entry (local EM probe)
//   hd_e[e] : HW(mem[e] ^ mem_prev[e])         per entry (local EM probe)
// The t statistics are accumulated online (sum, sum of squares per group);
// the output file has one line per sample: model cycle entry t.
//
// Plusargs: +traces=<n> (default 4000)  +len=<cycles> (default 400)
//           +seed=<n>   stimulus seed    +sigma=<real> Gaussian noise (default 0)
//           +out=<file> (default tvla_t.txt)
//           +fixseed    same seed (32'hACE1_2468) in every trace
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_rf_tvla #(
  parameter int unsigned B               = 3,       // 0 = cve2_register_file_ff
  parameter int unsigned NumDummy        = 8,
  parameter int unsigned ReshufflePeriod = 128,     // B3: one reshuffle inside the window
  parameter bit          XorMask         = 1'b0,
  parameter logic [31:0] FixedSecret     = 32'hA5F0_FF3C   // HW = 20 (!= 16, so HW models can see it)
);
  localparam int unsigned DataWidth = 32;
  localparam int unsigned NumArch   = 31;
  localparam int unsigned ND        = (B <= 1) ? 0 : NumDummy;
  localparam int unsigned NP        = NumArch + ND;          // entries in the array
  localparam int unsigned MaxLen    = 1024;
  localparam int unsigned NS        = 2 + 2 * NP;            // samples per cycle

  logic                 clk = 1'b0, rst_n = 1'b0;
  logic [4:0]           raddr_a = '0, raddr_b = '0, waddr = '0;
  logic [DataWidth-1:0] wdata = '0, rdata_a, rdata_b;
  logic                 we = 1'b0, ready, hold;
  logic [31:0]          rf_seed = 32'hACE1_2468;

  always #5 clk = ~clk;

  // ---------------- DUT select + array tap ----------------
  logic [NP-1:0][DataWidth-1:0] mem;    // raw stored words, entry order

  if (B == 0) begin : g_b0
    cve2_register_file_ff #(.DataWidth (DataWidth)) dut (
      .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0),
      .raddr_a_i (raddr_a), .rdata_a_o (rdata_a), .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
      .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we)
    );
    assign ready = 1'b1;
    assign hold  = 1'b0;
    for (genvar e = 0; e < NP; e++) begin : g_tap
      assign mem[e] = dut.rf_reg_q[e + 1];
    end
  end else if (B == 1) begin : g_b1
    cve2_register_file_shuffle_b1 #(.DataWidth (DataWidth), .XorMask (XorMask)) dut (
      .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0), .seed_i (rf_seed),
      .raddr_a_i (raddr_a), .rdata_a_o (rdata_a), .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
      .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we), .rf_ready_o (ready)
    );
    assign hold = 1'b0;
    assign mem  = dut.u_mem.mem_q;
  end else if (B == 2) begin : g_b2
    cve2_register_file_shuffle_b2 #(
      .DataWidth (DataWidth), .NumDummy (NumDummy), .XorMask (XorMask)
    ) dut (
      .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0), .seed_i (rf_seed),
      .raddr_a_i (raddr_a), .rdata_a_o (rdata_a), .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
      .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we), .rf_ready_o (ready)
    );
    assign hold = 1'b0;
    assign mem  = dut.u_mem.mem_q;
  end else begin : g_b3
    cve2_register_file_shuffle_b3 #(
      .DataWidth (DataWidth), .NumDummy (NumDummy), .ReshufflePeriod (ReshufflePeriod),
      .XorMask (XorMask)
    ) dut (
      .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0), .seed_i (rf_seed),
      .raddr_a_i (raddr_a), .rdata_a_o (rdata_a), .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
      .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we),
      .core_idle_i (1'b1), .rf_ready_o (ready), .rf_hold_o (hold)
    );
    assign mem = dut.u_mem.mem_q;
  end

  // ---------------- t-test accumulators ----------------
  // index = cycle * NS + sample; sample 0 = hw_all, 1 = hd_all,
  // 2 + e = hw_e[e], 2 + NP + e = hd_e[e]
  real         s1 [2][MaxLen*NS];
  real         s2 [2][MaxLen*NS];
  int unsigned cnt[2];

  int unsigned n_traces = 4000, len = 400, seed = 1;
  real         sigma = 0.0;
  bit          fix_seed;
  string       out_file = "tvla_t.txt";

  // Gaussian noise (Box-Muller), only if sigma > 0
  function automatic real gauss();
    real u1, u2;
    u1 = (real'($urandom) + 1.0) / 4294967297.0;
    u2 = real'($urandom) / 4294967296.0;
    return $sqrt(-2.0 * $ln(u1)) * $cos(6.283185307179586 * u2);
  endfunction

  function automatic int unsigned hw32(input logic [31:0] v);
    return $countones(v);
  endfunction

  logic [NP-1:0][DataWidth-1:0] mem_prev;

  // record one cycle of samples for group g
  task automatic record(input int g, input int unsigned c);
    int unsigned base, hwa, hda, hwe, hde;
    real x;
    base = c * NS;
    hwa = 0; hda = 0;
    for (int e = 0; e < NP; e++) begin
      hwe = hw32(mem[e]);
      hde = hw32(mem[e] ^ mem_prev[e]);
      hwa += hwe;
      hda += hde;
      x = real'(hwe) + ((sigma > 0.0) ? sigma * gauss() : 0.0);
      s1[g][base + 2 + e] += x;      s2[g][base + 2 + e] += x * x;
      x = real'(hde) + ((sigma > 0.0) ? sigma * gauss() : 0.0);
      s1[g][base + 2 + NP + e] += x; s2[g][base + 2 + NP + e] += x * x;
    end
    x = real'(hwa) + ((sigma > 0.0) ? sigma * gauss() : 0.0);
    s1[g][base] += x;     s2[g][base] += x * x;
    x = real'(hda) + ((sigma > 0.0) ? sigma * gauss() : 0.0);
    s1[g][base + 1] += x; s2[g][base + 1] += x * x;
    mem_prev = mem;
  endtask

  // ---------------- program (one op per cycle, only while ready && !hold) ----
  // x5 = s ; x6 = p0 ; x7 = s ^ p0 ; x8 = p1 (read x5, x6) ; x5 = p2 (overwrite s)
  // x9 = s + p1 ; then idle
  localparam int unsigned NumOps = 6;
  logic [4:0]  op_waddr[NumOps];
  logic [31:0] op_wdata[NumOps];

  task automatic build_program(input logic [31:0] s);
    logic [31:0] p0, p1, p2;
    p0 = $urandom; p1 = $urandom; p2 = $urandom;
    op_waddr[0] = 5'd5; op_wdata[0] = s;
    op_waddr[1] = 5'd6; op_wdata[1] = p0;
    op_waddr[2] = 5'd7; op_wdata[2] = s ^ p0;
    op_waddr[3] = 5'd8; op_wdata[3] = p1;
    op_waddr[4] = 5'd5; op_wdata[4] = p2;
    op_waddr[5] = 5'd9; op_wdata[5] = s + p1;
  endtask

  // ---------------- main ----------------
  int unsigned g, op, ready_at, first_ready;
  logic [31:0] s;
  int          fd;
  real         m0, m1, v0, v1, t;

  initial begin
    void'($value$plusargs("traces=%d", n_traces));
    void'($value$plusargs("len=%d", len));
    void'($value$plusargs("seed=%d", seed));
    void'($value$plusargs("sigma=%f", sigma));
    void'($value$plusargs("out=%s", out_file));
    fix_seed = $test$plusargs("fixseed");
    if (len > MaxLen) $fatal(1, "len > MaxLen");
    void'($urandom(seed));
    $display("tb_rf_tvla: B=%0d ND=%0d XorMask=%0d Period=%0d traces=%0d len=%0d sigma=%0.2f fixseed=%0d",
             B, ND, XorMask, ReshufflePeriod, n_traces, len, sigma, fix_seed);
    cnt[0] = 0; cnt[1] = 0;
    for (int i = 0; i < MaxLen * NS; i++) begin
      s1[0][i] = 0.0; s1[1][i] = 0.0; s2[0][i] = 0.0; s2[1][i] = 0.0;
    end
    first_ready = 0;

    for (int unsigned tr = 0; tr < n_traces; tr++) begin
      g = $urandom_range(0, 1);                         // 0 = fixed, 1 = random
      s = (g == 0) ? FixedSecret : $urandom;
      build_program(s);
      if (!fix_seed) rf_seed = $urandom;               // fresh permutation / key per trace
      // reset
      we = 1'b0; waddr = '0; wdata = '0; raddr_a = '0; raddr_b = '0;
      rst_n = 1'b0;
      @(negedge clk);
      mem_prev = mem;                                   // reset state (all zero)
      rst_n = 1'b1;
      op = 0; ready_at = 0;
      for (int unsigned c = 0; c < len; c++) begin
        // drive at negedge for the next posedge
        if (ready && !hold && op < NumOps) begin
          if (op == 0) ready_at = c;
          we      = 1'b1;
          waddr   = op_waddr[op];
          wdata   = op_wdata[op];
          raddr_a = (op == 3) ? 5'd5 : 5'd0;
          raddr_b = (op == 3) ? 5'd6 : 5'd0;
          op++;
        end else begin
          we = 1'b0; raddr_a = '0; raddr_b = '0;
        end
        @(negedge clk);
        record(g, c);
      end
      if (op != NumOps) $fatal(1, "program did not finish inside len=%0d", len);
      if (tr == 0) first_ready = ready_at;
      else if (ready_at != first_ready) $fatal(1, "trace %0d: ready at %0d, expected %0d (misaligned)",
                                               tr, ready_at, first_ready);
      cnt[g]++;
    end

    // ---------------- Welch t per sample ----------------
    fd = $fopen(out_file, "w");
    $fdisplay(fd, "# B=%0d ND=%0d XM=%0d NP=%0d len=%0d n_fixed=%0d n_random=%0d prog_start=%0d sigma=%0.3f",
              B, ND, XorMask, NP, len, cnt[0], cnt[1], first_ready, sigma);
    $fdisplay(fd, "# model cycle entry t");
    for (int unsigned c = 0; c < len; c++) begin
      for (int k = 0; k < NS; k++) begin
        int unsigned i;
        string model;
        int    entry;
        i  = c * NS + k;
        m0 = s1[0][i] / cnt[0];
        m1 = s1[1][i] / cnt[1];
        v0 = s2[0][i] / cnt[0] - m0 * m0;
        v1 = s2[1][i] / cnt[1] - m1 * m1;
        if (v0 < 1e-12) v0 = 0.0;
        if (v1 < 1e-12) v1 = 0.0;
        if (v0 / cnt[0] + v1 / cnt[1] > 0.0)
          t = (m0 - m1) / $sqrt(v0 / cnt[0] + v1 / cnt[1]);
        else
          t = ((m0 - m1) > 1e-9 || (m1 - m0) > 1e-9) ? 1e9 : 0.0;   // constant but different
        if (k == 0)            begin model = "hw_all"; entry = -1; end
        else if (k == 1)       begin model = "hd_all"; entry = -1; end
        else if (k < 2 + NP)   begin model = "hw_e";   entry = k - 2; end
        else                   begin model = "hd_e";   entry = k - 2 - NP; end
        $fdisplay(fd, "%s %0d %0d %0.4f", model, c, entry, t);
      end
    end
    $fclose(fd);
    $display("tb_rf_tvla: done, fixed=%0d random=%0d, program starts at cycle %0d, t-values in %s",
             cnt[0], cnt[1], first_ready, out_file);
    $finish;
  end

endmodule

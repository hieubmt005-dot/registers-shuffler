// -----------------------------------------------------------------------------
// rf_perm_gen_b3  (Registers Shuffler, B3: B2 + periodic reshuffle)
// 32-bit Galois LFSR + rand_below + Fisher-Yates swap on the permutation table.
//   S_SHUFFLE : one swap per cycle (pos only)
//   S_RESHUF  : one swap per 2 or 4 cycles; pos and LFSR update in the last sub-phase,
//               so i, j, pos[i], pos[j] are stable during the whole step
//   S_FILL    : LFSR steps, gives the dummy values
//   S_REKEY   : LFSR frozen (its value is the new key), steps once on key_load
// j = rand_below(lfsr, i + 1) is registered (j_q): every cycle j_q gets the value
// for NEXT cycle's (lfsr, i), so j_q == rand_below(lfsr_q, idx_i) always holds and
// the multiplier (DSP) is no longer on the combinational path pos[j] -> read port.
// Seed cycle: lfsr_n = seed, so j_q is also correct for the first swap.
// The LFSR is not reset between reshuffles: every reshuffle gives a new permutation.
// -----------------------------------------------------------------------------
module rf_perm_gen_b3 #(
  parameter int unsigned NumArch  = 31,
  parameter int unsigned NumDummy = 8,
  parameter int unsigned NumPhys  = NumArch + NumDummy,
  parameter logic [31:0] LfsrSeed = 32'hACE1_2468,
  parameter int unsigned PhysAw   = $clog2(NumPhys)
) (
  input  logic                           clk_i,
  input  logic                           rst_ni,
  input  logic                           seed_ld_i,  // first cycle after reset: LFSR <= seed_i
  input  logic [31:0]                    seed_i,     // run-time seed (0 is replaced by 1)
  input  logic                           shuf_en_i,    // S_SHUFFLE
  input  logic                           mig_en_i,     // S_RESHUF
  input  logic                           mig_phase_i,  // S_RESHUF last sub-phase (step completes)
  input  logic                           fill_en_i,    // S_FILL
  input  logic                           key_load_i,   // last S_REKEY cycle
  input  logic [PhysAw-1:0]              idx_i,        // i
  input  logic [PhysAw-1:0]              idx_next_i,   // i in the next cycle (ctrl cnt_d)
  output logic [NumPhys-1:0][PhysAw-1:0] pos_o,        // logical id -> physical entry
  output logic [PhysAw-1:0]              swap_a_o,     // pos[i] (entry to move in S_RESHUF)
  output logic [PhysAw-1:0]              swap_b_o,     // pos[j]
  output logic [31:0]                    rnd_o         // current LFSR value
);

  localparam logic [31:0] LfsrMask = 32'h8020_0003;  
  localparam logic [31:0] SeedSafe = (LfsrSeed == 32'h0) ? 32'h1 : LfsrSeed;
  localparam int unsigned ProdW    = 17 + PhysAw;

  // LfsrSeed is only the reset value; the real seed is loaded from seed_i
  // one cycle later, before the first swap
  logic [31:0] seed_safe;
  assign seed_safe = (seed_i == 32'h0) ? 32'h1 : seed_i;

  // one Fisher-Yates step completes in this cycle
  logic step;
  assign step = shuf_en_i | (mig_en_i & mig_phase_i);

  // LFSR
  logic [31:0] lfsr_q, lfsr_d, lfsr_n;
  logic        lfsr_en;

  assign lfsr_d  = {1'b0, lfsr_q[31:1]} ^ (lfsr_q[0] ? LfsrMask : 32'h0);
  assign lfsr_en = step || fill_en_i || key_load_i;
  assign lfsr_n  = seed_ld_i ? seed_safe            // LFSR value in the next cycle
                 : lfsr_en   ? lfsr_d : lfsr_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      lfsr_q <= SeedSafe;
    end else begin
      lfsr_q <= lfsr_n;
    end
  end

  // rand_below: j = (lfsr[15:0] * (i + 1)) >> 16, so j in [0, i]
  function automatic logic [PhysAw-1:0] rand_below(input logic [15:0]       r,
                                                   input logic [PhysAw-1:0] i);
    logic [PhysAw:0]  bound;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [ProdW-1:0] prod;   // prod[ProdW-1] is always 0, prod[15:0] is the discarded fraction
    /* verilator lint_on UNUSEDSIGNAL */
    bound = {1'b0, i} + (PhysAw+1)'(1);
    prod  = ProdW'(r) * ProdW'(bound);
    rand_below = prod[16 +: PhysAw];   // no "return": Yosys does not parse it
  endfunction

  // j_q is computed one cycle ahead from the next LFSR value and the next i
  // reset value = rand_below(seed, NumPhys - 1), written out (no function call in a localparam)
  localparam logic [ProdW-1:0]  JRstProd = ProdW'(SeedSafe[15:0]) * ProdW'(NumPhys);
  localparam logic [PhysAw-1:0] JRst     = JRstProd[16 +: PhysAw];
  logic [PhysAw-1:0] j_q, j;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      j_q <= JRst;                                   // j for (seed, i = NumPhys - 1)
    end else begin
      j_q <= rand_below(lfsr_n[15:0], idx_next_i);
    end
  end
  assign j = j_q;

  // swap pos[i] <-> pos[j]
  logic [NumPhys-1:0][PhysAw-1:0] pos_q, pos_d;

  always_comb begin
    pos_d = pos_q;
    if (step) begin
      pos_d[idx_i] = pos_q[j];
      pos_d[j]     = pos_q[idx_i];   // i == j -> no change
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      for (int unsigned k = 0; k < NumPhys; k++) begin
        pos_q[k] <= PhysAw'(k);        // identity before the first shuffle
      end
    end else if (step) begin
      pos_q <= pos_d;
    end
  end

  assign pos_o    = pos_q;
  assign swap_a_o = pos_q[idx_i];
  assign swap_b_o = pos_q[j];
  assign rnd_o    = lfsr_q;

`ifdef FORMAL
  // j_q must always equal rand_below of the current (lfsr, i)
  always_comb begin
    if (rst_ni) a_jq: assert (j_q == rand_below(lfsr_q[15:0], idx_i));
  end
`endif

endmodule

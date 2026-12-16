// -----------------------------------------------------------------------------
// rf_perm_gen_b1  (Registers Shuffler, B1: shuffle only, no dummy)
// 32-bit Galois LFSR + rand_below + Fisher-Yates swap on the permutation table.
// The LFSR advances in S_SHUFFLE (no fill phase in B1). With XorMask it is
// frozen in S_REKEY (its value is the new key) and steps once on key_load.
// -----------------------------------------------------------------------------
module rf_perm_gen_b1 #(
  parameter int unsigned NumPhys  = 31,
  parameter logic [31:0] LfsrSeed = 32'hACE1_2468,
  parameter int unsigned PhysAw   = $clog2(NumPhys)
) (
  input  logic                           clk_i,
  input  logic                           rst_ni,
  input  logic                           seed_ld_i,  // first cycle after reset: LFSR <= seed_i
  input  logic [31:0]                    seed_i,     // run-time seed (0 is replaced by 1)
  input  logic                           shuf_en_i,  // swap pos[i] <-> pos[j], LFSR steps
  input  logic                           key_load_i, // last S_REKEY cycle, LFSR steps
  input  logic [PhysAw-1:0]              idx_i,      // i
  output logic [NumPhys-1:0][PhysAw-1:0] pos_o,      // logical id -> physical entry
  output logic [PhysAw-1:0]              pos_idx_o,  // pos[idx] (re-key address)
  output logic [31:0]                    rnd_o       // current LFSR value (new key)
);

  localparam logic [31:0] LfsrMask = 32'h8020_0003;   // x^32 + x^22 + x^2 + x + 1
  localparam logic [31:0] SeedSafe = (LfsrSeed == 32'h0) ? 32'h1 : LfsrSeed;
  localparam int unsigned ProdW    = 17 + PhysAw;

  // LfsrSeed is only the reset value; the real seed is loaded from seed_i
  // one cycle later, before the first swap
  logic [31:0] seed_safe;
  assign seed_safe = (seed_i == 32'h0) ? 32'h1 : seed_i;

  // LFSR
  logic [31:0] lfsr_q, lfsr_d;

  assign lfsr_d = {1'b0, lfsr_q[31:1]} ^ (lfsr_q[0] ? LfsrMask : 32'h0);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      lfsr_q <= SeedSafe;
    end else if (seed_ld_i) begin
      lfsr_q <= seed_safe;
    end else if (shuf_en_i || key_load_i) begin
      lfsr_q <= lfsr_d;
    end
  end

  // rand_below: j = (lfsr[15:0] * (i + 1)) >> 16, so j in [0, i]
  logic [PhysAw:0]   bound;
  logic [ProdW-1:0]  prod;
  logic [PhysAw-1:0] j;

  assign bound = {1'b0, idx_i} + (PhysAw+1)'(1);
  assign prod  = ProdW'(lfsr_q[15:0]) * ProdW'(bound);
  assign j     = prod[16 +: PhysAw];

  // swap pos[i] <-> pos[j]
  logic [NumPhys-1:0][PhysAw-1:0] pos_q, pos_d;

  always_comb begin
    pos_d = pos_q;
    if (shuf_en_i) begin
      pos_d[idx_i] = pos_q[j];
      pos_d[j]     = pos_q[idx_i];   // i == j -> no change
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      for (int unsigned k = 0; k < NumPhys; k++) begin
        pos_q[k] <= PhysAw'(k);        // identity before shuffling
      end
    end else if (shuf_en_i) begin
      pos_q <= pos_d;
    end
  end

  assign pos_o     = pos_q;
  assign pos_idx_o = pos_q[idx_i];   // shared with the swap mux above
  assign rnd_o     = lfsr_q;

  // prod[ProdW-1] is always 0, prod[15:0] is the discarded fraction
  logic unused_prod;
  assign unused_prod = ^{prod[ProdW-1], prod[15:0]};

endmodule

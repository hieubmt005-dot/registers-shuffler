// -----------------------------------------------------------------------------
// cve2_register_file_shuffle_b2  (Registers Shuffler, baseline 1.1)
// Drop-in variant of cve2_register_file_ff with a randomized physical layout.
// x1..xNumArch are mapped onto NumPhys = NumArch + NumDummy flop entries through
// a permutation built by Fisher-Yates after every reset (seed from seed_i, loaded 1 cycle after reset).
// Extra port vs. cve2_register_file_ff: rf_ready_o. The core must not use the
// register file before rf_ready_o = 1 (writes are dropped during init).
// XorMask = 1: every stored register is XOR-masked with one key (stored = v ^ key);
// the key is taken from the LFSR after the fill (S_REKEY, +NumArch init cycles).
// -----------------------------------------------------------------------------
module cve2_register_file_shuffle_b2 #(
  parameter bit                   RV32E       = 0,
  parameter int unsigned          DataWidth   = 32,
  parameter logic [DataWidth-1:0] WordZeroVal = '0,
  parameter int unsigned          NumDummy    = 8,
  parameter logic [31:0]          LfsrSeed    = 32'hACE1_2468, // LFSR reset value only (seed_i is loaded 1 cycle later)
  parameter bit                   XorMask     = 1'b0           // 1 = XOR-masked storage
) (
  // Clock and Reset
  input  logic                 clk_i,
  input  logic                 rst_ni,

  input  logic                 test_en_i,

  // LFSR seed, sampled in the first cycle after rst_ni is released.
  // Must be stable while rst_ni goes high (e.g. driven by the PS).
  input  logic [31:0]          seed_i,

  // Read port R1
  input  logic [4:0]           raddr_a_i,
  output logic [DataWidth-1:0] rdata_a_o,

  // Read port R2
  input  logic [4:0]           raddr_b_i,
  output logic [DataWidth-1:0] rdata_b_o,

  // Write port W1
  input  logic [4:0]           waddr_a_i,
  input  logic [DataWidth-1:0] wdata_a_i,
  input  logic                 we_a_i,

  // Shuffler status
  output logic                 rf_ready_o
);

  localparam int unsigned NumArch = RV32E ? 15 : 31;  // x0 has no storage
  localparam int unsigned NumPhys = NumArch + NumDummy;
  localparam int unsigned PhysAw  = $clog2(NumPhys);

  if (DataWidth > 32) begin : g_param_check
    $error("cve2_register_file_shuffle_b2: dummy fill uses the 32-bit LFSR, DataWidth must be <= 32");
  end

  // ---------------- internal signals ----------------
  logic                           seed_ld;
  logic                           shuf_en, fill_en;
  logic                           rekey_en, key_load;
  logic [PhysAw-1:0]              rekey_phys;  // pos[cnt] during S_REKEY
  logic [PhysAw-1:0]              cnt;       // i in S_SHUFFLE, k in S_FILL
  logic [NumPhys-1:0][PhysAw-1:0] pos;       // logical id -> physical entry
  logic [31:0]                    rnd;
  logic [PhysAw-1:0]              ra_phys, rb_phys, rd_phys, fill_phys;
  logic                           ra_nil, rb_nil, wd_nil;

  //controller
  rf_shuffle_ctrl_b2 #(
    .NumArch  (NumArch),
    .NumPhys  (NumPhys),
    .NumDummy (NumDummy),
    .PhysAw   (PhysAw),
    .XorMask  (XorMask)
  ) u_ctrl (
    .clk_i     (clk_i),
    .rst_ni    (rst_ni),
    .seed_ld_o   (seed_ld),
    .shuf_en_o (shuf_en),
    .fill_en_o (fill_en),
    .rekey_en_o (rekey_en),
    .key_load_o (key_load),
    .cnt_o     (cnt),
    .ready_o   (rf_ready_o)
  );

  //permutation module
  rf_perm_gen_b2 #(
    .NumArch  (NumArch),
    .NumDummy (NumDummy),
    .NumPhys  (NumPhys),
    .LfsrSeed (LfsrSeed),
    .PhysAw   (PhysAw)
  ) u_perm (
    .clk_i     (clk_i),
    .rst_ni    (rst_ni),
    .seed_ld_i   (seed_ld),
    .seed_i      (seed_i),
    .shuf_en_i (shuf_en),
    .fill_en_i (fill_en),
    .key_load_i (key_load),
    .idx_i     (cnt),
    .pos_o     (pos),
    .pos_idx_o (rekey_phys),
    .rnd_o     (rnd)
  );

  // ---------------- address decoder ----------------
  rf_addr_map_b2 #(
    .NumArch  (NumArch),
    .NumDummy (NumDummy),
    .NumPhys  (NumPhys),
    .PhysAw   (PhysAw)
  ) u_map (
    .raddr_a_i   (raddr_a_i),
    .raddr_b_i   (raddr_b_i),
    .waddr_a_i   (waddr_a_i),
    .fill_idx_i  (cnt),
    .pos_i       (pos),
    .ra_phys_o   (ra_phys),
    .rb_phys_o   (rb_phys),
    .rd_phys_o   (rd_phys),
    .fill_phys_o (fill_phys),
    .ra_nil_o    (ra_nil),
    .rb_nil_o    (rb_nil),
    .wd_nil_o    (wd_nil)
  );

`ifdef FORMAL
  // ---------------- FORMAL only: XOR storage invariant ----------------
  // Reference model built from the core-side ports only:
  //   f_v   : plain value of x1..xNumArch (accepted writes, reset = WordZeroVal)
  //   f_key : copy of the key, loaded with the same rnd value on key_load
  // Invariant while rf_ready_o = 1: for every logical id,
  //   stored word mem[pos[id]] == f_v[id] ^ f_key   (XorMask = 0: f_key = 0)
  logic [NumPhys-1:0][DataWidth-1:0] f_mem;   // u_mem.mem_q
  logic [NumArch-1:0][DataWidth-1:0] f_v;
  logic [DataWidth-1:0]              f_key;
  logic                              f_wr;

  assign f_wr = we_a_i && rf_ready_o && (waddr_a_i != 5'd0) && !(RV32E && waddr_a_i[4]);  // RV32E: x16..x31 do not exist

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      f_v   <= {NumArch{WordZeroVal}};
      f_key <= '0;
    end else begin
      if (f_wr)                f_v[waddr_a_i - 5'd1] <= wdata_a_i;
      if (XorMask && key_load) f_key <= rnd[DataWidth-1:0];
    end
  end

  for (genvar id = 0; id < NumArch; id++) begin : g_f_inv
    always_comb begin
      if (rst_ni && rf_ready_o)
        a_xor_inv: assert (f_mem[pos[id]] == (f_v[id] ^ f_key));
    end
  end

  // non-vacuity: the key really masks something (bmc mode ignores covers)
  always_comb begin
    if (rst_ni && rf_ready_o && XorMask)
      c_key_nz: cover (f_key != '0);
  end
`endif

  // physical register array
  rf_phys_array_b2 #(
    .NumArch     (NumArch),
    .NumDummy    (NumDummy),
    .NumPhys     (NumPhys),
    .DataWidth   (DataWidth),
    .WordZeroVal (WordZeroVal),
    .PhysAw      (PhysAw),
    .XorMask     (XorMask)
  ) u_mem (
    .clk_i       (clk_i),
    .rst_ni      (rst_ni),
    .we_i        (we_a_i && !wd_nil && rf_ready_o),  // CPU write only in S_RUN
    .waddr_i     (rd_phys),
    .wdata_i     (wdata_a_i),
    .fill_en_i   (fill_en),
    .fill_addr_i (fill_phys),
    .fill_data_i (rnd[DataWidth-1:0]),
    .rekey_en_i   (rekey_en),
    .rekey_addr_i (rekey_phys),
    .key_load_i   (key_load),
    .key_new_i    (rnd[DataWidth-1:0]),
    .raddr_a_i   (ra_phys),
    .ra_nil_i    (ra_nil),
    .rdata_a_o   (rdata_a_o),
    .raddr_b_i   (rb_phys),
    .rb_nil_i    (rb_nil),
    .rdata_b_o   (rdata_b_o)
`ifdef FORMAL
    ,.f_mem_o   (f_mem)
`endif
  );

  // Signals not used
  logic unused_sig;
  assign unused_sig = ^{test_en_i, rnd};

endmodule

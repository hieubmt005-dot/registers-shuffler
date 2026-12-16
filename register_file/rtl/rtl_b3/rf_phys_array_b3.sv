// -----------------------------------------------------------------------------
// rf_phys_array_b3  (Registers Shuffler, B3: B2 + periodic reshuffle)
// NumPhys x DataWidth flops, one write port shared by 4 sources:
//   S_RESHUF sub 0 : mem[a] <= pre,    tmp <= mem[a]     (MovePrecharge only)
//   S_RESHUF sub 1 : mem[a] <= mem[b] (+ tmp <= mem[a] without MovePrecharge)
//   S_RESHUF sub 2 : mem[b] <= pre                       (MovePrecharge only)
//   S_RESHUF sub 3 : mem[b] <= tmp,    tmp <= pre        (tmp clear: MovePrecharge only)
//   S_REKEY          : mem[e] <= re-keyed mem[e]          (XorMask only)
//   S_FILL           : mem[fill_addr] <= fill_data
//   otherwise        : CPU write
// In S_RESHUF / S_REKEY the core is held, so the read ports are borrowed.
// XorMask = 1: every XOR of the mask is done by the rf_xor_mask_b3 block (u_xor);
// XorMask = 0: u_xor is not built, data pass through unchanged.
// MovePrecharge = 1: every move write is preceded by a write of a random word
// (pre_data_i, LFSR) to the same entry, and tmp is cleared to random after use.
// Without it, mem[a] <= mem[b] toggles (va^key)^(vb^key) = va^vb: the key cancels
// and the HD leaks the XOR of two registers. With it, each toggle is
// (va^key)^r or r^(vb^key), masked by r.
// No generate loop over NumPhys (Croc Verilator flow, N4).
// -----------------------------------------------------------------------------
module rf_phys_array_b3 #(
  parameter int unsigned          NumArch     = 31,
  parameter int unsigned          NumDummy    = 8,
  parameter int unsigned          NumPhys     = NumArch + NumDummy,
  parameter int unsigned          DataWidth   = 32,
  parameter logic [DataWidth-1:0] WordZeroVal = '0,
  parameter int unsigned          PhysAw      = $clog2(NumPhys),
  parameter bit                   XorMask     = 1'b0,
  parameter bit                   MovePrecharge = 1'b1
) (
  input  logic                 clk_i,
  input  logic                 rst_ni,
  // CPU write port (already gated by ready / nil in the top)
  input  logic                 we_i,
  input  logic [PhysAw-1:0]    waddr_i,
  input  logic [DataWidth-1:0] wdata_i,
  // dummy fill port
  input  logic                 fill_en_i,
  input  logic [PhysAw-1:0]    fill_addr_i,
  input  logic [DataWidth-1:0] fill_data_i,
  // reshuffle data move
  input  logic                 mig_en_i,
  input  logic [1:0]           mig_sub_i,     // sub-phase 0..3 (see header)
  input  logic [PhysAw-1:0]    mig_a_i,       // pos[i]
  input  logic [PhysAw-1:0]    mig_b_i,       // pos[j]
  input  logic [DataWidth-1:0] pre_data_i,    // precharge word (LFSR)
  // re-key pass (ignored when XorMask = 0)
  input  logic                 rekey_en_i,    // S_REKEY
  input  logic [PhysAw-1:0]    rekey_addr_i,  // pos[id] of the register being re-keyed
  input  logic                 key_load_i,    // last S_REKEY cycle
  input  logic [DataWidth-1:0] key_new_i,     // new key (LFSR, stable during S_REKEY)
  // read port A
  input  logic [PhysAw-1:0]    raddr_a_i,
  input  logic                 ra_nil_i,
  output logic [DataWidth-1:0] rdata_a_o,
  // read port B
  input  logic [PhysAw-1:0]    raddr_b_i,
  input  logic                 rb_nil_i,
  output logic [DataWidth-1:0] rdata_b_o
`ifdef FORMAL
  ,
  output logic [NumPhys-1:0][DataWidth-1:0] f_mem_o   // FORMAL only: raw stored words
`endif
);

  logic [NumPhys-1:0][DataWidth-1:0] mem_q;
  logic [DataWidth-1:0]              tmp_q;      // raw mem[a], phase a -> b
  logic                              rekey;
  logic [PhysAw-1:0]                 rd_addr_a, rd_addr_b;
  logic [DataWidth-1:0]              rd_a, rd_b;           // raw (stored) words
  logic [DataWidth-1:0]              plain_a, plain_b;     // decoded words
  logic [DataWidth-1:0]              wdata_enc, rk_data, mv_data;
  logic                              we_any;
  logic [PhysAw-1:0]                 wr_addr;
  logic [DataWidth-1:0]              wr_data;

  assign rekey = XorMask && rekey_en_i;

  // read ports, borrowed by the data move (S_RESHUF) and the re-key pass (S_REKEY)
  always_comb begin
    rd_addr_a = raddr_a_i;
    rd_addr_b = raddr_b_i;
    if (mig_en_i) begin
      rd_addr_a = mig_a_i;
      rd_addr_b = mig_b_i;
    end else if (rekey) begin
      rd_addr_a = rekey_addr_i;
    end
  end
  assign rd_a = mem_q[rd_addr_a];
  assign rd_b = mem_q[rd_addr_b];

  // ---------------- XOR mask block ----------------
  if (XorMask) begin : g_xor
    rf_xor_mask_b3 #(
      .DataWidth   (DataWidth),
      .WordZeroVal (WordZeroVal)
    ) u_xor (
      .clk_i        (clk_i),
      .rst_ni       (rst_ni),
      .key_load_i   (key_load_i),
      .key_new_i    (key_new_i),
      .wr_plain_i   (wdata_i),
      .wr_enc_o     (wdata_enc),
      .rd_a_raw_i   (rd_a),
      .rd_a_plain_o (plain_a),
      .rd_b_raw_i   (rd_b),
      .rd_b_plain_o (plain_b),
      .rk_raw_i     (rd_a),
      .rk_enc_o     (rk_data)
    );
  end else begin : g_no_xor
    assign wdata_enc = wdata_i;
    assign plain_a   = rd_a;
    assign plain_b   = rd_b;
    assign rk_data   = rd_a;
    logic unused_xor;
    assign unused_xor = ^{rekey_en_i, rekey_addr_i, key_load_i, key_new_i};
  end

  // data move: the key is the same in every entry, so the word moves unchanged
  //   sub 0 / 2: precharge, sub 1: mem[b] -> a, sub 3: tmp -> b
  logic mig_to_b, tmp_ld, tmp_clr;
  assign mig_to_b = mig_sub_i[1];                        // sub 2, 3 write entry b
  always_comb begin
    unique case (mig_sub_i)
      2'd0, 2'd2: mv_data = pre_data_i;
      2'd1:       mv_data = rd_b;
      default:    mv_data = tmp_q;
    endcase
  end
  // tmp loads mem[a] in the first sub-phase of a step
  assign tmp_ld  = mig_en_i && (mig_sub_i == (MovePrecharge ? 2'd0 : 2'd1));
  assign tmp_clr = mig_en_i && MovePrecharge && (mig_sub_i == 2'd3);

  // single write port: data move > re-key > fill > CPU (never active together)
  always_comb begin
    if (mig_en_i) begin
      we_any  = 1'b1;
      wr_addr = mig_to_b ? mig_b_i : mig_a_i;
      wr_data = mv_data;
    end else if (rekey) begin
      we_any  = 1'b1;
      wr_addr = rekey_addr_i;
      wr_data = rk_data;
    end else if (fill_en_i) begin
      we_any  = 1'b1;
      wr_addr = fill_addr_i;
      wr_data = fill_data_i;
    end else begin
      we_any  = we_i;
      wr_addr = waddr_i;
      wr_data = wdata_enc;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      mem_q <= {NumPhys{WordZeroVal}};
    end else if (we_any) begin
      mem_q[wr_addr] <= wr_data;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      tmp_q <= WordZeroVal;
    end else if (tmp_ld) begin
      tmp_q <= rd_a;
    end else if (tmp_clr) begin
      tmp_q <= pre_data_i;            // do not keep a stored word in tmp
    end
  end

  // x0 / invalid address forced to WordZeroVal
  assign rdata_a_o = ra_nil_i ? WordZeroVal : plain_a;
  assign rdata_b_o = rb_nil_i ? WordZeroVal : plain_b;

`ifdef FORMAL
  assign f_mem_o = mem_q;
`endif

endmodule

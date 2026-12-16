// -----------------------------------------------------------------------------
// rf_phys_array_b2  (Registers Shuffler, B2: shuffle + dummy)
// NumPhys x DataWidth flops, one write port shared by 3 sources:
//   S_REKEY : mem[e] <= re-keyed mem[e]   (XorMask only, read port A borrowed)
//   S_FILL  : mem[fill_addr] <= fill_data
//   S_RUN   : CPU write
// XorMask = 1: every XOR of the mask is done by the rf_xor_mask_b2 block (u_xor);
// XorMask = 0: u_xor is not built, data pass through unchanged.
// -----------------------------------------------------------------------------
module rf_phys_array_b2 #(
  parameter int unsigned          NumArch     = 31,
  parameter int unsigned          NumDummy    = 8,
  parameter int unsigned          NumPhys     = NumArch + NumDummy,
  parameter int unsigned          DataWidth   = 32,
  parameter logic [DataWidth-1:0] WordZeroVal = '0,
  parameter int unsigned          PhysAw      = $clog2(NumPhys),
  parameter bit                   XorMask     = 1'b0
) (
  input  logic                 clk_i,
  input  logic                 rst_ni,
  // CPU write port
  input  logic                 we_i,
  input  logic [PhysAw-1:0]    waddr_i,
  input  logic [DataWidth-1:0] wdata_i,
  // dummy fill port
  input  logic                 fill_en_i,
  input  logic [PhysAw-1:0]    fill_addr_i,
  input  logic [DataWidth-1:0] fill_data_i,
  // re-key pass (ignored when XorMask = 0)
  input  logic                 rekey_en_i,
  input  logic [PhysAw-1:0]    rekey_addr_i,
  input  logic                 key_load_i,
  input  logic [DataWidth-1:0] key_new_i,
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
  logic                              rekey;
  logic [PhysAw-1:0]                 rd_addr_a;
  logic [DataWidth-1:0]              rd_a, rd_b;           // raw (stored) words
  logic [DataWidth-1:0]              plain_a, plain_b;     // decoded words
  logic [DataWidth-1:0]              wdata_enc, rk_data;
  logic                              we_any;
  logic [PhysAw-1:0]                 wr_addr;
  logic [DataWidth-1:0]              wr_data;

  assign rekey = XorMask && rekey_en_i;

  // read port A is borrowed by the re-key pass (core not running yet)
  assign rd_addr_a = rekey ? rekey_addr_i : raddr_a_i;
  assign rd_a      = mem_q[rd_addr_a];
  assign rd_b      = mem_q[raddr_b_i];

  // ---------------- XOR mask block ----------------
  if (XorMask) begin : g_xor
    rf_xor_mask_b2 #(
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

  // single write port: re-key > fill > CPU (never active together)
  always_comb begin
    if (rekey) begin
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

  // No generate loop over NumPhys (N4): reset by replication, write by index
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      mem_q <= {NumPhys{WordZeroVal}};
    end else if (we_any) begin
      mem_q[wr_addr] <= wr_data;
    end
  end

  // x0 / invalid address forced to WordZeroVal
  assign rdata_a_o = ra_nil_i ? WordZeroVal : plain_a;
  assign rdata_b_o = rb_nil_i ? WordZeroVal : plain_b;

`ifdef FORMAL
  assign f_mem_o = mem_q;
`endif

endmodule

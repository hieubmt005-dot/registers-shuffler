
module rf_addr_map_b2 #(
  parameter int unsigned NumArch  = 31,
  parameter int unsigned NumDummy = 8,
  parameter int unsigned NumPhys  = NumArch + NumDummy,
  parameter int unsigned PhysAw   = $clog2(NumPhys)
) (
  input  logic [4:0]                     raddr_a_i,
  input  logic [4:0]                     raddr_b_i,
  input  logic [4:0]                     waddr_a_i,
  input  logic [PhysAw-1:0]              fill_idx_i,  // k during S_FILL
  input  logic [NumPhys-1:0][PhysAw-1:0] pos_i,
  output logic [PhysAw-1:0]              ra_phys_o,
  output logic [PhysAw-1:0]              rb_phys_o,
  output logic [PhysAw-1:0]              rd_phys_o,
  output logic [PhysAw-1:0]              fill_phys_o,
  output logic                           ra_nil_o,
  output logic                           rb_nil_o,
  output logic                           wd_nil_o
);

  logic [4:0]        id_a, id_b, id_w;
  logic [PhysAw-1:0] fill_id;


  assign id_a = raddr_a_i - 5'd1;
  assign id_b = raddr_b_i - 5'd1;
  assign id_w = waddr_a_i - 5'd1;

   // x0 -> nil; addresses above NumArch exist only when NumArch < 31 (RV32E)
  if (NumArch < 31) begin : g_addr_hole
    assign ra_nil_o = (raddr_a_i == 5'd0) || (raddr_a_i > 5'(NumArch));
    assign rb_nil_o = (raddr_b_i == 5'd0) || (raddr_b_i > 5'(NumArch));
    assign wd_nil_o = (waddr_a_i == 5'd0) || (waddr_a_i > 5'(NumArch));
  end else begin : g_no_hole
    assign ra_nil_o = (raddr_a_i == 5'd0);
    assign rb_nil_o = (raddr_b_i == 5'd0);
    assign wd_nil_o = (waddr_a_i == 5'd0);
  end
  // mapping lookup (value is don't-care when *_nil_o = 1)
  assign ra_phys_o = pos_i[PhysAw'(id_a)];
  assign rb_phys_o = pos_i[PhysAw'(id_b)];
  assign rd_phys_o = pos_i[PhysAw'(id_w)];

  // dummy k lives at logical id NumArch + k
  assign fill_id     = PhysAw'(NumArch) + fill_idx_i;
  assign fill_phys_o = pos_i[fill_id];

endmodule

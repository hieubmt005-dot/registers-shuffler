module rf_formal_top #(
  parameter int unsigned B    = 3,               
  parameter logic [31:0] Seed = 32'hACE1_2468,   
  parameter bit          XM   = 1'b0           
) (
  input logic clk
);
  localparam int unsigned DW      = 4;
  localparam int unsigned ND      = (B == 1) ? 0 : 1;
  localparam int unsigned P       = 2;
  localparam int unsigned NumArch = 15;

  (* anyseq *) logic [4:0]    raddr_a, raddr_b, waddr;
  (* anyseq *) logic [DW-1:0] wdata;
  (* anyseq *) logic          we, core_idle, rst_req;

  logic [DW-1:0] rdata_a, rdata_b;
  logic          ready, hold;

  logic init_q = 1'b1;
  always @(posedge clk) init_q <= 1'b0;
  logic rst_n;
  assign rst_n = !init_q && !rst_req;
//DUT
  if (B == 1) begin : g_b1
    cve2_register_file_shuffle_b1 #(.RV32E(1'b1), .DataWidth(DW), .LfsrSeed(Seed), .XorMask(XM)) dut (
      .clk_i(clk), .rst_ni(rst_n), .test_en_i(1'b0), .seed_i(Seed),
      .raddr_a_i(raddr_a), .rdata_a_o(rdata_a), .raddr_b_i(raddr_b), .rdata_b_o(rdata_b),
      .waddr_a_i(waddr), .wdata_a_i(wdata), .we_a_i(we), .rf_ready_o(ready));
    assign hold = ~ready;
  end
  if (B == 2) begin : g_b2
    cve2_register_file_shuffle_b2 #(.RV32E(1'b1), .DataWidth(DW), .NumDummy(ND), .LfsrSeed(Seed), .XorMask(XM)) dut (
      .clk_i(clk), .rst_ni(rst_n), .test_en_i(1'b0), .seed_i(Seed),
      .raddr_a_i(raddr_a), .rdata_a_o(rdata_a), .raddr_b_i(raddr_b), .rdata_b_o(rdata_b),
      .waddr_a_i(waddr), .wdata_a_i(wdata), .we_a_i(we), .rf_ready_o(ready));
    assign hold = ~ready;
  end
  if (B == 3) begin : g_b3
    cve2_register_file_shuffle_b3 #(.RV32E(1'b1), .DataWidth(DW), .NumDummy(ND), .LfsrSeed(Seed),
                                    .ReshufflePeriod(P), .XorMask(XM)) dut (
      .clk_i(clk), .rst_ni(rst_n), .test_en_i(1'b0), .seed_i(Seed),
      .raddr_a_i(raddr_a), .rdata_a_o(rdata_a), .raddr_b_i(raddr_b), .rdata_b_o(rdata_b),
      .waddr_a_i(waddr), .wdata_a_i(wdata), .we_a_i(we),
      .core_idle_i(core_idle), .rf_ready_o(ready), .rf_hold_o(hold));
  end


  rf_scoreboard #(
    .NumArch (NumArch), .NumDummy (ND), .DataWidth (DW),
    .HasReshuffle (B == 3), .ReshufflePeriod (P), .XorMask (XM)
  ) u_sb (
    .clk_i (clk), .rst_ni (rst_n),
    .raddr_a_i (raddr_a), .raddr_b_i (raddr_b), .rdata_a_o (rdata_a), .rdata_b_o (rdata_b),
    .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we),
    .core_idle_i ((B == 3) ? core_idle : 1'b1), .rf_ready_o (ready), .rf_hold_o (hold)
  );

  // ---------------- covers: prove the asserts are not vacuous ----------------
  logic       busy, busy_q = 1'b1;
  logic [1:0] n_done = '0;                 
  assign busy = hold && !ready;

  always @(posedge clk) begin
    busy_q <= busy;
    if (!rst_n)                                 n_done <= '0;
    else if (busy_q && !busy && n_done != 2'd3) n_done <= n_done + 2'd1;

    if (rst_n) begin
      c_ready: cover (ready && !hold);                                    
      c_raw:   cover (ready && we && waddr != 5'd0 && raddr_a == waddr);  
      if (B == 3)
        c_reshuf2: cover (n_done == 2'd3);
`ifdef WITNESS
      if (B == 3) w_reshuf1: assert (n_done != 2'd2);
`endif
    end
  end
endmodule

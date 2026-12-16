
module rf_xor_mask_b1 #(
  parameter int unsigned          DataWidth   = 32,
  parameter logic [DataWidth-1:0] WordZeroVal = '0
) (
  input  logic                 clk_i,
  input  logic                 rst_ni,
  // key update (last S_REKEY cycle)
  input  logic                 key_load_i,
  input  logic [DataWidth-1:0] key_new_i,
  // CPU write: encode
  input  logic [DataWidth-1:0] wr_plain_i,
  output logic [DataWidth-1:0] wr_enc_o,
  // read port A: decode
  input  logic [DataWidth-1:0] rd_a_raw_i,
  output logic [DataWidth-1:0] rd_a_plain_o,
  // read port B: decode
  input  logic [DataWidth-1:0] rd_b_raw_i,
  output logic [DataWidth-1:0] rd_b_plain_o,
  // re-key of one entry
  input  logic [DataWidth-1:0] rk_raw_i,
  output logic [DataWidth-1:0] rk_enc_o
);

  logic [DataWidth-1:0] key_q;
  logic                 fresh_q;   // 1 = array still holds reset values (no key yet)

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      key_q   <= '0;
      fresh_q <= 1'b1;
    end else if (key_load_i) begin
      key_q   <= key_new_i;
      fresh_q <= 1'b0;
    end
  end

  assign wr_enc_o     = wr_plain_i ^ key_q;
  assign rd_a_plain_o = rd_a_raw_i ^ key_q;
  assign rd_b_plain_o = rd_b_raw_i ^ key_q;
  assign rk_enc_o     = fresh_q ? (WordZeroVal ^ key_new_i)
                                : (rk_raw_i ^ key_q ^ key_new_i);

endmodule

// -----------------------------------------------------------------------------
// rf_shuffle_ctrl_b1  (Registers Shuffler, B1: shuffle only, no dummy)
// FSM: [seed load, 1 cycle] -> S_SHUFFLE (NumPhys-1 cycles, cnt counts down NumPhys-1 .. 1) -> S_RUN.
// No S_FILL state: B1 has no dummy registers.
// XorMask = 1: S_SHUFFLE -> S_REKEY (NumPhys cycles, cnt counts 0 .. NumPhys-1)
// -> S_RUN; S_REKEY re-encodes every register with a key taken from the LFSR.
// -----------------------------------------------------------------------------
module rf_shuffle_ctrl_b1 #(
  parameter int unsigned NumPhys = 31,
  parameter int unsigned PhysAw  = $clog2(NumPhys),
  parameter bit          XorMask = 1'b0
) (
  input  logic              clk_i,
  input  logic              rst_ni,
  output logic              seed_ld_o,   // first cycle after reset: LFSR <= seed_i
  output logic              shuf_en_o,   // 1 in S_SHUFFLE: one Fisher-Yates swap per cycle
  output logic              rekey_en_o,  // S_REKEY
  output logic              key_load_o,  // last S_REKEY cycle
  output logic [PhysAw-1:0] cnt_o,       // i in S_SHUFFLE, logical id in S_REKEY
  output logic              ready_o      // 1 in S_RUN
);

  if (NumPhys < 2) begin : g_param_check
    $error("rf_shuffle_ctrl_b1: NumPhys must be >= 2");
  end

  typedef enum logic [1:0] {
    S_SHUFFLE = 2'd0,
    S_RUN     = 2'd1,
    S_REKEY   = 2'd2
  } state_e;

  state_e            state_q;
  logic [PhysAw-1:0] cnt_q;
  logic              seed_pend_q;   // 1 = seed not loaded yet (first cycle after reset)

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= S_SHUFFLE;
      cnt_q   <= PhysAw'(NumPhys - 1);
      seed_pend_q <= 1'b1;
    end else if (seed_pend_q) begin
      seed_pend_q <= 1'b0;                 // S_SHUFFLE starts in the next cycle
    end else begin
      case (state_q)
        S_SHUFFLE: begin
          if (cnt_q == PhysAw'(1)) begin      // last swap is i = 1
            state_q <= XorMask ? S_REKEY : S_RUN;
            cnt_q   <= '0;
          end else begin
            cnt_q   <= cnt_q - PhysAw'(1);
          end
        end
        S_REKEY: begin
          if (cnt_q == PhysAw'(NumPhys - 1)) begin
            state_q <= S_RUN;
            cnt_q   <= '0;
          end else begin
            cnt_q   <= cnt_q + PhysAw'(1);
          end
        end
        S_RUN: ;                              // stay until next reset
        default: state_q <= S_RUN;
      endcase
    end
  end

  assign seed_ld_o = seed_pend_q;
  assign shuf_en_o = !seed_pend_q && (state_q == S_SHUFFLE);
  assign ready_o   = (state_q == S_RUN);
  assign cnt_o     = cnt_q;
  assign rekey_en_o = XorMask && (state_q == S_REKEY);
  assign key_load_o = rekey_en_o && (cnt_q == PhysAw'(NumPhys - 1));

endmodule

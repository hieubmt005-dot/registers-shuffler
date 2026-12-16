// -----------------------------------------------------------------------------
// rf_shuffle_ctrl_b2  (Registers Shuffler, B2: shuffle + dummy)
// [seed load, 1 cycle] -> S_SHUFFLE -> S_FILL -> [S_REKEY] -> S_RUN
//   S_REKEY (XorMask only): re-encode x1..xNumArch with a key taken from the
//   LFSR, 1 register per cycle (NumArch cycles). The core is still waiting.
// -----------------------------------------------------------------------------
module rf_shuffle_ctrl_b2 #(
  parameter int unsigned NumArch  = 31,
  parameter int unsigned NumDummy = 8,
  parameter int unsigned NumPhys  = NumArch + NumDummy,
  parameter int unsigned PhysAw   = $clog2(NumPhys),
  parameter bit          XorMask  = 1'b0
) (
  input  logic              clk_i,
  input  logic              rst_ni,
  output logic              seed_ld_o,   // first cycle after reset: LFSR <= seed_i
  output logic              shuf_en_o,
  output logic              fill_en_o,
  output logic              rekey_en_o,   // S_REKEY
  output logic              key_load_o,   // last S_REKEY cycle
  output logic [PhysAw-1:0] cnt_o,
  output logic              ready_o
);

  if (NumPhys < 2) begin : g_param_check
    $error("rf_shuffle_ctrl_b2: NumPhys must be >= 2");
  end

  typedef enum logic [1:0] {
    S_SHUFFLE = 2'd0,
    S_FILL    = 2'd1,
    S_RUN     = 2'd2,
    S_REKEY   = 2'd3
  } state_e;

  localparam state_e AfterFill = XorMask ? S_REKEY : S_RUN;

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
          if (cnt_q == PhysAw'(1)) begin
            state_q <= (NumDummy == 0) ? AfterFill : S_FILL;
            cnt_q   <= '0;
          end else begin
            cnt_q   <= cnt_q - PhysAw'(1);
          end
        end
        S_FILL: begin
          if (cnt_q == PhysAw'(NumDummy - 1)) begin
            state_q <= AfterFill;
            cnt_q   <= '0;
          end else begin
            cnt_q   <= cnt_q + PhysAw'(1);
          end
        end
        S_REKEY: begin                 // cnt = logical id 0 .. NumArch-1
          if (cnt_q == PhysAw'(NumArch - 1)) begin
            state_q <= S_RUN;
            cnt_q   <= '0;
          end else begin
            cnt_q   <= cnt_q + PhysAw'(1);
          end
        end
        S_RUN:   ;
        default: state_q <= S_RUN;
      endcase
    end
  end

  assign seed_ld_o = seed_pend_q;
  assign shuf_en_o = !seed_pend_q && (state_q == S_SHUFFLE);
  assign fill_en_o = (state_q == S_FILL);
  assign ready_o   = (state_q == S_RUN);
  assign cnt_o     = cnt_q;
  assign rekey_en_o = XorMask && (state_q == S_REKEY);
  assign key_load_o = rekey_en_o && (cnt_q == PhysAw'(NumArch - 1));

endmodule

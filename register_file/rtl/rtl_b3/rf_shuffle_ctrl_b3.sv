// -----------------------------------------------------------------------------
// rf_shuffle_ctrl_b3  (Registers Shuffler, B3: B2 + periodic reshuffle)
//
// [seed load] -> S_SHUFFLE -> S_FILL -> S_RUN --(ReshufflePeriod cycles)--> S_WAIT_IDLE
//   --(core_idle_i)--> S_RESHUF -> S_FILL -> S_RUN ...
//
//   seed load   1 cycle after reset (seed_pend_q): LFSR <= seed_i, nothing else
//   S_SHUFFLE   first Fisher-Yates after reset, pos only (all data are 0)
//   S_FILL      load the dummies with LFSR values
//   S_RUN       normal operation, count cycles
//   S_WAIT_IDLE hold the core (no new instruction into ID), wait until the
//               instruction in ID has finished; CPU writes still allowed
//   S_RESHUF    Fisher-Yates with data move, one swap per step:
//                 MovePrecharge = 1: 4 cycles per step, sub-phases 0,1,2,3
//                 MovePrecharge = 0: 2 cycles per step, sub-phases 1,3
//               (0 = precharge a, 1 = move b->a, 2 = precharge b, 3 = move tmp->b)
//   S_REKEY     (XorMask only) after every S_FILL: re-encode x1..xNumArch with a
//               new key, 1 register per cycle (NumArch cycles), core held
//
// XorMask = 1: S_FILL -> S_REKEY -> S_RUN (also after the first shuffle)
// -----------------------------------------------------------------------------
module rf_shuffle_ctrl_b3 #(
  parameter int unsigned NumArch         = 31,
  parameter int unsigned NumDummy        = 8,
  parameter int unsigned NumPhys         = NumArch + NumDummy,
  parameter int unsigned PhysAw          = $clog2(NumPhys),
  parameter int unsigned ReshufflePeriod = 65536,  // cycles in S_RUN between reshuffles
  parameter bit          XorMask         = 1'b0,
  parameter bit          MovePrecharge   = 1'b1   // 1 = write a random word before each move write
) (
  input  logic              clk_i,
  input  logic              rst_ni,
  output logic              seed_ld_o,     // first cycle after reset: LFSR <= seed_i
  input  logic              core_idle_i,   // 1 = no instruction in ID (no RF access)
  output logic              shuf_en_o,     // S_SHUFFLE: swap pos only
  output logic              mig_en_o,      // S_RESHUF: swap pos + move data
  output logic              mig_phase_o,   // S_RESHUF: 1 = last sub-phase (step completes)
  output logic [1:0]        mig_sub_o,     // S_RESHUF sub-phase (see header)
  output logic              fill_en_o,     // S_FILL
  output logic              rekey_en_o,    // S_REKEY
  output logic              key_load_o,    // last S_REKEY cycle
  output logic [PhysAw-1:0] cnt_o,         // i (shuffle/reshuffle) or k (fill)
  output logic [PhysAw-1:0] cnt_next_o,    // value of cnt_o in the next cycle
  output logic              ready_o,       // mapping usable: S_RUN or S_WAIT_IDLE
  output logic              hold_o         // 1 = core must not start a new instruction
);

  if (NumPhys < 2) begin : g_param_check_phys
    $error("rf_shuffle_ctrl_b3: NumPhys >= 2");
  end
  if (ReshufflePeriod < 2) begin : g_param_check_period
    $error("rf_shuffle_ctrl_b3: ReshufflePeriod >= 2");
  end

  localparam int unsigned LastFill = (NumDummy > 0) ? NumDummy - 1 : 0;
  localparam int unsigned PerW     = $clog2(ReshufflePeriod);

  typedef enum logic [2:0] {
    S_SHUFFLE   = 3'd0,
    S_FILL      = 3'd1,
    S_RUN       = 3'd2,
    S_WAIT_IDLE = 3'd3,
    S_RESHUF    = 3'd4,
    S_REKEY     = 3'd5
  } state_e;

  // state after the dummy fill (or after the shuffle when there is no dummy)
  localparam state_e AfterFill = XorMask ? S_REKEY : S_RUN;

  // S_RESHUF sub-phases: first one of a step, last one (step completes)
  localparam logic [1:0] SubFirst = MovePrecharge ? 2'd0 : 2'd1;
  localparam logic [1:0] SubLast  = 2'd3;

  state_e            state_q, state_d;
  logic [PhysAw-1:0] cnt_q,   cnt_d;
  logic [1:0]        phase_q, phase_d;  // S_RESHUF sub-phase
  logic [PerW-1:0]   per_q,   per_d;     // cycles spent in S_RUN
  logic              seed_pend_q;       // 1 = seed not loaded yet (first cycle after reset)

  // next-state logic (cnt_d is also exported: rf_perm_gen precomputes j from it)
  always_comb begin
    state_d = state_q;
    cnt_d   = cnt_q;
    phase_d = phase_q;
    per_d   = per_q;
    if (!seed_pend_q) case (state_q)       // seed cycle: everything holds
      S_SHUFFLE: begin
        if (cnt_q == PhysAw'(1)) begin
          state_d = (NumDummy == 0) ? AfterFill : S_FILL;
          cnt_d   = '0;
          per_d   = '0;
        end else begin
          cnt_d   = cnt_q - PhysAw'(1);
        end
      end
      S_FILL: begin
        if (cnt_q == PhysAw'(LastFill)) begin
          state_d = AfterFill;
          cnt_d   = '0;
          per_d   = '0;
        end else begin
          cnt_d   = cnt_q + PhysAw'(1);
        end
      end
      S_RUN: begin
        if (per_q == PerW'(ReshufflePeriod - 1)) begin
          state_d = S_WAIT_IDLE;
          per_d   = '0;
        end else begin
          per_d   = per_q + PerW'(1);
        end
      end
      S_WAIT_IDLE: begin
        if (core_idle_i) begin
          state_d = S_RESHUF;
          cnt_d   = PhysAw'(NumPhys - 1);
          phase_d = SubFirst;
        end
      end
      S_RESHUF: begin
        // next sub-phase: 0->1->2->3->0 (precharge) or 1->3->1 (no precharge)
        if (phase_q == SubLast) phase_d = SubFirst;
        else                    phase_d = MovePrecharge ? (phase_q + 2'd1) : SubLast;
        if (phase_q == SubLast) begin              // last sub-phase: step done
          if (cnt_q == PhysAw'(1)) begin
            state_d = (NumDummy == 0) ? AfterFill : S_FILL;
            cnt_d   = '0;
            per_d   = '0;
          end else begin
            cnt_d   = cnt_q - PhysAw'(1);
          end
        end
      end
      S_REKEY: begin                               // cnt = logical id 0 .. NumArch-1
        if (cnt_q == PhysAw'(NumArch - 1)) begin
          state_d = S_RUN;
          cnt_d   = '0;
          per_d   = '0;
        end else begin
          cnt_d   = cnt_q + PhysAw'(1);
        end
      end
      default: state_d = S_RUN;                    // unreachable encodings 6..7
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= S_SHUFFLE;
      cnt_q   <= PhysAw'(NumPhys - 1);
      phase_q <= SubFirst;
      per_q   <= '0;
      seed_pend_q <= 1'b1;
    end else begin
      seed_pend_q <= 1'b0;
      state_q <= state_d;
      cnt_q   <= cnt_d;
      phase_q <= phase_d;
      per_q   <= per_d;
    end
  end

  assign seed_ld_o   = seed_pend_q;
  assign shuf_en_o   = !seed_pend_q && (state_q == S_SHUFFLE);
  assign mig_en_o    = (state_q == S_RESHUF);
  assign mig_phase_o = (state_q == S_RESHUF) && (phase_q == SubLast);
  assign mig_sub_o   = phase_q;
  assign ready_o     = (state_q == S_RUN) || (state_q == S_WAIT_IDLE);
  assign hold_o      = (state_q != S_RUN);
  assign cnt_o       = cnt_q;
  assign cnt_next_o  = cnt_d;
  assign rekey_en_o  = XorMask && (state_q == S_REKEY);
  assign key_load_o  = rekey_en_o && (cnt_q == PhysAw'(NumArch - 1));

  if (NumDummy == 0) begin : g_no_fill
    assign fill_en_o = 1'b0;
  end else begin : g_fill
    assign fill_en_o = (state_q == S_FILL);
  end

endmodule

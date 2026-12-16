module rf_scoreboard #(
  parameter int unsigned NumArch         = 31,
  parameter int unsigned NumDummy        = 8,     
  parameter int unsigned DataWidth       = 32,
  parameter bit          HasReshuffle    = 1'b0,  
  parameter int unsigned ReshufflePeriod = 64,
  parameter bit          CheckCoverage   = 1'b1,
  parameter bit          XorMask         = 1'b0   
) (
  input logic                 clk_i,
  input logic                 rst_ni,
  input logic [4:0]           raddr_a_i,
  input logic [4:0]           raddr_b_i,
  input logic [DataWidth-1:0] rdata_a_o,
  input logic [DataWidth-1:0] rdata_b_o,
  input logic [4:0]           waddr_a_i,
  input logic [DataWidth-1:0] wdata_a_i,
  input logic                 we_a_i,
  input logic                 core_idle_i,
  input logic                 rf_ready_o,
  input logic                 rf_hold_o
);
  localparam int unsigned NumPhys = NumArch + NumDummy;
  localparam int unsigned MoveCyc  = 4;  // cycles per swap in S_RESHUF (2 if DUT MovePrecharge = 0)
  localparam int unsigned RekeyCyc = XorMask ? NumArch : 0;                  
  localparam int unsigned InitCyc  = 1 + (NumPhys - 1) + NumDummy + RekeyCyc; 
  localparam int unsigned ReshCyc  = MoveCyc * (NumPhys - 1) + NumDummy + RekeyCyc; 

  int unsigned err_cnt = 0;
  int unsigned cov_rd_chk = 0, cov_wr_ok = 0, cov_wr_drop = 0, cov_wr_x0 = 0, cov_raw = 0,
               cov_wr_wait = 0, cov_busy_wait = 0, cov_init = 0, cov_reshuf = 0;


`ifdef FORMAL
  `define SB_CHECK(cond, msg) assert (cond);
`else
  `define SB_CHECK(cond, msg) \
    if (!(cond)) begin err_cnt++; if (err_cnt <= 20) $display("[%0t] SB ERROR: %s", $time, msg); end
`endif

  //(A) reference model
  logic [31:0][DataWidth-1:0] ref_q;      
  logic                       wr_acc;    

  assign wr_acc = we_a_i && rf_ready_o && (waddr_a_i != 5'd0) && (waddr_a_i <= 5'(NumArch));

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni)     ref_q <= '0;
    else if (wr_acc) ref_q[waddr_a_i] <= wdata_a_i;
  end

  logic [DataWidth-1:0] exp_a, exp_b;
  /* verilator lint_off CMPCONST */  // address hole only exists for RV32E
  assign exp_a = (raddr_a_i == 5'd0 || raddr_a_i > 5'(NumArch)) ? '0 : ref_q[raddr_a_i];
  assign exp_b = (raddr_b_i == 5'd0 || raddr_b_i > 5'(NumArch)) ? '0 : ref_q[raddr_b_i];
  /* verilator lint_on CMPCONST */

  // C cycle counting
  logic        busy;              
  logic        busy_q, hold_q, idle_q;
  logic        first_q;           
  logic [31:0] busy_cnt;           
  logic [31:0] run_cnt;           

  assign busy = rf_hold_o && !rf_ready_o;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      busy_q   <= 1'b1;            // busy/hold are 1 during reset: no false edge after release
      hold_q   <= 1'b1;
      idle_q   <= 1'b1;
      first_q  <= 1'b1;
      busy_cnt <= '0;
      run_cnt  <= '0;
    end else begin
      busy_q   <= busy;
      hold_q   <= rf_hold_o;
      idle_q   <= core_idle_i;
      busy_cnt <= busy      ? busy_cnt + 32'd1 : '0;
      run_cnt  <= rf_hold_o ? '0 : run_cnt + 32'd1;
      if (busy_q && !busy) first_q <= 1'b0;
    end
  end

  //(B)(C)(D) checks,count cycles
  always @(posedge clk_i) begin
    if (rst_ni) begin
      // (B) reads must match the reference model
      if (rf_ready_o) begin
        `SB_CHECK(rdata_a_o === exp_a,
                  $sformatf("port A x%0d = %h, expected %h", raddr_a_i, rdata_a_o, exp_a))
        `SB_CHECK(rdata_b_o === exp_b,
                  $sformatf("port B x%0d = %h, expected %h", raddr_b_i, rdata_b_o, exp_b))
        cov_rd_chk++;
      end

      // (C1) 
      if (busy_q && !busy) begin
        `SB_CHECK(busy_cnt == (first_q ? InitCyc : ReshCyc),
                  $sformatf("%s latency %0d cycles, expected %0d",
                            first_q ? "init" : "reshuffle", busy_cnt, first_q ? InitCyc : ReshCyc))
        if (first_q) cov_init++;
        else         cov_reshuf++;
      end

      if (HasReshuffle) begin
        // (C2) 
        if (!hold_q && rf_hold_o)
          `SB_CHECK(run_cnt == ReshufflePeriod,
                    $sformatf("S_RUN lasted %0d cycles, expected %0d", run_cnt, ReshufflePeriod))
        // (C3) 
        if (!busy_q && busy && !first_q)
          `SB_CHECK(idle_q, "reshuffle started while core_idle_i = 0")
        // (C4) 
        if (!rf_ready_o)
          `SB_CHECK(rf_hold_o, "rf_ready_o = 0 but rf_hold_o = 0")
      end

      // (D) 
      if (we_a_i && waddr_a_i == 5'd0)               cov_wr_x0++;
      if (we_a_i && !rf_ready_o && waddr_a_i != 5'd0) cov_wr_drop++;
      if (wr_acc) begin
        cov_wr_ok++;
        if (raddr_a_i == waddr_a_i || raddr_b_i == waddr_a_i) cov_raw++;  // read-during-write
        if (rf_hold_o) cov_wr_wait++;                                     // write in S_WAIT_IDLE
      end
      if (rf_hold_o && rf_ready_o && !core_idle_i) cov_busy_wait++;       // RF waits for the core
    end
  end
`ifndef FORMAL
  final begin
    int unsigned holes;
    holes = 0;
    $display("---- rf_scoreboard: coverage ----");
    $display("  read checks           : %0d", cov_rd_chk);
    $display("  writes accepted       : %0d", cov_wr_ok);
    $display("  writes dropped (busy) : %0d", cov_wr_drop);
    $display("  writes to x0          : %0d", cov_wr_x0);
    $display("  read-during-write     : %0d", cov_raw);
    $display("  init sequences        : %0d", cov_init);
    if (HasReshuffle) begin
      $display("  reshuffles            : %0d", cov_reshuf);
      $display("  writes in S_WAIT_IDLE : %0d", cov_wr_wait);
      $display("  cycles RF waits core  : %0d", cov_busy_wait);
    end
    if (CheckCoverage) begin
    if (cov_wr_ok == 0)   begin holes++; $display("  HOLE: no accepted write"); end
    if (cov_wr_drop == 0) begin holes++; $display("  HOLE: no write while busy"); end
    if (cov_wr_x0 == 0)   begin holes++; $display("  HOLE: no write to x0"); end
    if (cov_raw == 0)     begin holes++; $display("  HOLE: no read-during-write"); end
    if (cov_init < 2)     begin holes++; $display("  HOLE: < 2 init sequences (mid-run reset missing)"); end
   
    if (HasReshuffle) begin
      if (cov_reshuf < 2)    begin holes++; $display("  HOLE: < 2 reshuffles"); end
      if (cov_wr_wait == 0)  begin holes++; $display("  HOLE: no write in S_WAIT_IDLE"); end
      if (cov_busy_wait == 0) begin holes++; $display("  HOLE: RF never waited for a busy core"); end
    end
    end

    if (err_cnt == 0 && holes == 0) $display("\n*** PASS ***\n");
    else $display("\n*** FAIL: %0d errors, %0d coverage holes ***\n", err_cnt, holes);
  end

`endif
  `undef SB_CHECK
endmodule

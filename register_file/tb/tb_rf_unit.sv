
`timescale 1ns/1ps
module tb_rf_unit #(
  parameter int unsigned B               = 3,            
  parameter int unsigned NumDummy        = 8,            
  parameter bit          RV32E           = 1'b0,
  parameter logic [31:0] LfsrSeed        = 32'hACE1_2468,
  parameter int unsigned ReshufflePeriod = 64,            
  parameter bit          XorMask         = 1'b0          
);
  localparam int unsigned DataWidth = 32;
  localparam int unsigned NumArch   = RV32E ? 15 : 31;
  localparam int unsigned ND        = (B == 1) ? 0 : NumDummy;

  logic                 clk = 1'b0, rst_n;
  logic [4:0]           raddr_a, raddr_b, waddr;
  logic [DataWidth-1:0] wdata, rdata_a, rdata_b;
  logic                 we, core_idle, ready, hold;

  always #5 clk = ~clk;

  //DUT
  if (B == 1) begin : g_b1
    cve2_register_file_shuffle_b1 #(
      .RV32E (RV32E), .DataWidth (DataWidth), .LfsrSeed (LfsrSeed), .XorMask (XorMask)
    ) dut (
      .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0), .seed_i (LfsrSeed),
      .raddr_a_i (raddr_a), .rdata_a_o (rdata_a), .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
      .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we),
      .rf_ready_o (ready)
    );
    assign hold = ~ready;                 
  end else if (B == 2) begin : g_b2
    cve2_register_file_shuffle_b2 #(
      .RV32E (RV32E), .DataWidth (DataWidth), .NumDummy (NumDummy), .LfsrSeed (LfsrSeed),
      .XorMask (XorMask)
    ) dut (
      .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0), .seed_i (LfsrSeed),
      .raddr_a_i (raddr_a), .rdata_a_o (rdata_a), .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
      .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we),
      .rf_ready_o (ready)
    );
    assign hold = ~ready;
  end else begin : g_b3
    cve2_register_file_shuffle_b3 #(
      .RV32E (RV32E), .DataWidth (DataWidth), .NumDummy (NumDummy), .LfsrSeed (LfsrSeed),
      .ReshufflePeriod (ReshufflePeriod), .XorMask (XorMask)
    ) dut (
      .clk_i (clk), .rst_ni (rst_n), .test_en_i (1'b0), .seed_i (LfsrSeed),
      .raddr_a_i (raddr_a), .rdata_a_o (rdata_a), .raddr_b_i (raddr_b), .rdata_b_o (rdata_b),
      .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we),
      .core_idle_i (core_idle), .rf_ready_o (ready), .rf_hold_o (hold)
    );
  end

  //check
  rf_scoreboard #(
    .NumArch (NumArch), .NumDummy (ND), .DataWidth (DataWidth),
    .HasReshuffle (B == 3), .ReshufflePeriod (ReshufflePeriod),
    .XorMask (XorMask)
  ) u_sb (
    .clk_i (clk), .rst_ni (rst_n),
    .raddr_a_i (raddr_a), .raddr_b_i (raddr_b), .rdata_a_o (rdata_a), .rdata_b_o (rdata_b),
    .waddr_a_i (waddr), .wdata_a_i (wdata), .we_a_i (we),
    .core_idle_i (core_idle), .rf_ready_o (ready), .rf_hold_o (hold)
  );

  //core model
  int unsigned seed = 1, num_cycles = 5000, busy_left = 0, n;
  logic        in_wait = 1'b0;
  logic [4:0]  last_w  = 5'd1;            


  task automatic drive_cycle();
    logic [4:0] w;
    w = 5'($urandom);
    if ($urandom_range(0, 15) == 0)     w = 5'd0;    
    else if ($urandom_range(0, 3) == 0) w = last_w;  // ghi đè
    we      = 1'($urandom);
    waddr   = w;
    wdata   = $urandom;
    raddr_a = 5'($urandom);
    raddr_b = 5'($urandom);
    if ($urandom_range(0, 7) == 0) raddr_a = w;       
    if ($urandom_range(0, 7) == 0) raddr_b = last_w; // đọc khi đang ghi 
    if (we) last_w = w;

  // gia lap lantency của B3
    if (B == 3) begin
      if (hold && ready) begin
        if (!in_wait) begin
          in_wait   = 1'b1;
          busy_left = $urandom_range(0, 4);
        end else if (busy_left > 0) begin
          busy_left--;
        end
        core_idle = (busy_left == 0);
      end else begin
        in_wait   = 1'b0;
        core_idle = 1'($urandom);                   
      end
    end else begin
         core_idle = 1'b1;
    end
  endtask                                  

  logic ready_prev = 1'b0;                 // ready at the previous negedge

  //read data in portA ,portB 
  task automatic sweep_regs();
    we        = 1'b0;
    core_idle = 1'b1;
    for (int r = 0; r < 16; r++) begin
      raddr_a = 5'(r);
      raddr_b = 5'(r + 16);
      @(negedge clk);                      
    end
  endtask

  task automatic run_traffic(input int unsigned cycles);
    repeat (cycles) begin
      if (ready && !ready_prev) sweep_regs();   
      ready_prev = ready;
      drive_cycle();
      @(negedge clk);
    end
  endtask

  task automatic idle_inputs();
      we = 1'b0; waddr = '0; wdata = '0; raddr_a = '0; raddr_b = '0; core_idle = 1'b1;
  endtask
  // ---------------- test sequence ----------------
  initial begin
    void'($value$plusargs("seed=%d", seed));
    void'($value$plusargs("cycles=%d", num_cycles));
    void'($urandom(seed));                            // seed the stimulus RNG
    if ($test$plusargs("dump")) begin
      $dumpfile("tb_rf_unit.vcd");
      $dumpvars(0, tb_rf_unit);
    end
    if (B < 1 || B > 3) $fatal(1, "B must be 1, 2 or 3");
    $display("tb_rf_unit: B=%0d ND=%0d RV32E=%0d LfsrSeed=%h Period=%0d XorMask=%0d seed=%0d cycles=%0d",
             B, ND, RV32E, LfsrSeed, ReshufflePeriod, XorMask, seed, num_cycles);

    idle_inputs();
    rst_n = 1'b0;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;

    // phase 1: random traffic (starts during init on purpose)
    run_traffic(num_cycles);

    // phase 2: async reset at a random time inside the cycle, then traffic again
    #($urandom_range(1, 9));
    rst_n = 1'b0;
    idle_inputs();
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    run_traffic(num_cycles);

    // phase 3: stop traffic, wait until usable, read every register on both ports
    idle_inputs();
    n = 0;
    while (!(ready && !hold)) begin
      @(negedge clk);
      n++;
      if (n > 1000) $fatal(1, "RF never became ready");
    end
    for (int r = 0; r < 32; r++) begin
      raddr_a = 5'(r);
      raddr_b = 5'(31 - r);
      @(negedge clk);                                
    end

    $finish;                                         
  end

  initial begin
    #100ms;
    $fatal(1, "timeout");
  end

endmodule

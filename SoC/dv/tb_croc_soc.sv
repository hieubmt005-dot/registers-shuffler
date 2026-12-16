// Copyright 2024 ETH Zurich and University of Bologna.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51
//
// Authors:
// - Philippe Sauter <phsauter@iis.ee.ethz.ch>
// - Enrico Zelioli <ezelioli@iis.ee.ethz.ch>

// -----------------------------------------------------------------------------
// Local modifications (Croc-MTD):
//   - Adds a firmware-driven SoC copy-test mode selected by a simulator
//     plusarg and observes the firmware completion status via the debug path.
//   - Retains the existing Croc testbench and VIP integration.
//
// Interface:
//   +mtd_dual_copy enables the dedicated SoC copy-test scenario.
//   +mtd_status_addr=<hex> provides the firmware status-symbol address.
//
// Timing:
//   The test uses a bounded polling loop rather than assuming fixed transfer
//   latency; timeout or an error status terminates the simulation.
//
// Verification:
//   scripts/test_mtd_dual_soc_p1.sh
//   doc/design/verification/system-mtd-copy.md
// -----------------------------------------------------------------------------

//`define TRACE_WAVE
`include "../doc/registers-shuffler/baseline1_1/register_file/tb/rf_scoreboard.sv"
module tb_croc_soc #(
  parameter int unsigned GpioCount = 32
);

  import tb_croc_pkg::*;

  // Signals fully controlled by the VIP
  // use VIP functions/tasks to manipulate these signals
  logic rst_n;
  logic sys_clk;
  logic ref_clk;

  logic jtag_tck;
  logic jtag_trst_n;
  logic jtag_tms;
  logic jtag_tdi;
  logic jtag_tdo;

  logic uart_rx;
  logic uart_tx;

  // Signals partially controlled by the VIP
  logic [GpioCount-1:0] gpio_in;
  logic [GpioCount-1:0] gpio_out;
  logic [GpioCount-1:0] gpio_out_en;

  // Signals controlled by the testbench

  /////////////////////////////
  //  Command Line Arguments //
  /////////////////////////////

  string binary_path;

  initial begin
    // $value$plusargs defines what to look for (here +binary=...)
    if ($value$plusargs("binary=%s", binary_path)) begin
      $display("Running program: %s", binary_path);
    end else begin
      $display("No binary path provided. Running helloworld.");
      binary_path = "../sw/bin/helloworld.hex";
    end
  end

  ////////////
  //  VIP   //
  ////////////
  // Verification IP
  // - drives clocks and resets
  // - provides helper tasks and functions for JTAG, namely:
  //   - jtag_load_hex: loads a hex file into the DUT's memory
  //   - jtag_write_reg32: write 32-bit value to DUT
  //   - jtag_read_reg32: read 32-bit value from DUT
  //   - jtag_halt / jtag_resume: control core execution
  //   - jtag_wait_for_eoc: wait for end of code execution (core writes non-zero to status register)
  // - prints UART output to console (you can also write via uart_write_byte)
  // - internal GPIO loopback for helloworld test

  croc_vip #(
    .GpioCount ( GpioCount )
  ) i_vip (
    .rst_no        ( rst_n       ),
    .sys_clk_o     ( sys_clk     ),
    .ref_clk_o     ( ref_clk     ),
    .jtag_tck_o    ( jtag_tck    ),
    .jtag_trst_no  ( jtag_trst_n ),
    .jtag_tms_o    ( jtag_tms    ),
    .jtag_tdi_o    ( jtag_tdi    ),
    .jtag_tdo_i    ( jtag_tdo    ),
    .uart_rx_o     ( uart_rx     ),
    .uart_tx_i     ( uart_tx     ),
    .gpio_out_en_i ( gpio_out_en ),
    .gpio_out_i    ( gpio_out    ),
    .gpio_in_o     ( gpio_in     )
  );

  // RF LFSR seed: +rf_seed=<hex> (default = old fixed LfsrSeed), set before reset
  logic [31:0] rf_seed = 32'hACE1_2468;
  initial void'($value$plusargs("rf_seed=%h", rf_seed));

  ////////////
  //  DUT   //
  ////////////

  `ifdef TARGET_NETLIST_YOSYS
  \croc_soc$croc_chip.i_croc_soc i_croc_soc (
  `else
  croc_soc #(
    .GpioCount ( GpioCount )
  ) i_croc_soc (
  `endif
    .clk_i         ( sys_clk     ),
    .rst_ni        ( rst_n       ),
    .ref_clk_i     ( ref_clk     ),
    .testmode_i    ( 1'b0        ),
    .rf_seed_i     ( rf_seed     ),
    .status_o      (             ),
    .jtag_tck_i    ( jtag_tck    ),
    .jtag_tdi_i    ( jtag_tdi    ),
    .jtag_tdo_o    ( jtag_tdo    ),
    .jtag_tms_i    ( jtag_tms    ),
    .jtag_trst_ni  ( jtag_trst_n ),
    .uart_rx_i     ( uart_rx     ),
    .uart_tx_o     ( uart_tx     ),
    .gpio_i        ( gpio_in     ),
    .gpio_o        ( gpio_out    ),
    .gpio_out_en_o ( gpio_out_en )
  );

  /////////////////
  //  Testbench  //
  /////////////////

  logic [31:0] tb_data;

  // BP4-R1: require real overlap of Native DMA and AUX in the B3 DUT.
  // Excluded from B0/B1/B2 and all legacy builds at elaboration time.
`ifdef CROC_NATIVE_DMA_EN
`ifdef CROC_AUX_EN
  int unsigned bp4_dma_busy_cycles;
  int unsigned bp4_aux_busy_cycles;
  int unsigned bp4_overlap_cycles;
  int unsigned bp4_dma_grants;
  int unsigned bp4_aux_grants;
  int unsigned bp4_dma_grants_during_overlap;
  int unsigned bp4_aux_grants_during_overlap;
  always @(posedge sys_clk or negedge rst_n) begin
    if (!rst_n) begin
      bp4_dma_busy_cycles <= 0;
      bp4_aux_busy_cycles <= 0;
      bp4_overlap_cycles <= 0;
      bp4_dma_grants <= 0;
      bp4_aux_grants <= 0;
      bp4_dma_grants_during_overlap <= 0;
      bp4_aux_grants_during_overlap <= 0;
    end else if ($test$plusargs("bp4_concurrent_copy")) begin
      if (i_croc_soc.i_croc.idma_busy)
        bp4_dma_busy_cycles <= bp4_dma_busy_cycles + 1;
      if (i_croc_soc.i_croc.aux_busy)
        bp4_aux_busy_cycles <= bp4_aux_busy_cycles + 1;
      if (i_croc_soc.i_croc.idma_busy && i_croc_soc.i_croc.aux_busy)
        bp4_overlap_cycles <= bp4_overlap_cycles + 1;
      if (i_croc_soc.i_croc.xbar_mgr_obi_req[4].req &&
          i_croc_soc.i_croc.xbar_mgr_obi_rsp[4].gnt) begin
        bp4_dma_grants <= bp4_dma_grants + 1;
        if (i_croc_soc.i_croc.aux_busy)
          bp4_dma_grants_during_overlap <= bp4_dma_grants_during_overlap + 1;
      end
      if (i_croc_soc.i_croc.xbar_mgr_obi_req[6].req &&
          i_croc_soc.i_croc.xbar_mgr_obi_rsp[6].gnt) begin
        bp4_aux_grants <= bp4_aux_grants + 1;
        if (i_croc_soc.i_croc.idma_busy)
          bp4_aux_grants_during_overlap <= bp4_aux_grants_during_overlap + 1;
      end
    end
  end
`endif
`endif



  // BP4-R2 bounded starvation and bank-contention observation (B3 only).
`ifdef CROC_NATIVE_DMA_EN
`ifdef CROC_AUX_EN
  int unsigned r2_overlap, r2_same_bank_requests, r2_cpu_bank1_grants;
  int unsigned r2_grants_dma_w, r2_grants_dma_r, r2_grants_aux;
  int unsigned r2_stall_w, r2_stall_r, r2_stall_aux;
  int unsigned r2_max_stall_w, r2_max_stall_r, r2_max_stall_aux;
  wire r2_dma_busy = i_croc_soc.i_croc.idma_busy;
  wire r2_aux_busy = i_croc_soc.i_croc.aux_busy;
  wire r2_w_req = i_croc_soc.i_croc.xbar_mgr_obi_req[4].req;
  wire r2_r_req = i_croc_soc.i_croc.xbar_mgr_obi_req[5].req;
  wire r2_a_req = i_croc_soc.i_croc.xbar_mgr_obi_req[6].req;
  wire r2_w_gnt = i_croc_soc.i_croc.xbar_mgr_obi_rsp[4].gnt;
  wire r2_r_gnt = i_croc_soc.i_croc.xbar_mgr_obi_rsp[5].gnt;
  wire r2_a_gnt = i_croc_soc.i_croc.xbar_mgr_obi_rsp[6].gnt;
  wire r2_same_bank =
    (r2_w_req && r2_a_req &&
     i_croc_soc.i_croc.xbar_mgr_obi_req[4].a.addr[11] ==
     i_croc_soc.i_croc.xbar_mgr_obi_req[6].a.addr[11]) ||
    (r2_r_req && r2_a_req &&
     i_croc_soc.i_croc.xbar_mgr_obi_req[5].a.addr[11] ==
     i_croc_soc.i_croc.xbar_mgr_obi_req[6].a.addr[11]);
  always @(posedge sys_clk or negedge rst_n) begin
    if (!rst_n) begin
      r2_overlap <= 0;
      r2_same_bank_requests <= 0;
      r2_cpu_bank1_grants <= 0;
      r2_grants_dma_w <= 0; r2_grants_dma_r <= 0; r2_grants_aux <= 0;
      r2_stall_w <= 0; r2_stall_r <= 0; r2_stall_aux <= 0;
      r2_max_stall_w <= 0; r2_max_stall_r <= 0; r2_max_stall_aux <= 0;
    end else if ($test$plusargs("bp4_contention")) begin
      if (r2_dma_busy && r2_aux_busy) r2_overlap <= r2_overlap + 1;
      if (r2_dma_busy && r2_aux_busy && r2_same_bank)
        r2_same_bank_requests <= r2_same_bank_requests + 1;
      if ((r2_dma_busy || r2_aux_busy) &&
          i_croc_soc.i_croc.xbar_mgr_obi_req[2].req &&
          i_croc_soc.i_croc.xbar_mgr_obi_rsp[2].gnt &&
          i_croc_soc.i_croc.xbar_mgr_obi_req[2].a.addr[11] &&
          i_croc_soc.i_croc.xbar_mgr_obi_req[2].a.addr[31:12] == 20'h10000)
        r2_cpu_bank1_grants <= r2_cpu_bank1_grants + 1;
      if (r2_w_req && r2_w_gnt) r2_grants_dma_w <= r2_grants_dma_w + 1;
      if (r2_r_req && r2_r_gnt) r2_grants_dma_r <= r2_grants_dma_r + 1;
      if (r2_a_req && r2_a_gnt) r2_grants_aux <= r2_grants_aux + 1;
      if (r2_w_req && !r2_w_gnt) begin
        r2_stall_w <= r2_stall_w + 1;
        if (r2_stall_w + 1 > r2_max_stall_w) r2_max_stall_w <= r2_stall_w + 1;
      end else r2_stall_w <= 0;
      if (r2_r_req && !r2_r_gnt) begin
        r2_stall_r <= r2_stall_r + 1;
        if (r2_stall_r + 1 > r2_max_stall_r) r2_max_stall_r <= r2_stall_r + 1;
      end else r2_stall_r <= 0;
      if (r2_a_req && !r2_a_gnt) begin
        r2_stall_aux <= r2_stall_aux + 1;
        if (r2_stall_aux + 1 > r2_max_stall_aux) r2_max_stall_aux <= r2_stall_aux + 1;
      end else r2_stall_aux <= 0;
    end
  end
`endif
`endif

  // BP4-R3: rejected AUX commands must not generate memory transactions.
`ifdef CROC_AUX_EN
  int unsigned bp4_r3_aux_requests;
  int unsigned bp4_r3_aux_grants;
  always @(posedge sys_clk or negedge rst_n) begin
    if (!rst_n) begin
      bp4_r3_aux_requests <= 0;
      bp4_r3_aux_grants <= 0;
    end else if ($test$plusargs("bp4_negative_copy")) begin
      if (i_croc_soc.i_croc.aux_engine_obi_req.req)
        bp4_r3_aux_requests <= bp4_r3_aux_requests + 1;
      if (i_croc_soc.i_croc.aux_engine_obi_req.req &&
          i_croc_soc.i_croc.aux_engine_obi_rsp.gnt)
        bp4_r3_aux_grants <= bp4_r3_aux_grants + 1;
    end
  end
`endif

  initial begin
    $timeformat(-9, 0, "ns", 12); // 1: scale (ns=-9), 2: decimals, 3: suffix, 4: print-field width

    // wait for reset
    #ClkPeriodSys;

    #1us;
    if ($isunknown(jtag_tdo)) begin
      $fatal(1, "[JTAG] Output is unknown (X) after reset");
    end

    // init jtag
    i_vip.jtag_init();

    // write test value to sram
    i_vip.jtag_write_reg32(SramBaseAddr, 32'h1234_5678, 1'b1);

    // load binary to sram
    i_vip.jtag_load_hex(binary_path);

    // wake core from WFI by writing to CLINT msip
    $display("@%t | [CORE] Waking core via CLINT msip", $time);
    i_vip.jtag_write_reg32(ClintBaseAddr, 32'h1);

    // halt core
    i_vip.jtag_halt();

    // resume core
    i_vip.jtag_resume();

    // P1: MMIO-copy firmware deliberately loops forever on physical FPGA.
    // In simulation, poll its actual SRAM result symbol through JTAG instead
    // of waiting for the Hello World end-of-computation CSR.
    if ($test$plusargs("bp4_negative_copy")) begin : bp4_r3
`ifdef CROC_AUX_EN
      logic [31:0] status_addr;
      bit passed;
      if (!$value$plusargs("bp4_r3_status_addr=%h", status_addr) ||
          status_addr < 32'h1000_0000 || status_addr >= 32'h1000_1000 ||
          status_addr[1:0] != 2'b00)
        $fatal(1, "[BP4-R3] Invalid status symbol address");
      passed = 0;
      for (int unsigned tries = 0; tries < 4000; tries++) begin
        i_vip.jtag_read_reg32(status_addr, tb_data, 1);
        if (tb_data == 32'hB430_0001) begin
          passed = 1;
          break;
        end
        if ((tb_data & 32'hFFFF_0000) == 32'hB4E3_0000)
          $fatal(1, "[BP4-R3] FIRMWARE_FAIL status=%08h", tb_data);
      end
      if (!passed)
        $fatal(1, "[BP4-R3] TIMEOUT last=%08h", tb_data);
      $display("[BP4-R3] AUX_OBI rejected_requests=%0d grants=%0d",
               bp4_r3_aux_requests, bp4_r3_aux_grants);
      if (bp4_r3_aux_requests != 0 || bp4_r3_aux_grants != 0)
        $fatal(1, "[BP4-R3] REJECTED_COMMAND_GENERATED_OBI");
      $display("[BP4-R3] NEGATIVE_SOC_PASS status=%08h cases=8", tb_data);
`else
      $fatal(1, "[BP4-R3] Requires CROC_AUX_EN");
`endif
    end else if ($test$plusargs("bp4_contention")) begin : bp4_r2
`ifdef CROC_NATIVE_DMA_EN
`ifdef CROC_AUX_EN
      logic [31:0] status_addr;
      int unsigned scenario;
      bit completed;
      if (!$value$plusargs("bp4_r2_case=%d", scenario) || scenario < 1 || scenario > 3)
        $fatal(1, "[BP4-R2] Invalid +bp4_r2_case=1|2|3");
      if (!$value$plusargs("bp4_r2_status_addr=%h", status_addr) ||
          status_addr < 32'h1000_0000 || status_addr >= 32'h1000_1000 ||
          status_addr[1:0] != 2'b00)
        $fatal(1, "[BP4-R2] Invalid status symbol address");
      completed = 1'b0;
      for (int unsigned tries = 0; tries < 4000; tries++) begin
        i_vip.jtag_read_reg32(status_addr, tb_data, 1);
        if (tb_data == (32'hB420_0000 | scenario)) begin
          completed = 1'b1;
          break;
        end
        if ((tb_data & 32'hFFFF_0000) == 32'hB4E2_0000)
          $fatal(1, "[BP4-R2] FIRMWARE_FAIL case=%0d status=%08h", scenario, tb_data);
      end
      if (!completed)
        $fatal(1, "[BP4-R2] TIMEOUT case=%0d last=%08h", scenario, tb_data);
      $display("[BP4-R2] METRICS case=%0d overlap=%0d same_bank_requests=%0d cpu_bank1_grants=%0d",
        scenario, r2_overlap, r2_same_bank_requests, r2_cpu_bank1_grants);
      $display("[BP4-R2] GRANTS case=%0d dma_write=%0d dma_read=%0d aux=%0d",
        scenario, r2_grants_dma_w, r2_grants_dma_r, r2_grants_aux);
      $display("[BP4-R2] MAX_STALL case=%0d dma_write=%0d dma_read=%0d aux=%0d",
        scenario, r2_max_stall_w, r2_max_stall_r, r2_max_stall_aux);
      if (r2_overlap == 0 || r2_grants_dma_w == 0 ||
          r2_grants_dma_r == 0 || r2_grants_aux == 0)
        $fatal(1, "[BP4-R2] NO_PROGRESS_OR_OVERLAP case=%0d", scenario);
      if ((scenario == 1 || scenario == 2) && r2_same_bank_requests == 0)
        $fatal(1, "[BP4-R2] NO_SAME_BANK_CONTENTION case=%0d", scenario);
      if (scenario == 3 && r2_cpu_bank1_grants == 0)
        $fatal(1, "[BP4-R2] NO_CPU_BANK1_PROGRESS case=%0d", scenario);
      if (r2_max_stall_w > 512 || r2_max_stall_r > 512 ||
          r2_max_stall_aux > 512)
        $fatal(1, "[BP4-R2] STARVATION_BOUND_EXCEEDED case=%0d bound=512", scenario);
      $display("[BP4-R2] CONTENTION_CASE_PASS case=%0d status=%08h", scenario, tb_data);
`else
      $fatal(1, "[BP4-R2] Requires AUX");
`endif
`else
      $fatal(1, "[BP4-R2] Requires Native DMA");
`endif
    end else if ($test$plusargs("bp4_concurrent_copy")) begin : bp4_concurrent
`ifdef CROC_NATIVE_DMA_EN
`ifdef CROC_AUX_EN
      logic [31:0] status_addr;
      bit observed_result;
      if (!$value$plusargs("bp4_status_addr=%h", status_addr))
        $fatal(1, "[BP4-R1] Missing +bp4_status_addr=<ELF symbol address>");
      if (status_addr < 32'h1000_0000 || status_addr >= 32'h1000_1000 ||
          status_addr[1:0] != 2'b00)
        $fatal(1, "[BP4-R1] Invalid status address %08h", status_addr);
      observed_result = 1'b0;
      for (int unsigned tries = 0; tries < 4000; tries++) begin
        i_vip.jtag_read_reg32(status_addr, tb_data, 1);
        if (tb_data == 32'hB400_0001) begin
          observed_result = 1'b1;
          break;
        end
        if ((tb_data & 32'hFFF0_0000) == 32'hB4E0_0000)
          $fatal(1, "[BP4-R1] CONCURRENT_COPY_FAIL status=%08h", tb_data);
      end
      if (!observed_result)
        $fatal(1, "[BP4-R1] CONCURRENT_COPY_TIMEOUT last=%08h", tb_data);
      $display("[BP4-R1] BUSY_CYCLES dma=%0d aux=%0d overlap=%0d",
               bp4_dma_busy_cycles, bp4_aux_busy_cycles, bp4_overlap_cycles);
      $display("[BP4-R1] OBI_GRANTS dma_write=%0d aux=%0d dma_during_aux=%0d aux_during_dma=%0d",
               bp4_dma_grants, bp4_aux_grants,
               bp4_dma_grants_during_overlap, bp4_aux_grants_during_overlap);
      if (bp4_dma_busy_cycles == 0 || bp4_aux_busy_cycles == 0 ||
          bp4_overlap_cycles == 0 ||
          bp4_dma_grants_during_overlap == 0 ||
          bp4_aux_grants_during_overlap == 0)
        $fatal(1, "[BP4-R1] NO_CONCURRENT_ACTIVITY: both engines must transfer during overlap");
      $display("[BP4-R1] CONCURRENT_SOC_COPY_PASS status=%08h overlap=%0d",
               tb_data, bp4_overlap_cycles);
`else
      $fatal(1, "[BP4-R1] Requires CROC_AUX_EN=1");
`endif
`else
      $fatal(1, "[BP4-R1] Requires CROC_NATIVE_DMA_EN=1");
`endif
    end else if ($test$plusargs("aux_copy")) begin : baseline_aux_copy
      logic [31:0] status_addr;
      bit observed_result;
      if (!$value$plusargs("aux_status_addr=%h", status_addr))
        $fatal(1, "[BASELINE-AUX] Missing +aux_status_addr=<ELF symbol address>");
      if (status_addr < 32'h1000_0000 || status_addr >= 32'h1000_1000 ||
          status_addr[1:0] != 2'b00)
        $fatal(1, "[BASELINE-AUX] Invalid status address %08h", status_addr);
      observed_result = 1'b0;
      for (int unsigned tries = 0; tries < 2000; tries++) begin
        i_vip.jtag_read_reg32(status_addr, tb_data, 1);
        if (tb_data == 32'hD500_0001) begin
          $display("[BASELINE-AUX] AUX_SOC_COPY_PASS status=%08h", tb_data);
          observed_result = 1'b1;
          break;
        end
        if ((tb_data & 32'hFFF0_0000) == 32'hD5E0_0000)
          $fatal(1, "[BASELINE-AUX] AUX_SOC_COPY_FAIL status=%08h", tb_data);
      end
      if (!observed_result)
        $fatal(1, "[BASELINE-AUX] AUX_SOC_COPY_TIMEOUT last=%08h", tb_data);
    end else if ($test$plusargs("baseline_dma_copy")) begin : baseline_dma_copy
      logic [31:0] status_addr;
      bit observed_result;
      if (!$value$plusargs("dma_status_addr=%h", status_addr))
        $fatal(1, "[BASELINE-DMA] Missing +dma_status_addr=<ELF symbol address>");
      if (status_addr < 32'h1000_0000 || status_addr >= 32'h1000_1000 ||
          status_addr[1:0] != 2'b00)
        $fatal(1, "[BASELINE-DMA] Invalid status address %08h", status_addr);
      observed_result = 1'b0;
      for (int unsigned tries = 0; tries < 2000; tries++) begin
        i_vip.jtag_read_reg32(status_addr, tb_data, 1);
        if (tb_data == 32'hD400_0001) begin
          $display("[BASELINE-DMA] DMA_SOC_COPY_PASS status=%08h", tb_data);
          observed_result = 1'b1;
          break;
        end
        if ((tb_data & 32'hFFF0_0000) == 32'hD4E0_0000)
          $fatal(1, "[BASELINE-DMA] DMA_SOC_COPY_FAIL status=%08h", tb_data);
      end
      if (!observed_result)
        $fatal(1, "[BASELINE-DMA] DMA_SOC_COPY_TIMEOUT last=%08h", tb_data);
    end else if ($test$plusargs("mtd_dual_copy")) begin : p1_mtd_dual
      logic [31:0] status_addr;
      bit observed_result;
      if (!$value$plusargs("mtd_status_addr=%h", status_addr))
        $fatal(1, "[P1] Missing +mtd_status_addr=<ELF symbol address>");
      if (status_addr < 32'h1000_0000 || status_addr >= 32'h1000_1000
          || status_addr[1:0] != 2'b00)
        $fatal(1, "[P1] Invalid status address %08h", status_addr);
      $display("[P1] Polling g4_dual_status at %08h", status_addr);
      observed_result = 1'b0;
      for (int unsigned tries = 0; tries < 2000; tries++) begin
        i_vip.jtag_read_reg32(status_addr, tb_data, 1);
        if (tb_data == 32'hD400_0001) begin
          $display("[P1] MTD_DUAL_SOC_COPY_PASS status=%08h", tb_data);
          observed_result = 1'b1;
          break;
        end
        if ((tb_data & 32'hFFF0_0000) == 32'hD4E0_0000)
          $fatal(1, "[P1] MTD_DUAL_SOC_COPY_FAIL firmware_status=%08h", tb_data);
      end
      if (!observed_result)
        $fatal(1, "[P1] MTD_DUAL_SOC_COPY_TIMEOUT last_status=%08h", tb_data);
    end else begin
      // Legacy Hello/JTAG EOC behavior is unchanged.
      $display("@%t | [CORE] Wait for end of code...", $time);
      i_vip.jtag_wait_for_eoc(tb_data);
    end

    // finish simulation
    repeat(50) @(posedge sys_clk);
    $finish();
  end

  ////////////////
  //  Waveform  //
  ////////////////
  // start waveform dump at time 0, independent of stimuli
  initial begin
    `ifdef TRACE_WAVE
      $dumpfile("croc.vcd");
      $dumpvars(1, i_croc_soc);
      $dumpvars(0, i_croc_soc.i_croc.i_core_wrap.i_core.gen_rf_shuffle.register_file_i.u_ctrl);
    `endif
  end

  // flush waveform dump when simulation ends
  final begin
    `ifdef TRACE_WAVE
      $dumpflush;
    `endif
  end
  ////////////////////////////////////////////////
  //  Registers Shuffler: RF trace + final dump //
  ////////////////////////////////////////////////
  // Comment out the next line when RegFileShuffle = 0 (gen_rf_shuffle does not exist then)
  `define RF_SHUFFLE_MON
  // Keep the next line only when .RfXorMask = 1 in core_wrap.sv (u_mem.g_xor exists then)
  `define SOC_RF_XOR
`ifdef RF_SHUFFLE_MON
`ifndef TARGET_NETLIST_YOSYS
  `define RF i_croc_soc.i_croc.i_core_wrap.i_core.gen_rf_shuffle.register_file_i
  localparam int unsigned RfNumArch  = 31;


  int rf_fd;
  initial rf_fd = $fopen("rf_trace.log", "w");

  // 1) one line per write that really reaches the array (after ready / nil gating)
  always @(posedge sys_clk) begin
    if (`RF.u_mem.we_i)
      $fdisplay(rf_fd, "%0t\tW x%0d -> phys %0d = %h",
                $time, `RF.waddr_a_i, `RF.u_map.rd_phys_o, `RF.wdata_a_i);
  end

  // 2) mark the moment the RF becomes ready (end of shuffle + fill)
  always @(posedge `RF.rf_ready_o)
    $display("[RF] ready at %0t ns, lfsr = %h", $time, `RF.u_perm.lfsr_q);

  // XOR mask: 
  logic [31:0] rf_key;
`ifdef SOC_RF_XOR
  assign rf_key = `RF.u_mem.g_xor.u_xor.key_q;
`else
  assign rf_key = '0;
`endif

  // 3) full dump when the simulation ends ($finish)
  //    value = architectural value, stored = raw word in the flop array
  final begin
    $display("---- [RF] final dump (key = %h) ----", rf_key);
    $display("reg\tphys\tvalue\t\tstored");
    for (int k = 0; k < $size(`RF.u_perm.pos_q); k++)
      $display("%s%0d\t%0d\t%h\t%h",
               (k < RfNumArch) ? "x" : "d", (k < RfNumArch) ? k + 1 : k - RfNumArch,
               `RF.u_perm.pos_q[k],
               `RF.u_mem.mem_q[`RF.u_perm.pos_q[k]] ^ ((k < RfNumArch) ? rf_key : 32'h0),
               `RF.u_mem.mem_q[`RF.u_perm.pos_q[k]]);
    $fclose(rf_fd);
  end
   
`endif
`endif
`ifndef RF_SHUFFLE_MON
`ifndef TARGET_NETLIST_YOSYS
  final begin
    for (int k = 1; k <= 31; k++)
      $display("[ARCH] x%0d = %h", k,
               i_croc_soc.i_croc.i_core_wrap.i_core.gen_rf_ff.register_file_i.rf_reg_q[k]);
  end
`endif
`endif
`define SOC_RF_B3          // B0 | B1 | B2 | B3 : phải khớp .RfBaseline trong core_wrap.sv
  `include "../doc/registers-shuffler/baseline1_1/SoCbaseline1/dv/soc_rf_dv.svh"
endmodule

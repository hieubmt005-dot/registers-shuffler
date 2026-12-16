`ifndef TARGET_NETLIST_YOSYS

`ifdef SOC_RF_B0
  localparam int unsigned DvB = 0;
`elsif SOC_RF_B1
  localparam int unsigned DvB = 1;
`elsif SOC_RF_B2
  localparam int unsigned DvB = 2;
`elsif SOC_RF_B3
  localparam int unsigned DvB = 3;
`else
  localparam int unsigned DvB = 0;
  initial $fatal(1, "soc_rf_dv: define one of SOC_RF_B0..SOC_RF_B3");
`endif


`ifndef SOC_RF_ND
  `define SOC_RF_ND 8
`endif
`ifndef SOC_RF_PERIOD
  `define SOC_RF_PERIOD 1024
`endif
  localparam int unsigned DvNumDummy = (DvB == 1) ? 0 : `SOC_RF_ND;
  localparam int unsigned DvPeriod   = `SOC_RF_PERIOD;

`ifdef SOC_RF_XOR
  localparam bit          DvXorMask  = 1'b1;
`else
  localparam bit          DvXorMask  = 1'b0;
`endif

`define DV_CORE i_croc_soc.i_croc.i_core_wrap.i_core
`define DV_RF   `DV_CORE.gen_rf_shuffle.register_file_i

  logic dv_clk, dv_rst_n;
  assign dv_clk   = `DV_CORE.clk_i;
  assign dv_rst_n = `DV_CORE.rst_ni;

  int unsigned dv_err = 0;
`define DV_CHECK(cond, msg) \
  if (!(cond)) begin dv_err++; if (dv_err <= 20) $display("[%0t] SOC-DV ERROR: %s", $time, msg); end

  // ---------------- (1) per-cycle RF checker ----------------
`ifndef SOC_RF_B0
  logic dv_sb_idle, dv_sb_hold;
`ifdef SOC_RF_B3
  assign dv_sb_idle = `DV_RF.core_idle_i;
  assign dv_sb_hold = `DV_RF.rf_hold_o;
`else
  assign dv_sb_idle = 1'b1;
  assign dv_sb_hold = ~`DV_RF.rf_ready_o;
`endif
  rf_scoreboard #(
    .NumArch (31), .NumDummy (DvNumDummy), .DataWidth (32),
    .HasReshuffle (DvB == 3), .ReshufflePeriod (DvPeriod),
    .CheckCoverage (1'b0),                    // real software: no stimulus-coverage goals
    .XorMask (DvXorMask)
  ) u_soc_sb (
    .clk_i (dv_clk), .rst_ni (dv_rst_n),
    .raddr_a_i (`DV_RF.raddr_a_i), .raddr_b_i (`DV_RF.raddr_b_i),
    .rdata_a_o (`DV_RF.rdata_a_o), .rdata_b_o (`DV_RF.rdata_b_o),
    .waddr_a_i (`DV_RF.waddr_a_i), .wdata_a_i (`DV_RF.wdata_a_i), .we_a_i (`DV_RF.we_a_i),
    .core_idle_i (dv_sb_idle), .rf_ready_o (`DV_RF.rf_ready_o), .rf_hold_o (dv_sb_hold)
  );
`endif

  // ---------------- (2)(3)(4) ----------------
  logic        dv_hold_q = 1'b0, dv_vid_q = 1'b0, dv_busy_q = 1'b0;
  logic        dv_in_win = 1'b0, dv_win_done = 1'b0, dv_printed = 1'b0;
  logic [31:0] sig_arch  = 32'h811C_9DC5;    // FNV-1a offset basis
  logic [31:0] sig_timed = 32'h811C_9DC5;
  int unsigned n_wr = 0, n_st = 0, n_csr = 0;
  int unsigned win_cyc = 0, s_hold = 0, s_idle = 0, n_resh = 0;
  int          commit_fd = 0;

  // word-wise FNV-1a: order-sensitive, any changed commit changes the hash
  function automatic logic [31:0] fnv(input logic [31:0] h, input logic [31:0] x);
    return (h ^ x) * 32'h0100_0193;
  endfunction

  logic dv_st, dv_wr, dv_csr, dv_dbg, dv_busy;
  assign dv_st   = `DV_CORE.data_req_o && `DV_CORE.data_gnt_i && `DV_CORE.data_we_o;
  assign dv_wr   = `DV_CORE.rf_we_wb && (`DV_CORE.rf_waddr_wb != 5'd0);
  assign dv_csr  = (`DV_CORE.instr_rdata_id[6:0] == 7'h73);   // SYSTEM: csrr mcycle, ...
  assign dv_dbg  = `DV_CORE.debug_mode;
  assign dv_busy = `DV_CORE.rf_hold && !`DV_CORE.rf_ready;     // shuffle / reshuffle / fill

  initial if ($test$plusargs("commit_log")) commit_fd = $fopen("soc_commit.log", "w");

  task automatic dv_summary();
    $display("[SOC-DV] B=%0d window=%0d wr=%0d st=%0d csr=%0d sig_arch=%08h sig_timed=%08h hold=%0d idle=%0d reshuf=%0d errors=%0d done=%0d",
             DvB, win_cyc, n_wr, n_st, n_csr, sig_arch, sig_timed, s_hold, s_idle, n_resh, dv_err, dv_win_done);
    dv_printed = 1'b1;
  endtask

  always @(posedge dv_clk) begin
    if (dv_rst_n) begin
      // (2) handshake: values sampled at the edge = settled values of the last cycle
      `DV_CHECK(!`DV_CORE.rf_we_wb || `DV_CORE.rf_ready,
                "core wrote the RF while it was busy (write dropped)")
      `DV_CHECK(`DV_CORE.rf_ready || !`DV_CORE.instr_valid_id,
                "instruction in ID while the RF is busy")
      `DV_CHECK(!(dv_hold_q && !dv_vid_q && `DV_CORE.instr_valid_id),
                "new instruction entered ID during hold")

      // (4) window
      if (!dv_in_win && !dv_win_done && dv_st && `DV_CORE.data_addr_o == ClintBaseAddr)
        dv_in_win = 1'b1;

      if (dv_in_win && !dv_dbg) begin
        win_cyc++;
        if (`DV_CORE.rf_hold)                             s_hold++;
        if (`DV_CORE.rf_hold && !`DV_CORE.instr_valid_id) s_idle++;
        if (dv_busy && !dv_busy_q)                        n_resh++;

        // (3) commits, in program order
        if (dv_wr) begin
          if (dv_csr) n_csr++;
          else begin
            n_wr++;
            sig_arch = fnv(fnv(fnv(sig_arch, `DV_CORE.pc_id), 32'(`DV_CORE.rf_waddr_wb)),
                           `DV_CORE.rf_wdata_wb);
          end
          sig_timed = fnv(fnv(fnv(fnv(sig_timed, win_cyc), `DV_CORE.pc_id),
                              32'(`DV_CORE.rf_waddr_wb)), `DV_CORE.rf_wdata_wb);
          if (commit_fd != 0)
            $fdisplay(commit_fd, "%0d %s pc=%08h x%0d=%08h", win_cyc, dv_csr ? "C" : "W",
                      `DV_CORE.pc_id, `DV_CORE.rf_waddr_wb, `DV_CORE.rf_wdata_wb);
        end
        if (dv_st) begin
          n_st++;
          sig_arch  = fnv(fnv(fnv(sig_arch, `DV_CORE.data_addr_o), `DV_CORE.data_wdata_o),
                          32'(`DV_CORE.data_be_o));
          sig_timed = fnv(fnv(fnv(fnv(sig_timed, win_cyc), `DV_CORE.data_addr_o),
                              `DV_CORE.data_wdata_o), 32'(`DV_CORE.data_be_o));
          if (commit_fd != 0)
            $fdisplay(commit_fd, "%0d S pc=%08h [%08h]=%08h be=%h", win_cyc, `DV_CORE.pc_id,
                      `DV_CORE.data_addr_o, `DV_CORE.data_wdata_o, `DV_CORE.data_be_o);
          if (`DV_CORE.data_addr_o == CoreStatusAddr) begin   // end of code
            dv_in_win   = 1'b0;
            dv_win_done = 1'b1;
            dv_summary();
          end
        end
      end
    end
    dv_hold_q <= `DV_CORE.rf_hold;
    dv_vid_q  <= `DV_CORE.instr_valid_id;
    dv_busy_q <= dv_busy;
  end

  final begin
    if (!dv_printed) dv_summary();            // done=0 -> end of code never seen
    if (commit_fd != 0) $fclose(commit_fd);
  end

`undef DV_CHECK
`endif

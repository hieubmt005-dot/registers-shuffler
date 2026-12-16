// Croc SoC (CVE2 + shuffled RF) top for the AMD Kria KV260 (K26 SOM, ZynqMP).
// - Clock: PS pl_clk0 -> clk_wiz (inside the BD) -> 20 MHz soc_clk.
// - Reset: held until the MMCM locks; pl_resetn0 is NOT used (its state after
//   a JTAG load on a running Linux is not guaranteed).
// - Debug: Croc DM over BSCANE2 USER3/USER4 (dmi_bscane_tap, bender target bscane).
// - No package pins: UART/GPIO left unconnected for the first bring-up.
module croc_kv260 import croc_pkg::*; #(
  parameter logic [31:0] RfSeed    = 32'hACE1_2468, 
  parameter int unsigned GpioCount = 4
) ();

  // PS 
  logic soc_clk, clk_locked;

  ps_wrapper i_ps (
    .clk_20 ( soc_clk    ),
    .locked ( clk_locked )
  );


  logic rst_n;
  rstgen i_rstgen (
    .clk_i       ( soc_clk    ),
    .rst_ni      ( clk_locked ),
    .test_mode_i ( 1'b0       ),
    .rst_no      ( rst_n      ),
    .init_no     (            )
  );


  logic [15:0] cnt_q;
  logic        rtc_q;
  always_ff @(posedge soc_clk, negedge rst_n) begin
    if (!rst_n) begin
      cnt_q <= '0;
      rtc_q <= 1'b0;
    end else if (cnt_q == 16'd610) begin
      cnt_q <= '0;
      rtc_q <= ~rtc_q;
    end else begin
      cnt_q <= cnt_q + 16'd1;
    end
  end

  //SoC -
  croc_soc #(
    .GpioCount ( GpioCount )
  ) i_croc_soc (
    .clk_i         ( soc_clk ),
    .rst_ni        ( rst_n   ),
    .ref_clk_i     ( rtc_q   ),
    .testmode_i    ( 1'b0    ),
    .status_o      (         ),
    // BSCANE2 
    .jtag_tck_i    ( 1'b0    ),
    .jtag_tdi_i    ( 1'b0    ),
    .jtag_tdo_o    (         ),
    .jtag_tms_i    ( 1'b0    ),
    .jtag_trst_ni  ( 1'b1    ),
    .uart_rx_i     ( 1'b1    ),  
    .uart_tx_o     (         ),
    .gpio_i        ( '0      ),
    .gpio_o        (         ),
    .gpio_out_en_o (         ),
    .rf_seed_i     ( RfSeed  )
  );

endmodule

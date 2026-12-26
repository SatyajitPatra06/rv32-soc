// Async FIFO test: unrelated clocks with several frequency ratios, random
// enables, order and loss checks, plus a Gray-code property on both pointers.
module tb_async_fifo;
  localparam int N = 20000;
  logic wclk = 0, rclk = 0, rst_n = 0, winc = 0, rinc = 0, wfull, rempty;
  logic [15:0] wdata = 0, rdata, exp = 0;
  int wper = 5000, rper = 7300, got = 0, sent = 0, fulls = 0, empties = 0, errors = 0;
  always #(wper) wclk = ~wclk;
  always #(rper) rclk = ~rclk;

  async_fifo #(.WIDTH(16), .AW(3)) dut (.wclk, .wrst_n(rst_n), .winc, .wdata, .wfull,
                                        .rclk, .rrst_n(rst_n), .rinc, .rdata, .rempty);

  a_wgray: assert property (@(posedge wclk) disable iff (!rst_n) $countones(dut.wgray ^ $past(dut.wgray)) <= 1);
  a_rgray: assert property (@(posedge rclk) disable iff (!rst_n) $countones(dut.rgray ^ $past(dut.rgray)) <= 1);

  always @(posedge wclk) if (rst_n) begin
    if (winc && !wfull) begin sent <= sent + 1; wdata <= wdata + 1; end
    if (wfull) fulls <= fulls + 1;
    winc <= ($urandom_range(9, 0) < 7);
  end
  always @(posedge rclk) if (rst_n) begin
    if (rinc && !rempty) begin
      if (rdata !== exp) begin errors <= errors + 1; $display("FAIL got %0d expected %0d", rdata, exp); end
      exp <= exp + 1; got <= got + 1;
    end
    if (rempty) empties <= empties + 1;
    rinc <= ($urandom_range(9, 0) < 7);
  end
  initial begin
    #40000 rst_n = 1;
    wait (got > N / 3);     rper = 1900;              // reader much faster: runs empty
    wait (got > 2 * N / 3); rper = 13100; wper = 3700; // writer much faster: runs full
    wait (got > N);
    if (errors == 0 && fulls > 100 && empties > 100)
      $display("PASS async_fifo: %0d words in order, full seen %0d times, empty %0d times", got, fulls, empties);
    else $display("FAIL async_fifo errors=%0d fulls=%0d empties=%0d", errors, fulls, empties);
    $finish;
  end
endmodule

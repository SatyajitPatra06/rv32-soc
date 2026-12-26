package periph_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  localparam int UART_DIV = 2;                 // clocks per 16x tick during tests
  localparam int BIT_CLKS = 16 * UART_DIV;

  // ------------------------------------------------------------ transactions
  class axil_item extends uvm_sequence_item;
    rand bit        write;
    rand bit [15:0] addr;
    rand bit [31:0] data;
    rand bit [3:0]  strb;
    rand int unsigned aw_dly, w_dly, resp_dly, gap;
    bit [1:0] resp;
    `uvm_object_utils(axil_item)
    function new(string name = "axil_item"); super.new(name); endfunction
    constraint c_dly  { aw_dly inside {[0:5]}; w_dly inside {[0:5]}; resp_dly inside {[0:4]}; gap inside {[0:6]}; }
    constraint c_strb { strb dist {4'hF := 9, [4'h0:4'hE] :/ 1}; }
    // mostly real registers, sometimes bad offsets and unmapped windows
    constraint c_addr {
      addr[1:0] == 2'b00;
      addr[15:12] dist {0 := 40, 1 := 20, 2 := 30, [3:15] :/ 10};
      addr[11:0] dist {0 := 20, 4 := 20, 8 := 20, 12 := 20, 16 := 15, [20:4092] :/ 5};
    }
    function string convert2string();
      return $sformatf("%s %04h data=%08h strb=%h resp=%0d", write ? "WR" : "RD", addr, data, strb, resp);
    endfunction
  endclass

  class apb_item extends uvm_sequence_item;
    bit write, slverr; bit [2:0] sel; bit [11:0] addr; bit [31:0] data; bit [3:0] strb;
    `uvm_object_utils(apb_item)
    function new(string name = "apb_item"); super.new(name); endfunction
  endclass

  class uart_item extends uvm_sequence_item;
    rand bit [7:0] data;
    rand bit       bad_stop;
    rand int unsigned gap;
    constraint c { bad_stop dist {0 := 15, 1 := 1}; gap inside {[0:60]}; }
    `uvm_object_utils(uart_item)
    function new(string name = "uart_item"); super.new(name); endfunction
  endclass

  // ------------------------------------------------------------ AXI4-Lite agent
  // Reads and writes run on separate sequencers so that they overlap.
  class axil_driver extends uvm_driver #(axil_item);
    `uvm_component_utils(axil_driver)
    virtual axil_if vif;
    bit is_write;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual axil_if)::get(this, "", "axil", vif)) `uvm_fatal("CFG", "no axil_if")
    endfunction
    task run_phase(uvm_phase phase);
      if (is_write) begin vif.awvalid <= 0; vif.wvalid <= 0; vif.bready <= 0; vif.awaddr <= 0; vif.wdata <= 0; vif.wstrb <= 0; end
      else begin vif.arvalid <= 0; vif.rready <= 0; vif.araddr <= 0; end
      wait (vif.rst_n === 1'b1);
      forever begin
        seq_item_port.get_next_item(req);
        repeat (req.gap) @(posedge vif.clk);
        if (is_write) do_write(req); else do_read(req);
        seq_item_port.item_done();
      end
    endtask
    task do_write(axil_item t);
      fork
        begin
          repeat (t.aw_dly) @(posedge vif.clk);
          vif.awaddr <= t.addr; vif.awvalid <= 1;
          do @(posedge vif.clk); while (!vif.awready);
          vif.awvalid <= 0;
        end
        begin
          repeat (t.w_dly) @(posedge vif.clk);
          vif.wdata <= t.data; vif.wstrb <= t.strb; vif.wvalid <= 1;
          do @(posedge vif.clk); while (!vif.wready);
          vif.wvalid <= 0;
        end
      join
      repeat (t.resp_dly) @(posedge vif.clk);
      vif.bready <= 1;
      do @(posedge vif.clk); while (!vif.bvalid);
      t.resp = vif.bresp; vif.bready <= 0;
    endtask
    task do_read(axil_item t);
      vif.araddr <= t.addr; vif.arvalid <= 1;
      do @(posedge vif.clk); while (!vif.arready);
      vif.arvalid <= 0;
      repeat (t.resp_dly) @(posedge vif.clk);
      vif.rready <= 1;
      do @(posedge vif.clk); while (!vif.rvalid);
      t.data = vif.rdata; t.resp = vif.rresp; vif.rready <= 0;
    endtask
  endclass

  class axil_monitor extends uvm_monitor;
    `uvm_component_utils(axil_monitor)
    virtual axil_if vif;
    uvm_analysis_port #(axil_item) ap;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual axil_if)::get(this, "", "axil", vif)) `uvm_fatal("CFG", "no axil_if")
    endfunction
    task run_phase(uvm_phase phase);
      bit [15:0] awq[$], arq[$]; bit [35:0] wq[$];
      forever begin
        @(posedge vif.clk);
        if (vif.rst_n !== 1'b1) continue;
        if (vif.awvalid && vif.awready) awq.push_back(vif.awaddr);
        if (vif.wvalid && vif.wready)   wq.push_back({vif.wstrb, vif.wdata});
        if (vif.arvalid && vif.arready) arq.push_back(vif.araddr);
        if (vif.bvalid && vif.bready) begin
          axil_item t = axil_item::type_id::create("t");
          bit [35:0] w = wq.pop_front();
          t.write = 1; t.addr = awq.pop_front(); t.data = w[31:0]; t.strb = w[35:32]; t.resp = vif.bresp;
          ap.write(t);
        end
        if (vif.rvalid && vif.rready) begin
          axil_item t = axil_item::type_id::create("t");
          t.write = 0; t.addr = arq.pop_front(); t.data = vif.rdata; t.strb = 0; t.resp = vif.rresp;
          ap.write(t);
        end
      end
    endtask
  endclass

  // ------------------------------------------------------------ UART agent
  class uart_driver extends uvm_driver #(uart_item);
    `uvm_component_utils(uart_driver)
    virtual pins_if vif;
    uvm_analysis_port #(uart_item) ap;         // announces a frame just before it starts
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual pins_if)::get(this, "", "pins", vif)) `uvm_fatal("CFG", "no pins_if")
    endfunction
    task run_phase(uvm_phase phase);
      vif.uart_rx <= 1;
      forever begin
        seq_item_port.get_next_item(req);
        repeat (req.gap) @(posedge vif.clk);
        ap.write(req);
        vif.uart_rx <= 0; repeat (BIT_CLKS) @(posedge vif.clk);
        for (int i = 0; i < 8; i++) begin vif.uart_rx <= req.data[i]; repeat (BIT_CLKS) @(posedge vif.clk); end
        vif.uart_rx <= !req.bad_stop; repeat (BIT_CLKS) @(posedge vif.clk);
        vif.uart_rx <= 1; if (req.bad_stop) repeat (BIT_CLKS) @(posedge vif.clk);
        seq_item_port.item_done();
      end
    endtask
  endclass

  class uart_monitor extends uvm_monitor;      // decodes the TX pin
    `uvm_component_utils(uart_monitor)
    virtual pins_if vif;
    uvm_analysis_port #(uart_item) ap;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual pins_if)::get(this, "", "pins", vif)) `uvm_fatal("CFG", "no pins_if")
    endfunction
    task run_phase(uvm_phase phase);
      wait (vif.rst_n === 1'b1);
      forever begin
        uart_item t = uart_item::type_id::create("t");
        do @(posedge vif.clk); while (vif.uart_tx !== 1'b0);
        repeat (BIT_CLKS / 2) @(posedge vif.clk);
        for (int i = 0; i < 8; i++) begin repeat (BIT_CLKS) @(posedge vif.clk); t.data[i] = vif.uart_tx; end
        repeat (BIT_CLKS) @(posedge vif.clk);
        t.bad_stop = !vif.uart_tx;
        ap.write(t);
      end
    endtask
  endclass

  // ------------------------------------------------------------ APB monitor
  class apb_monitor extends uvm_monitor;
    `uvm_component_utils(apb_monitor)
    virtual apb_if vif;
    uvm_analysis_port #(apb_item) ap;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb", vif)) `uvm_fatal("CFG", "no apb_if")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if (vif.rst_n === 1'b1 && vif.penable && vif.pready) begin
          apb_item t = apb_item::type_id::create("t");
          t.write = vif.pwrite; t.slverr = vif.pslverr; t.sel = vif.psel; t.addr = vif.paddr;
          t.data = vif.pwrite ? vif.pwdata : vif.prdata; t.strb = vif.pstrb;
          ap.write(t);
        end
      end
    endtask
  endclass

  // ------------------------------------------------------------ timer reference model
  // Written from the register description: it counts down a number of clocks
  // to the next tick instead of copying the RTL's structure.
  class timer_model;
    bit en, periodic, ie, expired;
    bit [31:0] load, value; bit [15:0] pre; int unsigned to_tick;
    function void clock(bit wr, bit [11:0] a, bit [31:0] d);
      bit was_en = en, exp_now = 0;
      if (en) begin
        if (to_tick == 0) begin
          to_tick = pre;
          if (value <= 1) begin exp_now = 1; value = load; if (!periodic) en = 0; end
          else value--;
        end else to_tick--;
      end
      if (wr && a == 'hC && d[0]) expired = 0;
      if (exp_now) expired = 1;
      if (wr) case (a)
        'h00: begin {ie, periodic, en} = d[2:0]; if (!was_en && d[0]) to_tick = pre; end
        'h04: begin load = d; value = d; to_tick = pre; end
        'h10: begin pre = d[15:0]; to_tick = d[15:0]; end
        default: ;
      endcase
    endfunction
    function bit [31:0] read(bit [11:0] a);
      case (a)
        'h00: return {29'b0, ie, periodic, en};
        'h04: return load;
        'h08: return value;
        'h0C: return {31'b0, expired};
        'h10: return {16'b0, pre};
        default: return 0;
      endcase
    endfunction
  endclass

  // ------------------------------------------------------------ scoreboard
  `uvm_analysis_imp_decl(_axil)
  `uvm_analysis_imp_decl(_uart_tx)
  `uvm_analysis_imp_decl(_uart_rx)

  class scoreboard extends uvm_scoreboard;
    `uvm_component_utils(scoreboard)
    uvm_analysis_imp_axil    #(axil_item, scoreboard) axil_imp;
    uvm_analysis_imp_uart_tx #(uart_item, scoreboard) tx_imp;
    uvm_analysis_imp_uart_rx #(uart_item, scoreboard) rx_imp;
    virtual apb_if  apb;
    virtual pins_if pins;
    timer_model tm;
    apb_item apb_w[$], apb_r[$];
    bit [7:0] tx_exp[$], rx_exp[$];
    bit [15:0] div = 27; bit [1:0] uirqen;
    bit [7:0] g_out, g_oe, g_en, g_stat, g_h[3];
    int n_axil, n_tx, n_rx, n_timer_irq, rx_frames;
    bit lossy_rx;                               // set by the overrun test

    function new(string name, uvm_component parent);
      super.new(name, parent);
      axil_imp = new("axil_imp", this); tx_imp = new("tx_imp", this); rx_imp = new("rx_imp", this); tm = new;
    endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb", apb)) `uvm_fatal("CFG", "no apb_if")
      if (!uvm_config_db#(virtual pins_if)::get(this, "", "pins", pins)) `uvm_fatal("CFG", "no pins_if")
    endfunction

    // Is this access legal according to the register description?
    // 0 = legal, 1 = must fail, 2 = depends on FIFO timing
    function int expect_err(bit wr, bit [2:0] sel, bit [11:0] a, bit [3:0] s);
      bit partial = wr && s != 4'hF;
      case (sel)
        3'b001: return (a > 'h10 || a[1:0] != 0 || partial || (wr && a == 8)) ? 1 : 0;
        3'b100: return (a > 'h10 || a[1:0] != 0 || partial || (wr && a == 8)) ? 1 : 0;
        default: begin
          if (a > 'hC || a[1:0] != 0) return 1;
          if (a == 0) return (wr && !s[0]) ? 1 : 2;
          return partial ? 1 : 0;
        end
      endcase
    endfunction

    // One step per clock: check this cycle's APB access and interrupt pins
    // against the models, then advance the models.
    task run_phase(uvm_phase phase);
      bit irq_d;
      forever begin
        bit acc, wr; bit [31:0] got; int e;
        @(posedge apb.clk);
        if (apb.rst_n !== 1'b1) continue;
        acc = apb.penable && apb.pready; wr = 0; got = apb.prdata;

        if (pins.irq_timer !== (tm.expired && tm.ie)) `uvm_error("TIMER", "irq pin differs from model")
        if (pins.irq_timer && !irq_d) n_timer_irq++;
        irq_d = pins.irq_timer;
        if (pins.irq_gpio !== (|g_stat)) `uvm_error("GPIO", "irq pin differs from model")
        if (pins.gpio_out !== g_out || pins.gpio_oe !== g_oe) `uvm_error("GPIO", "output pins differ from model")

        if (acc) begin
          apb_item t = apb_item::type_id::create("t");
          t.write = apb.pwrite; t.slverr = apb.pslverr; t.sel = apb.psel; t.addr = apb.paddr;
          t.data = apb.pwrite ? apb.pwdata : apb.prdata; t.strb = apb.pstrb;
          if (t.write) apb_w.push_back(t); else apb_r.push_back(t);
          e = expect_err(t.write, t.sel, t.addr, t.strb);
          if (e != 2 && t.slverr != e[0]) `uvm_error("SLVERR", $sformatf("sel=%b addr=%h wr=%0b got %0b", t.sel, t.addr, t.write, t.slverr))
          wr = t.write && !t.slverr;
          if (!t.write && !t.slverr) check_read(t);
          if (wr && t.sel == 3'b010) case (t.addr)
            0: tx_exp.push_back(t.data[7:0]);
            8: div = t.data[15:0];
            12: uirqen = t.data[1:0];
            default: ;
          endcase
        end
        tm.clock(wr && apb.psel[0], apb.paddr, apb.pwdata);
        // GPIO: input passes two synchroniser flops, then an edge detector
        if (wr && apb.psel[2] && apb.paddr == 'h10) g_stat &= ~apb.pwdata[7:0];
        g_stat |= g_h[1] & ~g_h[2] & g_en;
        g_h[2] = g_h[1]; g_h[1] = g_h[0]; g_h[0] = pins.gpio_in;
        if (wr && apb.psel[2]) case (apb.paddr)
          0: g_out = apb.pwdata[7:0];
          4: g_oe = apb.pwdata[7:0];
          12: g_en = apb.pwdata[7:0];
          default: ;
        endcase
      end
    endtask

    function void check_read(apb_item t);
      bit [31:0] exp;
      case (t.sel)
        3'b001: exp = tm.read(t.addr);
        3'b100: case (t.addr)
          0: exp = g_out; 4: exp = g_oe; 8: exp = g_h[1]; 12: exp = g_en; default: exp = g_stat;
        endcase
        default: case (t.addr)
          0: begin
            if (rx_exp.size() == 0) begin `uvm_error("UART", "read returned a byte that was never sent") return; end
            exp = rx_exp.pop_front(); n_rx++;
          end
          8: exp = div; 12: exp = uirqen;
          default: return;                       // STATUS: checked by the directed tests
        endcase
      endcase
      if (t.data !== exp) `uvm_error("READ", $sformatf("sel=%b addr=%h got %08h expected %08h", t.sel, t.addr, t.data, exp))
    endfunction

    // The AXI side must agree with what happened on APB.
    function void write_axil(axil_item t);
      apb_item a;
      n_axil++;
      if (t.addr[15:12] > 2) begin
        if (t.resp != 2'b11) `uvm_error("DECERR", t.convert2string())
        return;
      end
      if ((t.write ? apb_w.size() : apb_r.size()) == 0) begin `uvm_error("BRIDGE", {"no APB access for ", t.convert2string()}) return; end
      a = t.write ? apb_w.pop_front() : apb_r.pop_front();
      if (a.sel != (3'b001 << t.addr[13:12]) || a.addr != t.addr[11:0] || (t.write && a.strb != t.strb) ||
          (a.data != t.data) || t.resp != (a.slverr ? 2'b10 : 2'b00))
        `uvm_error("BRIDGE", {"APB access differs from ", t.convert2string()})
    endfunction

    function void write_uart_tx(uart_item t);
      n_tx++;
      if (t.bad_stop) `uvm_error("UART", "bad stop bit on TX")
      if (tx_exp.size() == 0) `uvm_error("UART", "unexpected byte on TX")
      else begin
        bit [7:0] e = tx_exp.pop_front();
        if (e !== t.data) `uvm_error("UART", $sformatf("TX got %02h expected %02h", t.data, e))
      end
    endfunction
    function void write_uart_rx(uart_item t);
      rx_frames++;
      if (!t.bad_stop && !(lossy_rx && rx_exp.size() >= 8)) rx_exp.push_back(t.data);
    endfunction

    function void check_phase(uvm_phase phase);
      if (tx_exp.size() != 0) `uvm_error("UART", $sformatf("%0d bytes were never transmitted", tx_exp.size()))
      if (apb_w.size() + apb_r.size() != 0) `uvm_error("BRIDGE", "APB access without an AXI response")
      if (n_axil == 0) `uvm_error("EMPTY", "nothing was checked")
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("SCORE", $sformatf("checked %0d AXI transfers, %0d TX bytes, %0d RX bytes, %0d timer interrupts",
                n_axil, n_tx, n_rx, n_timer_irq), UVM_LOW)
    endfunction
  endclass

  // ------------------------------------------------------------ functional coverage
  class coverage extends uvm_subscriber #(axil_item);
    `uvm_component_utils(coverage)
    axil_item t;
    covergroup cg;
      cp_block: coverpoint t.addr[15:12] { bins timer = {0}; bins uart = {1}; bins gpio = {2}; bins unmapped = {[3:15]}; }
      cp_reg:   coverpoint t.addr[11:0]  { bins r0 = {0}; bins r4 = {4}; bins r8 = {8}; bins rc = {12}; bins r10 = {16}; bins bad = {[20:4095]}; }
      cp_dir:   coverpoint t.write       { bins rd = {0}; bins wr = {1}; }
      cp_resp:  coverpoint t.resp        { bins okay = {0}; bins slverr = {2}; bins decerr = {3}; }
      cp_strb:  coverpoint t.strb        { bins none = {0}; bins full = {15}; bins partial = {[1:14]}; }
      x_access: cross cp_block, cp_reg, cp_dir;
      x_resp:   cross cp_dir, cp_resp;
    endgroup
    function new(string name, uvm_component parent); super.new(name, parent); cg = new; endfunction
    function void write(axil_item t); this.t = t; cg.sample(); endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("COV", $sformatf("bus functional coverage in this run %.1f%%", cg.get_inst_coverage()), UVM_LOW)
    endfunction
  endclass

  // ------------------------------------------------------------ environment
  class env extends uvm_env;
    `uvm_component_utils(env)
    axil_driver wdrv, rdrv; uvm_sequencer #(axil_item) wsqr, rsqr; axil_monitor amon;
    uart_driver udrv; uvm_sequencer #(uart_item) usqr; uart_monitor umon;
    scoreboard sb; coverage cov;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      wdrv = axil_driver::type_id::create("wdrv", this); wdrv.is_write = 1;
      rdrv = axil_driver::type_id::create("rdrv", this);
      wsqr = uvm_sequencer#(axil_item)::type_id::create("wsqr", this);
      rsqr = uvm_sequencer#(axil_item)::type_id::create("rsqr", this);
      amon = axil_monitor::type_id::create("amon", this);
      udrv = uart_driver::type_id::create("udrv", this);
      usqr = uvm_sequencer#(uart_item)::type_id::create("usqr", this);
      umon = uart_monitor::type_id::create("umon", this);
      sb   = scoreboard::type_id::create("sb", this);
      cov  = coverage::type_id::create("cov", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      wdrv.seq_item_port.connect(wsqr.seq_item_export);
      rdrv.seq_item_port.connect(rsqr.seq_item_export);
      udrv.seq_item_port.connect(usqr.seq_item_export);
      amon.ap.connect(sb.axil_imp); amon.ap.connect(cov.analysis_export);
      umon.ap.connect(sb.tx_imp);   udrv.ap.connect(sb.rx_imp);
    endfunction
  endclass

  // ------------------------------------------------------------ sequences
  class reg_seq extends uvm_sequence #(axil_item);   // one directed access
    `uvm_object_utils(reg_seq)
    bit write; bit [15:0] addr; bit [31:0] data; bit [1:0] resp;
    function new(string name = "reg_seq"); super.new(name); endfunction
    task body();
      req = axil_item::type_id::create("req");
      start_item(req);
      if (!req.randomize()) `uvm_error("RND", "randomize failed")
      req.write = write; req.addr = addr; req.data = data; req.strb = write ? 4'hF : 4'h0;
      finish_item(req);
      data = req.data; resp = req.resp;
    endtask
  endclass

  class rand_seq extends uvm_sequence #(axil_item);
    `uvm_object_utils(rand_seq)
    bit write; int n = 500;
    function new(string name = "rand_seq"); super.new(name); endfunction
    task body();
      repeat (n) begin
        req = axil_item::type_id::create("req");
        start_item(req);
        if (!req.randomize() with {
              // keep the baud rate fixed and the timer busy instead of idle for 2^32 ticks
              !(addr == 16'h1008);
              (addr == 16'h0004) -> data < 60;
              (addr == 16'h0010) -> data < 5;
              (addr == 16'h0000) -> data[0] dist {1 := 4, 0 := 1};
            }) `uvm_error("RND", "randomize failed")
        req.write = write; if (!write) req.strb = 0;
        finish_item(req);
      end
    endtask
  endclass

  class uart_seq extends uvm_sequence #(uart_item);
    `uvm_object_utils(uart_seq)
    int n = 20; bit clean, burst;
    function new(string name = "uart_seq"); super.new(name); endfunction
    task body();
      repeat (n) begin
        req = uart_item::type_id::create("req");
        start_item(req);
        if (!req.randomize()) `uvm_error("RND", "randomize failed")
        if (clean) req.bad_stop = 0;
        if (burst) req.gap = 0;
        finish_item(req);
      end
    endtask
  endclass

  // ------------------------------------------------------------ tests
  class base_test extends uvm_test;
    `uvm_component_utils(base_test)
    env e; virtual pins_if pins;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      e = env::type_id::create("e", this);
      if (!uvm_config_db#(virtual pins_if)::get(this, "", "pins", pins)) `uvm_fatal("CFG", "no pins_if")
    endfunction
    task wr(bit [15:0] a, bit [31:0] d, bit [1:0] exp = 0);
      reg_seq s = reg_seq::type_id::create("s");
      s.write = 1; s.addr = a; s.data = d; s.start(e.wsqr);
      if (s.resp != exp) `uvm_error("RESP", $sformatf("write %h resp %0d expected %0d", a, s.resp, exp))
    endtask
    task rd(bit [15:0] a, output bit [31:0] d, input bit [1:0] exp = 0);
      reg_seq s = reg_seq::type_id::create("s");
      s.write = 0; s.addr = a; s.start(e.rsqr); d = s.data;
      if (s.resp != exp) `uvm_error("RESP", $sformatf("read %h resp %0d expected %0d", a, s.resp, exp))
    endtask
    task expect_bits(bit [15:0] a, bit [31:0] mask, bit [31:0] exp, string what);
      bit [31:0] d; rd(a, d);
      if ((d & mask) != exp) `uvm_error("CHECK", $sformatf("%s: got %08h", what, d & mask))
    endtask
    task clocks(int n); repeat (n) @(posedge pins.clk); endtask
    virtual task main_test(); endtask
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      wait (pins.rst_n === 1'b1); clocks(4);
      wr(16'h1008, UART_DIV);
      main_test();
      clocks(BIT_CLKS * 11 * 10);                // let the TX FIFO drain
      phase.drop_objection(this);
    endtask
    function void report_phase(uvm_phase phase);
      uvm_report_server s = uvm_report_server::get_server();
      if (s.get_severity_count(UVM_ERROR) + s.get_severity_count(UVM_FATAL) == 0) $display("UVM TEST PASSED %s", get_type_name());
      else $display("UVM TEST FAILED %s", get_type_name());
    endfunction
  endclass

  // overlapping random reads and writes, serial input and GPIO noise
  class random_test extends base_test;
    `uvm_component_utils(random_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task main_test();
      rand_seq w = rand_seq::type_id::create("w"), r = rand_seq::type_id::create("r");
      uart_seq u = uart_seq::type_id::create("u");
      bit stop;
      w.write = 1; w.n = 1500; r.n = 1500; u.n = 30;
      fork
        forever begin
          if (stop) break;
          clocks($urandom_range(20, 1)); pins.gpio_in <= $urandom;
        end
        begin
          fork w.start(e.wsqr); r.start(e.rsqr); u.start(e.usqr); join
          stop = 1;
        end
      join
    endtask
  endclass

  // exact expiry time, periodic reload, clear, mask, prescaler
  class timer_test extends base_test;
    `uvm_component_utils(timer_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task main_test();
      int unsigned n, p, t0, t1;
      repeat (12) begin
        n = $urandom_range(80, 20); p = $urandom_range(4, 0);
        wr(16'h0010, p); wr(16'h0004, n); wr(16'h0000, 3'b111);
        @(posedge pins.irq_timer); t0 = $time;
        wr(16'h000C, 1); expect_bits(16'h000C, 1, 0, "expired not cleared");
        @(posedge pins.irq_timer); t1 = $time;
        if ((t1 - t0) / 10 != n * (p + 1)) `uvm_error("PERIOD", $sformatf("period %0d clocks, expected %0d", (t1 - t0) / 10, n * (p + 1)))
        wr(16'h0000, 0); wr(16'h000C, 1);
        // one-shot must stop by itself
        wr(16'h0004, 10); wr(16'h0000, 3'b001); clocks(10 * (p + 1) + 20);
        expect_bits(16'h0000, 1, 0, "one-shot still enabled"); expect_bits(16'h000C, 1, 1, "one-shot did not expire");
        if (pins.irq_timer) `uvm_error("MASK", "irq raised while masked")
        wr(16'h000C, 1);
      end
    endtask
  endclass

  // FIFO limits, overrun, framing error, TX back-pressure
  class uart_test extends base_test;
    `uvm_component_utils(uart_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task main_test();
      uart_seq u; bit [31:0] d; uart_item bad;
      e.sb.lossy_rx = 1;
      rd(16'h1000, d, 2'b10);                                   // empty RX FIFO
      u = uart_seq::type_id::create("u"); u.n = 10; u.clean = 1; u.burst = 1; u.start(e.usqr);
      expect_bits(16'h1004, 32'h10C, 32'h10C, "overrun, rx_full, rx_valid");
      wr(16'h100C, 1); clocks(2); if (!pins.irq_uart) `uvm_error("IRQ", "no RX interrupt")
      repeat (8) rd(16'h1000, d);
      rd(16'h1000, d, 2'b10);
      if (pins.irq_uart) `uvm_error("IRQ", "RX interrupt stuck")
      wr(16'h1004, 32'h300); expect_bits(16'h1004, 32'h30C, 0, "flags not cleared");
      bad = uart_item::type_id::create("bad"); bad.data = 8'h3C; bad.bad_stop = 1;
      e.usqr.execute_item(bad);
      expect_bits(16'h1004, 32'h204, 32'h200, "framing error flag, byte dropped");
      // a low pulse shorter than half a bit is noise, not a start bit
      pins.uart_rx <= 0; clocks(BIT_CLKS / 4); pins.uart_rx <= 1; clocks(BIT_CLKS * 12);
      expect_bits(16'h1004, 32'h30C, 32'h200, "glitch was taken as a frame");
      // one byte moves straight to the shifter, so 9 fit and the 10th must fail
      for (int i = 0; i < 9; i++) wr(16'h1000, 32'h41 + i);
      expect_bits(16'h1004, 2, 2, "tx_full"); wr(16'h1000, 32'hFF, 2'b10);
      wr(16'h100C, 2); clocks(BIT_CLKS * 10 * 10); expect_bits(16'h1004, 32'h13, 1, "tx drained");
      if (!pins.irq_uart) `uvm_error("IRQ", "no TX empty interrupt")
      u = uart_seq::type_id::create("u2"); u.n = 6; u.clean = 1; u.start(e.usqr); repeat (6) rd(16'h1000, d);
    endtask
  endclass
endpackage

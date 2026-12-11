/*
 * Stereo I2S audio DAC with 1-bit delta-sigma outputs, for Tiny Tapeout.
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

// ---------------------------------------------------------------------------
// Delta-sigma modulator: turns a 16-bit number into a fast stream of 0s and 1s
// whose AVERAGE equals that number.
//
//   i1 = running total of (what we wanted - what the pin actually output)
//   i2 = running total of i1 (the "second order" part)
//
// If a total is positive the pin has been too low, so output 1 next; otherwise
// output 0. Deciding from i2 pushes more of the error above human hearing.
// ---------------------------------------------------------------------------
module delta_sigma (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               tick,         // take one step when 1
    input  wire               first_order,  // 0 = decide from i2, 1 = from i1
    input  wire signed [15:0] x,            // audio sample
    output reg                out
);
  reg signed [18:0] i1;
  reg signed [19:0] i2;

  // The decision: is the total positive (or zero)?
  wire y = first_order ? ~i1[18] : ~i2[19];

  // error = x - (what the pin output), where the pin counts as +65536 for 1
  // and -65536 for 0. Samples only reach +-32768, so the DAC runs at half
  // volume at most, which keeps a second-order loop safely stable.
  //
  // This needs no subtractor. In binary, x + 65536 just flips the sign bit of
  // a 17-bit x, and x - 65536 is the same bits with a 1 in front instead of 0.
  wire signed [17:0] error = {y, ~x[15], x};

  // Copy the top (sign) bit to bring numbers to the same width before adding.
  wire signed [18:0] n1 = i1 + {error[17], error};

  // The second stage subtracts the output twice over: 2 * 65536 = 1 << 17, so
  // only the bits from 17 upwards change. (y ? subtract 1 : add 1) up there.
  wire signed [2:0]  top   = {n1[18], n1[18:17]} + (y ? 3'b111 : 3'b001);
  wire signed [19:0] step2 = {top, n1[16:0]};

  always @(posedge clk) begin
    if (!rst_n) begin
      i1  <= 0;
      out <= 0;
    end else if (tick) begin
      i1  <= n1;
      out <= y;
    end
  end

  // In first-order mode i2 is unused, so hold it at 0 or it would overflow.
  always @(posedge clk) begin
    if (!rst_n || first_order) i2 <= 0;
    else if (tick)             i2 <= i2 + step2;
  end
endmodule


// ---------------------------------------------------------------------------
// I2S receiver: collects audio bits, one at a time, into 16-bit samples.
// Reads the first 16 bits of each slot, so 16-, 24- and 32-bit I2S all work.
// ---------------------------------------------------------------------------
module i2s_rx (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               bclk,   // bit clock
    input  wire               ws,     // word select: 0 = left, 1 = right
    input  wire               sd,     // serial data
    output reg signed [15:0]  left,
    output reg signed [15:0]  right
);
  // These wires change at random times relative to our clock. Passing each
  // through two flip-flops gives it time to settle to a clean 0 or 1.
  reg [2:0] bclk_s;
  reg [1:0] ws_s, sd_s;

  always @(posedge clk) begin
    if (!rst_n) begin
      bclk_s <= 0;
      ws_s   <= 0;
      sd_s   <= 0;
    end else begin
      bclk_s <= {bclk_s[1:0], bclk};
      ws_s   <= {ws_s[0], ws};
      sd_s   <= {sd_s[0], sd};
    end
  end

  wire bit_now = bclk_s[1] & ~bclk_s[2];  // bclk has just gone 0 -> 1
  wire ws_q    = ws_s[1];
  wire sd_q    = sd_s[1];

  reg [14:0] shift;
  reg [4:0]  count;    // bits received so far; 16 = done, ignore the rest
  reg        channel;

  always @(posedge clk) begin
    if (!rst_n) begin
      shift   <= 0;
      count   <= 16;
      channel <= 0;
      left    <= 0;
      right   <= 0;
    end else if (bit_now) begin
      if (!count[4]) begin
        shift <= {shift[13:0], sd_q};
        count <= count + 5'd1;
        if (count == 15) begin
          if (channel) right <= {shift, sd_q};
          else         left  <= {shift, sd_q};
        end
      end
      // In I2S, ws changes one bit EARLY: the new word starts on the next bit.
      if (ws_q != channel) begin
        channel <= ws_q;
        count   <= 0;
      end
    end
  end
endmodule


// ---------------------------------------------------------------------------
// Top level
// ---------------------------------------------------------------------------
module tt_um_yczzz_dac (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
  wire tone_en     = ui_in[3];
  wire first_order = ui_in[4];

  // Free-running counter: half-speed tick for the modulators, and test tone.
  // It repeats every 65536 clocks, so at 25 MHz the tone is 381 Hz.
  reg [15:0] counter;
  always @(posedge clk) begin
    if (!rst_n) counter <= 0;
    else        counter <= counter + 16'd1;
  end
  wire tick = counter[0];

  // Triangle wave: count up, then flip the bits so it counts back down.
  wire [14:0] ramp = counter[14:0] ^ {15{counter[15]}};
  // Flip the top bit so it is centred on zero; half volume.
  wire signed [15:0] tone = {~ramp[14], ~ramp[14], ramp[13:0]};

  wire signed [15:0] left, right;
  i2s_rx rx (
      .clk(clk), .rst_n(rst_n),
      .bclk(ui_in[0]), .ws(ui_in[1]), .sd(ui_in[2]),
      .left(left), .right(right)
  );

  wire signed [15:0] x_left  = tone_en ? tone : left;
  wire signed [15:0] x_right = tone_en ? tone : right;

  wire out_left, out_right;
  delta_sigma dsl (
      .clk(clk), .rst_n(rst_n), .tick(tick),
      .first_order(first_order), .x(x_left), .out(out_left)
  );
  delta_sigma dsr (
      .clk(clk), .rst_n(rst_n), .tick(tick),
      .first_order(first_order), .x(x_right), .out(out_right)
  );

  assign uo_out  = {6'b0, out_right, out_left};
  // Copies on uio[6] (left) and uio[7] (right): Tiny Tapeout's stereo audio
  // convention. The mono Audio Pmod plays uio[7], so the right channel.
  assign uio_out = {out_right, out_left, 6'b0};
  assign uio_oe  = 8'b1100_0000;

  wire _unused = &{ena, uio_in, ui_in[7:5], 1'b0};
endmodule

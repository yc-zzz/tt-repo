## How it works

This project turns digital audio into sound using pins that can only be on or off.

An I2S receiver collects left and right 16-bit samples. Each channel feeds a delta-sigma modulator, which switches its output pin at up to 12.5 MHz so that the pin's *average* voltage follows the audio. A resistor and capacitor outside the chip smooth the switching into that average.

The modulator keeps a running total of the difference between the sample and what the pin has output, and uses it to choose the next output bit. By default it uses a second running total as well (second order), which moves more of the error above the range of hearing. First-order mode is included so the two can be compared.

Samples swing the average between 25% and 75% of the supply, which keeps the second-order loop stable.

## How to test

Use a 25 MHz clock and reset the chip.

1. **Test tone:** set `ui[3]` to 1. Both outputs play a 381 Hz triangle wave with nothing else connected.
2. **Music:** set `ui[3]` to 0 and send standard I2S to `ui[0]` (BCLK), `ui[1]` (WS) and `ui[2]` (SD). Use 16-, 24- or 32-bit slots; the first 16 bits of each are used. BCLK must be no faster than about 4 MHz, so 48 kHz with 32-bit slots (3.072 MHz) works.
3. **Compare modulators:** set `ui[4]` to 1 for first order, 0 for second order.

## External hardware

For each channel, connect a 1 kOhm resistor from the output pin to a 10 nF capacitor, with the other end of the capacitor at ground (about 16 kHz cutoff). Take the sound from where they join, through a 10 uF capacitor (positive side toward the filter), into an **amplifier's line input**. Do not connect headphones or a speaker directly.

Copies of the outputs are on `uio[6]` (left) and `uio[7]` (right), following Tiny Tapeout's stereo audio convention. The mono Tiny Tapeout Audio Pmod plays `uio[7]`, the right channel; the test tone is the same on both.

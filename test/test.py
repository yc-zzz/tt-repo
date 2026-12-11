# SPDX-License-Identifier: Apache-2.0
# Checks the DAC only from its pins, so it also works on the gate-level netlist.

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

TONE, FIRST_ORDER = 1 << 3, 1 << 4


async def start(dut, ui=0):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    dut.ena.value = 1
    dut.ui_in.value = ui
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1


async def send_i2s(dut, left, right, slot_bits, frames=2, extra=0):
    """Send the same stereo sample a few times, as a real I2S source would."""
    words = [w << (slot_bits - 16) for w in (left & 0xFFFF, right & 0xFFFF)]
    total = 2 * slot_bits
    for n in range(frames * total + 1):      # +1 so the last bit is clocked in
        b = n % total
        sd = (words[b // slot_bits] >> (slot_bits - 1 - b % slot_bits)) & 1
        ws = int((b + 1) % total >= slot_bits)   # changes one bit early
        for bclk in (0, 1):
            dut.ui_in.value = extra | sd << 2 | ws << 1 | bclk
            await ClockCycles(dut.clk, 4)


async def average(dut, clocks):
    """Fraction of time each output is 1: what the external filter sees."""
    left = right = 0
    for _ in range(clocks):
        await ClockCycles(dut.clk, 1)
        v = int(dut.uo_out.value)
        left += v & 1
        right += v >> 1 & 1
        u = int(dut.uio_out.value)
        assert (u >> 6 & 1) == (v & 1) and (u >> 7 & 1) == (v >> 1 & 1)
    return left / clocks, right / clocks


def expected(sample):
    return 0.5 + sample / 65536 / 2


@cocotb.test()
async def test_i2s_levels(dut):
    await start(dut)
    assert int(dut.uio_oe.value) == 0xC0
    cases = [(16384, -8192), (-32768, 32767), (0, 0), (-1, 1), (21845, -21846)]
    for extra in (0, FIRST_ORDER, 0):        # also switch modes while running
        for slot_bits in (16, 24, 32):
            for l, r in cases:
                await send_i2s(dut, l, r, slot_bits, extra=extra)
                await ClockCycles(dut.clk, 200)
                got_l, got_r = await average(dut, 4096)
                assert abs(got_l - expected(l)) < 0.004, (extra, slot_bits, l, got_l)
                assert abs(got_r - expected(r)) < 0.004, (extra, slot_bits, r, got_r)


@cocotb.test()
async def test_tone(dut):
    await start(dut, ui=TONE)
    # One period is 65536 clocks: rises in the first half, falls in the second.
    levels = []
    for _ in range(8):
        left, right = await average(dut, 8192)
        assert abs(left - right) < 0.01
        levels.append(left)
    want = [expected(16384 * k) for k in (-.75, -.25, .25, .75, .75, .25, -.25, -.75)]
    for got, w in zip(levels, want):
        assert abs(got - w) < 0.01, (levels, want)

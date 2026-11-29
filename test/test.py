import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles


def pack_ctrl(dir=0, brake=0, en_out=0, dt_cfg=0, fault=0):
    return (
        (dir & 1)
        | ((brake & 1) << 1)
        | ((en_out & 1) << 2)
        | ((dt_cfg & 0xF) << 3)
        | ((fault & 1) << 7)
    )


async def step_and_check_safe(dut, cycles):
    """Advance N cycles while asserting AH&AL and BH&BL are never both 1."""
    for _ in range(cycles):
        await ClockCycles(dut.clk, 1)
        out = int(dut.uo_out.value)
        ah = (out >> 0) & 1
        al = (out >> 1) & 1
        bh = (out >> 2) & 1
        bl = (out >> 3) & 1
        assert not (ah and al), f"SHOOT-THROUGH ON LEG A! uo_out={out:08b}"
        assert not (bh and bl), f"SHOOT-THROUGH ON LEG B! uo_out={out:08b}"


@cocotb.test()
async def test_hbridge_pwm(dut):
    dut._log.info("Starting H-Bridge PWM + Dead-Time Controller test")

    clock = Clock(dut.clk, 20, units="ns")  # 50 MHz clock
    cocotb.start_soon(clock.start())

    # 1. Reset
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await step_and_check_safe(dut, 2)
    assert (int(dut.uo_out.value) & 0x0F) == 0, "Outputs must be 0 after reset"

    # 2. Forward mode: 50% duty (128), dead-time = 4 (5 blanking cycles)
    dut._log.info("Testing Forward PWM (duty=128, dt_cfg=4)")
    dut.ui_in.value = 128
    dut.uio_in.value = pack_ctrl(dir=0, brake=0, en_out=1, dt_cfg=4, fault=0)
    await step_and_check_safe(dut, 520)

    # 3. Reverse mode: 25% duty (64), dead-time = 7 (8 blanking cycles)
    dut._log.info("Testing Reverse PWM (duty=64, dt_cfg=7)")
    dut.ui_in.value = 64
    dut.uio_in.value = pack_ctrl(dir=1, brake=0, en_out=1, dt_cfg=7, fault=0)
    await step_and_check_safe(dut, 520)

    # 4. Active Brake mode
    dut._log.info("Testing Active Brake")
    dut.uio_in.value = pack_ctrl(dir=1, brake=1, en_out=1, dt_cfg=4, fault=0)
    await step_and_check_safe(dut, 20)
    out = int(dut.uo_out.value)
    assert (out & 0x0F) == 0b1010, f"Expected AL=1, BL=1 in brake, got {out & 0x0F:04b}"

    # 5. Fault (E-Stop)
    dut._log.info("Testing Emergency Fault Shutoff")
    dut.uio_in.value = pack_ctrl(dir=0, brake=0, en_out=1, dt_cfg=4, fault=1)
    await step_and_check_safe(dut, 2)
    assert (int(dut.uo_out.value) & 0x0F) == 0, "All FETs must shut off on fault"

    dut._log.info("All tests passed with zero shoot-through events!")
<!---
This file is used to generate your project datasheet. Please fill in the information below and delete any unused sections.
-->

## How it works

This ASIC implements an **8-bit complementary H-Bridge PWM controller with hardware-enforced programmable dead-time** designed to fit on a single 1×1 GF180MCU tile (~28 flip-flops).

Driving a brushed DC motor or inductive load with a full H-bridge requires turning four MOSFETs (`AH`, `AL`, `BH`, `BL`) on and off in complementary pairs. If the high-side and low-side switches on the same half-bridge conduct simultaneously—even for a few nanoseconds during a transition—they create a direct low-impedance short from power to ground (**shoot-through**).

The design prevents shoot-through in silicon using three pipelined stages:

1. **Glitch-Free PWM Generator:** An 8-bit free-running counter (`cnt`) sets a 256-cycle PWM period ($f_{\text{PWM}} = f_{\text{clk}} / 256$). The 8-bit duty cycle (`ui_in[7:0]`) is latched into a shadow register (`duty_reg`) only when `cnt == 0`, preventing mid-cycle glitches when the duty cycle changes dynamically.
2. **Mode Decoder:** Combinational logic translates `dir`, `brake`, `en_out`, and `fault` into target gate states for Leg A and Leg B:
   - **Fault (`fault = 1`) or Coast (`en_out = 0`):** All four outputs forced low.
   - **Active Brake (`brake = 1`):** Both low-side switches (`AL`, `BL`) enabled to short the motor terminals to ground.
   - **Forward (`dir = 0`):** Leg A runs complementary synchronous PWM (`AH = pwm_raw`, `AL = ~pwm_raw`) while Leg B holds `BL = 1`.
   - **Reverse (`dir = 1`):** Leg B runs complementary synchronous PWM (`BH = pwm_raw`, `BL = ~pwm_raw`) while Leg A holds `AL = 1`.
3. **Hardware Dead-Time Insertion:** Independent 4-bit countdown timers (`dt_a`, `dt_b`) guard each half-bridge. Turn-OFF is immediate on the next clock edge, while Turn-ON is blocked for `dt_cfg + 1` clock cycles (1 to 16 cycles). Combined with mutual-exclusion gating (`a_hi_req && !a_lo_req`), `AH`/`AL` and `BH`/`BL` can never assert simultaneously under any input sequence.

## How to test

1. Apply a system clock on `clk` (e.g., 50 MHz for a ~195.3 kHz PWM carrier, or a lower clock to match your MOSFET gate driver speed) and pulse `rst_n` low to clear all outputs.
2. Set `ui_in[7:0]` to `128` (50% duty cycle) and configure `uio_in`:
   - `en_out` (`uio_in[2]`) = `1`
   - `dir` (`uio_in[0]`) = `0` (Forward)
   - `brake` (`uio_in[1]`) = `0`
   - `fault` (`uio_in[7]`) = `0`
   - `dt_cfg` (`uio_in[6:3]`) = `4` (5 cycles of dead-time blanking)
3. Probe `uo_out[0]` (`AH`), `uo_out[1]` (`AL`), `uo_out[4]` (`pwm_raw`), and `uo_out[5]` (`dt_active`) with a logic analyzer:
   - Confirm `AH` and `AL` are complementary and never overlap.
   - Confirm `dt_active` pulses high for exactly `dt_cfg + 1` clock cycles on every switching edge.
4. Toggle `dir` to `1` and verify switching transfers cleanly to `BH` (`uo_out[2]`) and `BL` (`uo_out[3]`).
5. Assert `brake = 1` and verify `AL = 1, BL = 1, AH = 0, BH = 0`.
6. Assert `fault = 1` and verify all four gate outputs drop low immediately.

## External hardware

No external hardware is required.
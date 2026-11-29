# Building a Shoot-Through-Proof H-Bridge PWM Controller on GF180MCU

If you have ever built a brushed DC motor driver from scratch, you probably know how fast a bad H-bridge state can cook a board. Turn on the high-side and low-side MOSFETs on the same half-bridge at the same time even for a few tens of nanoseconds while one gate is still discharging and you short your supply rail straight to ground. That's shoot-through, and by the time a microcontroller realizes something went wrong, the magic smoke is already out.

For Hack Club's shared tapeout on the wafer.space GF180MCU Run 3 MPW, I designed an 8-bit H-Bridge PWM controller with hardware-enforced programmable dead-time** in Verilog. The whole thing fits inside a single 340 × 160 µm tile (~28 flip-flops) and guarantees non-overlapping gate drives directly in silicon.

Process: GlobalFoundries 180nm (GF180MCU) via Tiny Tapeout
Footprint: 1×1 tile

![alt text](gds_render.png)
![alt text](test.png)
![alt text](t1.png)
![alt text](t2.png)

## Why do dead-time in silicon?
Most motor controllers handle dead-time inside an MCU timer peripheral or with software delays. That works fine until a pin initializes in the wrong state, a timer gets misconfigured, or firmware hangs mid-transition.

Moving the dead-time logic into dedicated hardware solves a few things at once:

- Hard safety invariant: There is no input combination on `dir`, `brake`, `duty`, or `en_out` that can drive `AH` and `AL` (or `BH` and `BL`) high on the same clock cycle.
- Predictable timing: Dead-time scales cleanly with the system clock from 1 to 16 cycles (20 ns to 320 ns at 50 MHz).
- Simple external interface: A microcontroller or even a bank of DIP switches just feeds in an 8-bit duty cycle and a few control bits. The chip handles complementary switching, active braking, and fault shutoff on its own.

## Pinout

The design uses the standard Tiny Tapeout 24-pin interface: 8 dedicated inputs, 8 dedicated outputs, and all 8 bidirectional pins configured as inputs.

| Pin | Signal | Function |
|---|---|---|
| `ui_in[7:0]` | `duty[7:0]` | 8-bit PWM duty cycle (`0` = 0%, `255` = 100%) |
| `uio_in[0]` | `dir` | Direction (`0` = Forward / PWM Leg A, `1` = Reverse / PWM Leg B) |
| `uio_in[1]` | `brake` | Active low-side brake (`1` = `AL` and `BL` ON, `AH` and `BH` OFF) |
| `uio_in[2]` | `en_out` | Output enable (`0` = coast / all OFF, `1` = active) |
| `uio_in[6:3]` | `dt_cfg[3:0]` | Programmable dead-time (`dt_cfg + 1` clock cycles) |
| `uio_in[7]` | `fault` | Active-high emergency shutoff (immediately disables all 4 gates) |
| `uo_out[0]` | `AH` | Leg A high-side gate drive |
| `uo_out[1]` | `AL` | Leg A low-side gate drive |
| `uo_out[2]` | `BH` | Leg B high-side gate drive |
| `uo_out[3]` | `BL` | Leg B low-side gate drive |
| `uo_out[4]` | `pwm_raw` | Internal PWM before dead-time (for debugging / logic analyzer) |
| `uo_out[5]` | `dt_active` | High whenever an active leg is in a dead-time blanking gap |
| `uo_out[6]` | `cycle_tick` | 1-cycle pulse at the start of every 256-cycle PWM period |
| `uo_out[7]` | `fault_out` | Mirrors the `fault` input |


## How the Verilog is structured
Everything lives in `src/project.v` and breaks down into three blocks. Keeping it small matters on 180nm you don't have thousands of gates to burn on a single tile.

### 1. Shadow-registered PWM generator

An 8-bit counter (`cnt`) wraps every 256 clock cycles. Rather than comparing `cnt` directly against the live `ui_in` pins, `ui_in` gets latched into `duty_reg` only when `cnt == 0`:

Spending 8 extra flip-flops on a shadow register is worth it. Without one, changing ui_in halfway through a cycle can make cnt < ui_in bounce and spit out narrow runt pulses that gate drivers hate. Special-casing duty_reg == 255 also makes sure 255 gives a true 100% DC-high output instead of dipping low for one cycle out of 256.

### 2. Mode decoder
A combinational block turns the control inputs into requested gate states, evaluated in strict priority order:

fault or !en_out (highest priority): All four FETs requested OFF.

brake: Both low-side FETs (AL, BL) requested ON, shorting the motor terminals to ground to brake.

!dir (Forward): Leg A runs complementary PWM (a_hi_req = pwm_raw, a_lo_req = ~pwm_raw) while Leg B holds b_lo_req = 1.

dir (Reverse): Same thing flipped onto Leg B, with Leg A holding a_lo_req = 1.

### 3. Per-leg hardware dead-time guard
Both half-bridges have their own synchronous 4-bit countdown timer (dt_a and dt_b). Turn-off and turn-on are intentionally asymmetric:

Turning OFF is immediate. The moment an active output is no longer requested (for example, ah && !a_hi_req), it drops low on the next rising clock edge and loads dt_cfg into the timer.

Turning ON has to wait. As long as dt_a != 0, both ah and al stay forced low while dt_a counts down by 1 every clock. The opposite FET is only allowed to turn on once dt_a hits 0.

Because the cycle where the first FET turns off is already a blanking cycle, the actual gap between switches is dt_cfg + 1 clock cycles.

## Simulation & waveforms
I tested the design using Cocotb (test/test.py) with Icarus Verilog and inspected tb.vcd in GTKWave. The testbench walks through reset, forward PWM, reverse PWM, active brake, and emergency fault, checking on every single clock cycle that !(AH && AL) and !(BH && BL).

### 1. Dead-time blanking gap (zoomed in)
Here's what's happening on the falling edge of pwm_raw:

As soon as pwm_raw drops low, ah goes low on the next rising clock edge and loads dt_a <= 4 (dt_cfg = 4).

Since both ah and al are now 0 while en_out is high, dt_active immediately jumps high.

Over the next 4 clocks, dt_a counts down (4 -> 3 -> 2 -> 1 -> 0) with both gate drives held off.

On the 5th cycle (dt_a == 0), al finally turns on and dt_active drops back to 0. At 50 MHz, that 5-cycle gap is a clean 100 ns dead-time window.

### 2. Switching from forward to reverse
In Forward mode (duty = 128, 50%), ah and al toggle cleanly while bl stays high and bh stays low.

When dir flips to 1 and duty changes to 64 (25%), duty_reg holds off until the next cycle_tick before updating. Leg A goes through its dead-time timer and settles into al = 1, while Leg B takes over complementary 25% PWM switching.

### 3. Active brake and emergency fault
When brake asserts, any active high-side gate drops immediately. After dead-time finishes, both al and bl turn on (uo_out[3:0] = 4'b1010) to short the motor terminals to ground.

When fault goes high right after, it overrides braking immediately forcing AH, AL, BH, and BL all to 0 on the next clock edge and pulling fault_out high.

## Things I ran into (and trade-offs)
The off-by-one dead-time quirk: When I first wrote the counter, I assumed loading dt_cfg meant dt_cfg cycles of blanking. Stepping through GTKWave cycle by cycle made it obvious that the turn-off clock itself already leaves both switches low, so the real blanking window is dt_cfg + 1. I kept it that way on purpose even if dt_cfg is left at 0, you still get a guaranteed 1-cycle non-overlapping gap instead of zero dead-time.

Dedicating half the output pins to debug: Using 4 of the 8 output pins for pwm_raw, dt_active, cycle_tick, and fault_out felt slightly indulgent at first, but it paid off immediately in GTKWave. When the FPGA and logic analyzer show up, being able to probe dt_active right next to AH and AL will make hardware verification way faster.

Staying inside 180nm area limits: Keeping the PWM counter at 8 bits and skipping extras like an SPI register map kept the entire design down to 28 flip-flops, so LibreLane had plenty of room to route it on a single GF180MCU tile without timing headaches.

## What's next
Once the FPGA board and logic analyzer arrive, I'll flash the bitstream from the repo, probe AH/AL/BH/BL across different dt_cfg settings on real hardware, and submit the verified design for the shared GF180MCU tapeout.



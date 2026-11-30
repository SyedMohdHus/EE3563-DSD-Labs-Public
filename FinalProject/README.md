# Final Project: Ball and Beam Balancer

A ball rolls in a tube on a beam. An ultrasonic ping sensor at one end measures where the ball is, and a servo tilts the beam. The FPGA runs the whole control loop in hardware: it times the ping echo, filters the reading, runs a PID controller, and drives the servo pulse, so the ball settles at a target spot and comes back there after a push.

Top module `BBa`, built for the original Digilent Nexys 4.

## Aim

The design covers three levels of function:

1. **Servo control:** move the servo from the board switches.
2. **Ping reading:** read the sensor and show the echo count on the 7 segment display.
3. **Closed loop:** hold the ball at a target position with a feedback controller.

All three are in this one bitstream, picked with switches (see [Demo](#demo-the-three-levels)).

## Folder layout

```
FinalProject/
  src/           bba.v (top BBa), bcd_utils.vh, uart.v, vga_display.sv, font_rom.v, font_data.hex
  constraints/   BBa_Nexys4.xdc (Nexys 4 pins), vga_cdc.xdc (VGA clock crossing)
  sim/           uart_tb.v (UART testbench)
  scripts/       build_nexys4.tcl (one command build, makes build/BBa.bit)
  tools/         beam_live.py and Beam Live View.bat (live plot over USB)
```

## Hardware

| Part | Connection |
|------|------------|
| Board | Original Nexys 4 (2013), part `xc7a100tcsg324-1`, 100 MHz clock |
| Ping sensor (HC-SR04 style, RCWL-9610A, runs on 3.3 V) | Echo on **JB1**, Trig on **JB2**, power from a JA 3V3 pin, ground to a JA GND pin |
| DS3225 MG servo | Signal on **JA1**, power from the board's **5 V pin by the power jack**, ground to JA GND |
| USB | PROG/UART micro USB: programming and the 9600 baud data stream |
| VGA (optional) | Live screen of ball position and target |

Notes:

* The sensor runs on 3.3 V, so Echo goes straight to JB1. No divider, breadboard or extra supply is needed.
* Never power the servo from a Pmod 3V3 pin. It browns out the board and the servo jitters.
* If the board resets when the servo moves, USB can't give enough current. Use a 5 V 2 A adapter in the power jack and set JP3 to WALL.

## How the design works

Everything runs off the 100 MHz clock as one state machine in `bba.v`. One loop takes 60 ms: trigger the ping, time the echo, then step through the controller states and update the servo command.

### 1. Ping measurement

The FPGA sends a 10 us trigger pulse, then counts clock ticks while Echo is high. Sound takes about 58 us per cm there and back, so

$$
\text{distance (cm)} = \frac{\text{echo ticks}}{5800}
$$

Readings under 1 cm or over 60 cm are thrown out and the ping is repeated.

### 2. Calibration

On power up and on every BTNC press, the beam tilts toward the sensor for about 4 s (1.2 ms pulse), records where the ball stops, tilts the other way for about 4 s (1.8 ms), records that end, then levels for 1 s. Those two readings become the travel limits for moving the target. If the ball doesn't reach an end, the limits fall back to 2 cm and 57 cm.

### 3. Filtering

The sensor reads a ball sitting still as up to three different values about 1.3 cm apart, so the raw reading can't go straight into the controller.

* **Median of 3:** the position is the median of the last three valid pings, so one bad echo can't jerk the beam or spike the D term.
* **Smoothing:** each sample the position the controller uses moves 1/4 of the way toward the new median. That averages the noise out while the ball sits still. If the new reading is more than 1.5 cm away, the ball is really moving, so it jumps straight there and adds no lag.

### 4. PID controller

The error is target minus filtered position, in echo ticks. The servo command is

$$
\text{PWM} = \text{LEVEL} + K_p e + K_i \sum e + K_d \, \Delta e
$$

with gains stored as fixed point integers:

* $K_p = 30/256$
* $K_d = 90, 110, 130$ or $150$ over $256$, picked with sw9:8
* $K_i = 8/4096$ times 1, 2, 4 or 8, picked with sw12:11

The level point is 149,250 ticks (1.4925 ms). Logged runs showed the beam's true level sits a little under the nominal 150,000, so the controller works around that value. The PID output is clamped to plus or minus 10,000 ticks (0.1 ms) around level.

**D term noise fixes.** The D term uses the average of the last two error changes, and any change under 2 mm counts as zero. On top of that the servo command only moves when the new value differs from the current one by at least 250 ticks (2.5 us). Together these stopped the servo buzzing while the ball sat still. sw10 up turns all of this off (and the smoothing) to show the old behavior.

**Gated integral with anti windup (sw14).** The old I term added the error every sample and kept pushing after the ball passed the center, so the ball swung side to side. This one only learns a small, slow correction for a beam that isn't perfectly level or for friction near the center. It only adds up when all of these hold:

* the ball is within 3 cm of the target,
* the ball moved less than 0.5 cm since the last sample,
* the error is more than 0.6 cm (about one sensor step, so it doesn't add up sensor noise),
* the stuck ball bump is not running,
* the output is not already pinned at the clamp in the same direction.

Otherwise it holds its value. It is cleared when the ball is more than 6 cm away, when sw14 goes down, and on BTNC. It is capped so it can never add more than 2,000 ticks (20 us).

**Breakaway mode (sw7).** Logs showed a ball sitting 1 cm off for minutes with the I term at its cap, so friction sometimes needs more push. With sw7 up the cap rises to 6,000 ticks, the stored push is halved every sample the ball is rolling, and it is cleared the moment the ball crosses the target. It can push hard to unstick the ball without carrying that push past center. Off by default.

### 5. Stuck ball bump

Near the center the P term is too small to beat the ball's static friction. If the ball stays still (moves under 1 mm per sample) more than 1.5 cm from the target for 8 samples (about 0.5 s), the beam tilts firmly toward the center, 20,000 ticks from level, for 3 samples (about 180 ms), then the PID takes over again. sw13 up turns the bump off.

### 6. Servo PWM

`PWM_Gen` makes a pulse every 6 ms. The pulse width is the command in 10 ns ticks, limited to 100,000 to 200,000 ticks (1 ms to 2 ms). 150,000 (1.5 ms) is the nominal level.

### 7. Outputs

* **7 segment:** left 4 digits show the beam angle in degrees with one decimal (a minus sign on the far left when negative). Right 4 digits show the ball distance from the sensor in cm with one decimal. With sw15 up, all 8 digits show the raw echo count in hex.
* **LEDs:** LD0 I term on, LD1 I adding, LD2 I held, LD3 I at its cap, LD4 bump running, LD7 ball centered.
* **USB serial (9600 baud):** an 8 byte frame about 16.7 times a second: `AA`, status, position / 8, target / 8, servo PWM / 4. The low status bits are bump, I on, I adding. The board also accepts one letter test commands: `r` / `l` move the target, `c` back to center, `b` / `n` breakaway on / back to sw7, `0` to `3` pick Kd, `k` back to sw9:8, `4` to `7` pick Ki, `j` back to sw12:11.
* **VGA:** live plot of ball position and target with a scrolling banner.

## Controls

| Control | Does |
|---------|------|
| **sw15** up | Manual servo mode: sw6:1 set the pulse directly, 7 segment shows the echo count in hex |
| **sw6:1** | Manual pulse, $100{,}000 + 1587 \times \text{sw[6:1]}$ ticks (all down 1.0 ms, all up about 2.0 ms) |
| **sw14** up | Integral term on (down is plain PD) |
| **sw13** up | Stuck ball bump off |
| **sw12:11** | I strength: 00 x1, 01 x2, 10 x4, 11 x8 |
| **sw10** up | Old D term: smoothing, D noise gate and output deadband off |
| **sw9:8** | D strength: 00 = 90, 01 = 110, 10 = 130, 11 = 150 (over 256) |
| **sw7** up | Breakaway I mode |
| **sw0** up | Lets BTNL / BTNR move the target. Down holds the target at center (29.5 cm) |
| **BTNR / BTNL** | Move the target 1 cm away from / toward the sensor (with sw0 up) |
| **BTNC** | Recalibrate: reruns the 9 s calibration and clears the controller |
| **CPU RESET** | Resets only the UART and VGA clock |

A good starting point for the demo is every switch down except sw14 up.

## Demo: the three levels

**Level 1, servo control.** Flip sw15 up. Change sw6:1 and the beam moves: all down is a 1.0 ms pulse, all up is about 2.0 ms, and every step in between is about 16 us.

**Level 2, ping reading.** Keep sw15 up. The 7 segment now shows the echo count of the last valid ping in hex (10 ns ticks). Move the ball by hand and the count follows. To turn it into cm, convert to decimal and divide by 5800, for example `29C5C` hex is 171,100 ticks, which is 29.5 cm.

**Level 3, closed loop.** Flip sw15 down, sw14 up, ball in the tube, press BTNC. After the 9 s calibration the ball settles near 29.5 cm. Then show:

* Push the ball off center and it comes back.
* sw0 up, then BTNR / BTNL: the target moves 1 cm per press and the ball follows.
* Optional comparisons: sw14 down (no integral), sw10 up (old D term, the servo buzzes), sw13 up (no bump, the ball can stop off center).

## Measured results

From logged runs on the beam with this build (sw14 up, other switches down):

| Measure | Result |
|---------|--------|
| Error at rest | within 0.1 to 0.3 cm of the target |
| Servo at rest | no jitter |
| Overshoot after a push from one end | 4 to 10 cm past center |
| Settling time after a push | about 7 s |

## Build and program

### Build

From the `FinalProject` folder, with Vivado on the path:

```
vivado -mode batch -source scripts/build_nexys4.tcl
```

The script makes the 25.2 MHz pixel clock IP fresh, reads the sources and both constraint files, runs synthesis and implementation, and writes `build/BBa.bit` plus `build/timing_summary.txt`. Timing should show WNS of 0 or more.

To build in the GUI instead: new RTL project for part `xc7a100tcsg324-1`, add everything in `src/` as design sources (`vga_display.sv` is SystemVerilog, `font_data.hex` must be in the project), add both files in `constraints/`, add a Clocking Wizard IP named `clk_wiz_0` with a 100 MHz input, a 25.2 MHz `clk_out1`, an active high reset and a locked output, set `BBa` as top, then Generate Bitstream.

### Program

1. Wire the servo and sensor with the board off (see [Hardware](#hardware)).
2. Plug in the PROG/UART micro USB and switch the board on.
3. Vivado: Open Hardware Manager, Open Target, Auto Connect, Program Device, pick `BBa.bit`, Program.
4. The DONE LED lights and the display shows numbers. Set the switches, put the ball in the tube, press BTNC.

The design is lost at power off, so program again after every power cycle.

### Simulation

`sim/uart_tb.v` checks the UART transmitter and receiver at a fast bit rate. Add it with `uart.v` as a simulation source and run behavioral simulation. The ping and servo loop runs in 60 ms steps, which is too slow to simulate usefully, so it is tested on the board.

## Live view

`tools/beam_live.py` plots the beam live from the USB serial stream: raw and filtered ball distance, the target, the beam angle and the servo pulse, plus a status line showing calibrating or balancing, the error, and when the I term or the bump is active.

```
pip install pyserial matplotlib
python tools/beam_live.py COM3
```

Or double click `tools/Beam Live View.bat`. Use the COM port the board shows in Device Manager under Ports. Only one program can have the port open at a time.

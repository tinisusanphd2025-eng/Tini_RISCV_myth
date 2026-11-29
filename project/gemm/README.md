# Project: GEMM on the RVMYTH RISC-V CPU

Goal: run a matrix multiply (GEMM) written in C on the RVMYTH CPU built in the workshop, and compare a **non-pipelined** (3-cycle) and a **pipelined** version of the CPU: latency, branch misses and penalty cycles.

## Files

| File | What it is |
|---|---|
| [`gemm.c`](gemm.c) | 2×2 GEMM in bare-metal C (no libraries, shift-add multiply) |
| [`gemm.dump`](gemm.dump) | Disassembly of the compiled program (57 RV32I instructions) |
| [`to_m4asm.py`](to_m4asm.py) | Converts the disassembly into RVMYTH `m4_asm(...)` lines and simulates it |
| [`gemm_program.tlv`](gemm_program.tlv) | Generated test program to paste into the RVMYTH shell |
| [`gemm_pipelined.tlv`](gemm_pipelined.tlv) | **Complete Makerchip file:** pipelined RVMYTH CPU + GEMM program + counters |
| [`gemm_3cycle.tlv`](gemm_3cycle.tlv) | **Complete Makerchip file:** non-pipelined (3-cycle) RVMYTH CPU + GEMM program + counters |

## Step 1 – Write GEMM in C for a bare RV32I CPU

C = A × B with 2×2 matrices. Design choices forced by RVMYTH:

| RVMYTH limit | Solution in `gemm.c` |
|---|---|
| RV32I has no `MUL` | `mul()` uses shift-and-add |
| Data memory is only 16 words | 2×2 matrices: A = words 0–3, B = 4–7, C = 8–11 |
| No OS, no `printf`, no loader | Matrices initialised with stores; result stays in memory |
| No stack set up | No function calls (`mul` is inlined) |
| Program must end | Final `while (1);` → `jal x0, 0` self-loop |

A = [1 2; 3 4], B = [5 6; 7 8] → expected **C = [19 22; 43 50]**.

## Step 2 – Compile to RISC-V assembly

```bash
clang --target=riscv32 -march=rv32i -mabi=ilp32 -O1 -nostdlib -ffreestanding -fno-pic \
      -fuse-ld=lld -Wl,-Ttext=0 -Wl,-e,_start gemm.c -o gemm.elf
llvm-objdump -d --no-show-raw-insn -M no-aliases gemm.elf | tail -n +7 > gemm.dump
```

With the workshop VM's GCC the equivalent is:

```bash
riscv64-unknown-elf-gcc -O1 -march=rv32i -mabi=ilp32 -nostdlib -ffreestanding \
      -Wl,-Ttext=0 -Wl,-e,_start gemm.c -o gemm.elf
riscv64-unknown-elf-objdump -d -M no-aliases gemm.elf
```

Check that the code uses only RV32I and has no `call` to library functions (e.g. `__mulsi3`). This program uses: ADDI, ADD, AND, SLLI, SRAI, LW, SW, BEQ, BNE, JAL.

### Compiled in the workshop VM (GCC)

The same `gemm.c` compiled in the workshop Ubuntu VM with the RISC-V GCC toolchain:

```bash
riscv64-unknown-elf-gcc -O1 -march=rv32i -mabi=ilp32 -S gemm.c -o gemm.s
cat gemm.s
```

Full output: [`gemm_gcc.s`](gemm_gcc.s) (SiFive GCC 8.3.0, `.attribute arch, "rv32i2p0"` = pure RV32I).

How the C code maps to the GCC assembly:

| C code | GCC assembly |
|---|---|
| `A[0] = 1; … B[3] = 8;` | `li a5,1` + `sw a5,0(zero)` … `sw a5,28(zero)`: 8 stores to addresses 0x00–0x1c |
| `for (i …)` / `for (j …)` / `for (k …)` | loop counters in `a1`, `a0`, `a6`/`t3`; loop exits with `beq` (`.L14`, `.L7`, `.L8`) |
| `A[i*N+k]`, `B[k*N+j]` | `lw a4,0(a6)` and `lw a5,0(t3)`; pointers step by 4 (A row) and 8 (B column) |
| `mul()`: `if (b & 1) result += a;` | `andi a3,a5,1` / `beq a3,zero,.L4` / `add a2,a2,a4` |
| `a <<= 1; b >>= 1;` | `slli a4,a4,1` / `srai a5,a5,1` |
| `while (b != 0)` | `beq a5,zero,.L3` |
| `sum += …` | `add t1,t1,a2` |
| `C[i*N+j] = sum;` | `add a5,t6,a0` / `sw t1,0(a5)` (address = t6 + a0 = 0x20 + 8·i + 4·j) |
| `while (1) ;` | `.L8: j .L8` (jump to itself) |

`li`, `mv` and `j` are assembler pseudo-instructions (`addi rd, x0, imm`, `addi rd, rs, 0` and `jal x0, label`), so the code uses only RV32I base instructions: ADDI, ADD, ANDI, SLLI, SRAI, LW, SW, BEQ, JAL. No `MUL` and no library calls appear, as required for RVMYTH.

GCC and clang (used for `gemm.dump` and the RVMYTH test program) produce different but equivalent code: e.g. GCC tests the low bit with `andi` + `beq`, clang uses a branch-free `slli`/`srai`/`and` mask. Both compute C = [19 22; 43 50].

## Step 3 – Convert to an RVMYTH test program

```bash
python3 to_m4asm.py gemm.dump > gemm_program.tlv
```

The script maps ABI register names to numbers (a0 → r10 …), writes immediates in binary, converts branch/jump targets to PC-relative offsets, and uses the operand order of the `m4_asm` macros:

| Type | Format |
|---|---|
| R | `m4_asm(ADD, rd, rs1, rs2)` |
| I / load | `m4_asm(ADDI, rd, rs1, imm12)`, `m4_asm(LW, rd, rs1, imm12)` |
| Shift | `m4_asm(SLLI, rd, rs1, shamt5)` |
| Store | `m4_asm(SW, rs1_base, rs2_data, imm12)` |
| Branch | `m4_asm(BNE, rs1, rs2, imm13)` |
| JAL | `m4_asm(JAL, rd, imm[20:1])` (20 bits) |

It also simulates the program (golden model): **C = [19, 22, 43, 50]** ✓.

## Step 4 – Run on RVMYTH

1. Finish the Day 5 CPU (complete ALU, loads/stores, jumps, hazards).
2. In the RVMYTH shell, replace the sum-1-to-9 `m4_asm` lines with the contents of `gemm_program.tlv`.
3. Make sure the data memory is enabled (`m4+dmem(@4)`).
4. Simulate and check DMem words 8–11 in the VIZ tab: 19, 22, 43, 50.

## Step 5 – Two CPU versions

| Version | Description |
|---|---|
| Non-pipelined | Day 5 "3-cycle" CPU: one instruction every 3 cycles (`$valid` = 1 every 3rd cycle), no hazards |
| Pipelined | Final Day 5 CPU: one instruction per cycle, register bypass, predict-not-taken with 2-cycle redirect for taken branches, jumps and loads |

## Step 6 – Measure with counters

Add to `|cpu` (use the stage where `$valid`, `$valid_taken_br`, `$valid_jump` and `$valid_load` are computed in your CPU):

```tlv
         // Program done when the final self-loop instruction (PC 0xe0) is reached
         $done = $valid && ($pc == 32'he0);
         $cycle_cnt[31:0]  = $reset ? 0 : >>1$done ? >>1$cycle_cnt : >>1$cycle_cnt + 1;
         $instr_cnt[31:0]  = $reset ? 0 : >>1$instr_cnt  + {31'b0, $valid && !$done};
         $br_miss_cnt[31:0]= $reset ? 0 : >>1$br_miss_cnt + {31'b0, $valid_taken_br};
         $jump_cnt[31:0]   = $reset ? 0 : >>1$jump_cnt   + {31'b0, $valid_jump};
         $load_cnt[31:0]   = $reset ? 0 : >>1$load_cnt   + {31'b0, $valid_load};
```

Branch miss: RVMYTH always fetches PC + 4 (predict not taken), so every **taken** branch is a miss and costs 2 invalidated cycles. Jumps and loads also redirect the PC with a 2-cycle bubble.

## Step 7 – Expected results (from the golden model)

Dynamic counts for the 2×2 GEMM:

| Count | Value |
|---|---|
| Instructions executed | 358 |
| Branches taken (misses) | 25 |
| Branches not taken | 23 |
| Jumps (JAL) | 15 |
| Loads / stores | 16 / 12 |

Estimated cycles (to compare with the Makerchip measurements):

| Metric | Non-pipelined (3-cycle) | Pipelined |
|---|---|---|
| Cycles | 358 × 3 = **1074** | 358 + 2×25 + 2×15 + 2×16 = **470** |
| CPI | 3.0 | 1.31 |
| Branch-miss penalty | – | 2 × 25 = 50 cycles |
| Jump + load penalty | – | 60 + 32 = 62 cycles |
| Speedup | 1× | **≈ 2.3×** |

The pipelined CPU does not reach 3× because 112 of its 470 cycles are bubbles from taken branches, jumps and loads.

## Step 8 – Report

Fill in the table with the counter values measured in Makerchip, compare with the estimates above, and discuss: effect of the branch penalty, effect of matrix size (N = 3 or 4 needs a larger DMem), and ideas such as branch prediction or loop unrolling (`-funroll-loops`) to reduce misses.

## Results

### Pipelined CPU: compiles and runs in Makerchip

The complete pipelined RVMYTH CPU with the GEMM program compiles without errors (all tabs green). The waveform shows the program running: stores to data memory (`dmem_wr_en`), loads (`dmem_rd_en`) and the performance counters (`cycle_cnt`, `br_taken_cnt`, `br_total_cnt`) counting.

![Pipelined CPU running GEMM in Makerchip](images/pipelined_compiled.png)

### Pipelined CPU: GEMM result is correct (PASSED)

The testbench passes only when data memory holds C = [19 22; 43 50] in words 8–11 **and** the program has reached its final instruction:

```tlv
   *passed = |cpu/dmem[8]>>5$value == 32'd19 &&
             |cpu/dmem[9]>>5$value == 32'd22 &&
             |cpu/dmem[10]>>5$value == 32'd43 &&
             |cpu/dmem[11]>>5$value == 32'd50 &&
             |cpu>>5$done_seen;
```

Makerchip reports **"Simulation PASSED!!!"**, so the 2×2 GEMM compiled from C runs correctly on the pipelined RVMYTH CPU.

![Simulation PASSED in Makerchip](images/pipelined_passed.png)

### Performance comparison: pipelined vs non-pipelined

Both CPU files print one line in the Makerchip LOG when the program finishes:

```
RESULT: cycles=… instrs=… br_taken=… br_total=… jumps=… loads=…
```

**Dynamic instruction mix of the 2×2 GEMM** (from the instruction-level golden model in `to_m4asm.py`, which also confirms C = [19 22; 43 50]):

| Item | Count |
|---|---|
| Instructions executed | 358 |
| Conditional branches | 48 (25 taken, 23 not taken) |
| Jumps (JAL) | 15 |
| Loads / stores | 16 / 12 |

**Measured result of the pipelined CPU** (printed in the Makerchip LOG):

```
RESULT: cycles=470 instrs=358 br_taken=25 br_total=48 jumps=15 loads=16
```

![Pipelined CPU RESULT line](images/pipelined_result.png)

### Final comparison

| Metric | Non-pipelined (3-cycle) | Pipelined |
|---|---|---|
| Instructions executed | 358 | **358** (measured) |
| Cycles (latency) | **1074** (= 3 × 358; measured CPI 3.0, see below) | **470** (measured) |
| CPI | **3.00** (measured 590 / 197) | **1.31** (470 / 358) |
| Conditional branches | 48 | **48** (measured) |
| Branch misses (taken branches) | – (no prediction needed) | **25** (measured) |
| Branch-miss penalty cycles | – | 25 × 2 = **50** |
| Jumps (JAL) / penalty | – | 15 / 15 × 2 = **30** |
| Loads / load-redirect penalty | – | 16 / 16 × 2 = **32** |
| Total penalty cycles | – | **112** (= 470 − 358) |
| **Speedup** | 1× | **1074 / 470 = 2.29×** |

The measured counts agree exactly with the golden model: 470 = 358 instructions + 2 × (25 taken branches + 15 jumps + 16 loads).

### Analysis

- **Why pipelining helps:** the 3-cycle CPU starts a new instruction only every 3 cycles, so CPI = 3. The pipelined CPU starts one instruction every cycle and uses register bypass to resolve read-after-write hazards without stalling.
- **Branch misses:** RVMYTH always fetches PC + 4 (static "predict not taken"). Every **taken** branch is therefore a misprediction: the branch is resolved in stage @3, so the 2 instructions fetched after it are invalidated → **2 penalty cycles per miss**. In GEMM, 25 of 48 branches are taken (loop back-edges and the shift-add multiply loop), costing 50 cycles.
- **Jumps and loads** use the same 2-cycle redirect (jumps to the target, loads replay the next instruction after the data returns), adding 62 more cycles.
- **Result:** 112 of the 470 pipelined cycles (23.8 %) are bubbles, so the measured speedup is 2.29× instead of the ideal 3×.
- **Improvements:** a branch predictor (e.g. predict backward branches taken), resolving branches earlier, or loop unrolling (`-funroll-loops`) would reduce the misses; a hardware `MUL` (RV32M) would remove the inner multiply loop and most of its branches.
